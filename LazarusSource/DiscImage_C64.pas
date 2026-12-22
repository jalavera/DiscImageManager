//++++++++++++++++++ Commodore +++++++++++++++++++++++++++++++++++++++++++++++++

{-------------------------------------------------------------------------------
Identifies a Commodore 1541/1571/1581 disc and which type
-------------------------------------------------------------------------------}
function TDiscImage.ID_CDR: Boolean;
var
 BAM : Cardinal=0;
 hdr : Cardinal=0;
 i   : Cardinal=0;
 ctr : Byte=0;
begin
 Result:=False;
 if FFormat=diInvalidImg then
 begin
  ResetVariables;
  //Is there actually any data?
  if GetDataLength>0 then
  begin
   //IDing a 1541/1571
   ctr:=0;
   //BAM is at track 18 sector 0
   BAM:=ConvertDxxTS(0,18,0); //Get the BAM address - track 18 sector 0
   //BAM offset 0x02 should be 0x41 or 0x00
   if(ReadByte(BAM+$02)=$41)
   or(ReadByte(BAM+$02)=$00)then
    inc(ctr);
   //BAM offset 0xA0, 0xA1, 0xA4, and 0xA7-0xAA should be 0xA0
   if (ReadByte(BAM+$A0)=$A0)
   and(ReadByte(BAM+$A1)=$A0)
   and(ReadByte(BAM+$A4)=$A0)then inc(ctr,3);
   for i:=$A7 to $AA do
    if ReadByte(BAM+i)=$A0   then inc(ctr);
   //BAM offset 0xA5 should be 0x32 and 0xA6 should be 0x41 ("2A")
   if (ReadByte(BAM+$A5)=$32)
   and(ReadByte(BAM+$A6)=$41)then inc(ctr,2);
   //Succesful checks
   if ctr=10 then
   begin 
    //BAM offset 0x03 will be 0x00 for 1541 and 0x80 for 1571
    if ReadByte(BAM+$03)=$00 then FFormat:=diCommodore<<4;   //Single sided : 1541
    if ReadByte(BAM+$03)=$80 then FFormat:=diCommodore<<4+1; //Double sided : 1571
   end;
   //BAM is also at track 53 sector 0, for a double sided disc
   //IDing a 1581
   if FFormat=diInvalidImg then //Don't need to ID a 1581 if we already have a 1541/1571
   begin
    ctr:=0;
    //header is at track 40 sector 0
    hdr:=ConvertDxxTS(2,40,0);
    //header offset 0x02 should be 0x44
    if ReadByte(hdr+$02)=$44 then inc(ctr);
    //header offset 0x03 should be 0x00
    if ReadByte(hdr+$03)=$00 then inc(ctr);
    //header offset 0x14, 0x15, 0x18, 0x1B, 0x1C should be 0xA0
    if (Read16b(hdr+$14)=$A0A0)
    and(ReadByte(hdr+$18)=$A0)
    and(Read16b(hdr+$1B)=$A0A0)then inc(ctr,5);
    //header offset 0x19 should 0x33 and 0x1A should be 0x44 ("3D")
    if  Read16b(hdr+$19)=$4433 then inc(ctr,2);
    //BAM, side 0, is at track 40 sector 1
    BAM:=ConvertDxxTS(2,40,1);
    //BAM offset 0x00, 0x01 should be 0x28 & 2
    if Read16b(BAM+$00)=$0228 then inc(ctr,2);
    //BAM offset 0x02 should be 0x44
    if ReadByte(BAM+$02)=$44  then inc(ctr);
    //BAM offset 0x04 & 0x05 should be the same is header offset 0x16 & 0x17
    if (ReadByte(BAM+$04)=ReadByte(hdr+$16))
    and(ReadByte(BAM+$05)=ReadByte(hdr+$17))then inc(ctr,2);
    //BAM, side 2, is at track 40 sector 2
    BAM:=ConvertDxxTS(2,40,2);
    //as above, except
    //BAM offset 0x00, 0x01 should be 0 & 0xFF
    if Read16b(BAM+$00)=$FF00 then inc(ctr,2);
    //Successful checks
    if ctr=16 then FFormat:=diCommodore<<4+2; //1581
   end;
   Result:=GetMajorFormatNumber=diCommodore;//Return TRUE if succesful ID
//   If Result then FPartitions[0].Map:=False;//and reset the NewMap flag
  end;
 end;
end;

{-------------------------------------------------------------------------------
Converts PETSCII bytes (as stored in a Commodore directory) into a string.
Unshifted (upper case/graphics) mode, as the names appear on the C64/VIC-20:
$20-$5D are as ASCII (letters upper case), $5C is a pound sign, $5E an up
arrow, $5F a left arrow. Anything else is shown as {XX}, so that it can be
converted back exactly. The name ends at the first shifted space ($A0).
-------------------------------------------------------------------------------}
function PetToStr(const b: TDIByteArray): String;
var
 i: Integer=0;
 c: Byte=0;
begin
 Result:='';
 for i:=0 to Length(b)-1 do
 begin
  c:=b[i];
  if c=$A0 then break;
  case c of
   $5C       : Result:=Result+#$C2#$A3;      //Pound sign
   $5E       : Result:=Result+#$E2#$86#$91;  //Up arrow
   $5F       : Result:=Result+#$E2#$86#$90;  //Left arrow
   $20..$5B,
   $5D       : Result:=Result+Chr(c);
  else         Result:=Result+'{'+IntToHex(c,2)+'}';
  end;
 end;
end;

{-------------------------------------------------------------------------------
Converts a string into PETSCII bytes (the reverse of PetToStr). Lower case
letters are given the normal (unshifted) letters, as typed on a C64. Anything
that has no PETSCII equivalent becomes a '-'.
-------------------------------------------------------------------------------}
function StrToPet(s: String;maxlen: Integer=16): TDIByteArray;
var
 i : Integer=1;
 n : Integer=0;
 c : Byte=0;
 v : Integer=0;
 procedure Add(x: Byte);
 begin
  if n<maxlen then
  begin
   SetLength(Result,n+1);
   Result[n]:=x;
   inc(n);
  end;
 end;
begin
 Result:=nil;
 while(i<=Length(s))and(n<maxlen)do
 begin
  c:=Ord(s[i]);
  //{XX} - a byte given as hex
  if(c=Ord('{'))and(i+3<=Length(s))and(s[i+3]='}')
  and(TryStrToInt('$'+Copy(s,i+1,2),v))then
  begin
   Add(v);
   inc(i,4);
  end
  else
  if Copy(s,i,2)=#$C2#$A3 then begin Add($5C); inc(i,2); end else //Pound
  if Copy(s,i,3)=#$E2#$86#$91 then begin Add($5E); inc(i,3); end else //Up
  if Copy(s,i,3)=#$E2#$86#$90 then begin Add($5F); inc(i,3); end else //Left
  if c>=$80 then //Some other UTF-8 character: skip it all
  begin
   Add($2D);
   inc(i);
   while(i<=Length(s))and((Ord(s[i])AND$C0)=$80)do inc(i);
  end
  else
  begin
   case Chr(c) of
    'a'..'z': Add(c-32);   //Normal letters
    '_'     : Add($20);    //Underscores (from host filenames) are spaces
    '"'     : Add($27);    //Quotes would break LOAD"..."
    '\'     : Add($2D);    //Used as the directory separator here
   else
    if(c>=$20)and(c<=$5D)then Add(c) else Add($2D);
   end;
   inc(i);
  end;
 end;
end;

{-------------------------------------------------------------------------------
Converts a track and sector address into a file offset address (Commodore)
format: 0 or 3 = 1541, 1 or 4 = 1571, 2 = 1581
-------------------------------------------------------------------------------}
function TDiscImage.ConvertDxxTS(format,track,sector: Integer): Integer;
var
 i   : Integer=0;
 base: Integer=0;
 function Secs(t: Integer): Integer;
 begin
  if t<=17 then Result:=21 else
  if t<=24 then Result:=19 else
  if t<=30 then Result:=18 else Result:=17;
 end;
begin
 if format=2 then
 begin
  Result:=((track-1)*40+sector)*$100;
  exit;
 end;
 base:=0;
 if((format=1)or(format=4))and(track>35)then
 begin
  base :=683;
  track:=track-35;
 end;
 for i:=1 to track-1 do inc(base,Secs(i));
 Result:=(base+sector)*$100;
end;

{-------------------------------------------------------------------------------
Which kind of Commodore disc: 0 = 1541, 1 = 1571, 2 = 1581
-------------------------------------------------------------------------------}
function TDiscImage.CDRKind: Byte;
begin
 case GetMinorFormatNumber of
  1,4: Result:=1;
  2  : Result:=2;
 else  Result:=0;
 end;
end;

{-------------------------------------------------------------------------------
Number of tracks (only the ones with a standard BAM)
-------------------------------------------------------------------------------}
function TDiscImage.CDRTracks: Integer;
begin
 case CDRKind of
  1: Result:=70;
  2: Result:=80;
 else Result:=35;
 end;
end;

{-------------------------------------------------------------------------------
Sectors on a track
-------------------------------------------------------------------------------}
function TDiscImage.CDRSecs(t: Integer): Integer;
begin
 if CDRKind=2 then begin Result:=40; exit; end;
 if t>35 then t:=t-35;
 if t<=17 then Result:=21 else
 if t<=24 then Result:=19 else
 if t<=30 then Result:=18 else Result:=17;
end;

{-------------------------------------------------------------------------------
Offset of a track and sector, in the image
-------------------------------------------------------------------------------}
function TDiscImage.CDROff(t,s: Integer): Cardinal;
begin
 Result:=ConvertDxxTS(CDRKind,t,s);
end;

{-------------------------------------------------------------------------------
Is this a valid track and sector?
-------------------------------------------------------------------------------}
function TDiscImage.CDRValidTS(t,s: Integer): Boolean;
begin
 Result:=(t>=1)and(t<=CDRTracks)and(s>=0)and(s<CDRSecs(t));
 if Result then Result:=CDROff(t,s)+$100<=GetDataLength;
end;

{-------------------------------------------------------------------------------
Track that holds the header, BAM and directory of a directory (the root, or a
1581 partition)
-------------------------------------------------------------------------------}
function TDiscImage.CDRSysTrack(d: Integer): Integer;
begin
 if(d<=0)or(d>=Length(FDisc))or(FDisc[d].Parent<0)then
 begin
  if CDRKind=2 then Result:=40 else Result:=18;
 end
 else Result:=FDisc[d].Sector;
end;

{-------------------------------------------------------------------------------
Find the entry, in the parent, of a directory (1581 partition)
-------------------------------------------------------------------------------}
function TDiscImage.CDREntryOf(d: Integer;var pd,pe: Integer): Boolean;
var
 i: Integer=0;
begin
 Result:=False;
 pd:=-1;
 pe:=-1;
 if(d<=0)or(d>=Length(FDisc))then exit;
 pd:=FDisc[d].Parent;
 if(pd<0)or(pd>=Length(FDisc))then exit;
 for i:=0 to Length(FDisc[pd].Entries)-1 do
  if FDisc[pd].Entries[i].DirRef=d then
  begin
   pe:=i;
   Result:=True;
  end;
end;

{-------------------------------------------------------------------------------
Tracks that a directory can put files in (the root's system tracks are not
excluded here, the allocator skips them)
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRDirRange(d: Integer;var first,last: Integer);
var
 pd: Integer=0;
 pe: Integer=0;
begin
 first:=1;
 last :=CDRTracks;
 if CDREntryOf(d,pd,pe) then
 begin
  first:=FDisc[d].Sector+1;
  last :=FDisc[d].Sector+Integer(FDisc[pd].Entries[pe].Length div $2800)-1;
 end;
end;

{-------------------------------------------------------------------------------
Where the BAM entry for a track is: the count of free sectors and the bitmap
-------------------------------------------------------------------------------}
function TDiscImage.CDRBamPtr(d,t: Integer;var cnt,bits: Cardinal): Boolean;
var
 base: Cardinal=0;
begin
 Result:=False;
 if(t<1)or(t>CDRTracks)then exit;
 case CDRKind of
  0,1:
  begin
   base:=CDROff(18,0);
   if t<=35 then
   begin
    cnt :=base+Cardinal(t)*4;
    bits:=cnt+1;
   end
   else
   begin
    cnt :=base+$DD+Cardinal(t-36);
    bits:=CDROff(53,0)+Cardinal(t-36)*3;
   end;
  end;
  2:
  begin
   if t<=40 then base:=CDROff(CDRSysTrack(d),1)
            else base:=CDROff(CDRSysTrack(d),2);
   cnt :=base+$10+Cardinal((t-1)mod 40)*6;
   bits:=cnt+1;
  end;
 end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Is a sector free in the BAM of a directory?
-------------------------------------------------------------------------------}
function TDiscImage.CDRBamFree(d,t,s: Integer): Boolean;
var
 cnt : Cardinal=0;
 bits: Cardinal=0;
begin
 Result:=False;
 if not CDRBamPtr(d,t,cnt,bits) then exit;
 if(s<0)or(s>=CDRSecs(t))then exit;
 Result:=((ReadByte(bits+Cardinal(s div 8))shr(s mod 8))AND 1)=1;
end;

{-------------------------------------------------------------------------------
Mark a sector as used or free in the BAM of a directory, and recount the track
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRBamSet(d,t,s: Integer;used: Boolean);
var
 cnt : Cardinal=0;
 bits: Cardinal=0;
 b   : Byte=0;
 i   : Integer=0;
 n   : Integer=0;
begin
 if not CDRBamPtr(d,t,cnt,bits) then exit;
 if(s<0)or(s>=CDRSecs(t))then exit;
 b:=ReadByte(bits+Cardinal(s div 8));
 if used then b:=b AND($FF XOR(1 shl(s mod 8)))
         else b:=b OR(1 shl(s mod 8));
 WriteByte(b,bits+Cardinal(s div 8));
 //Recount the free sectors on this track
 n:=0;
 for i:=0 to CDRSecs(t)-1 do
  if((ReadByte(bits+Cardinal(i div 8))shr(i mod 8))AND 1)=1 then inc(n);
 WriteByte(n,cnt);
end;

{-------------------------------------------------------------------------------
Is a whole track free?
-------------------------------------------------------------------------------}
function TDiscImage.CDRTrackAllFree(d,t: Integer): Boolean;
var
 s: Integer=0;
begin
 Result:=(t>=1)and(t<=CDRTracks);
 if Result then
  for s:=0 to CDRSecs(t)-1 do
   if not CDRBamFree(d,t,s) then Result:=False;
end;

{-------------------------------------------------------------------------------
Is this a system track (not to be used for files) for this directory?
-------------------------------------------------------------------------------}
function CDRIsSysTrack(kind: Byte;sys,t: Integer): Boolean;
begin
 Result:=t=sys;
 if(kind=1)and(t=53)then Result:=True;
end;

{-------------------------------------------------------------------------------
Number of free blocks a directory can use for files
-------------------------------------------------------------------------------}
function TDiscImage.CDRDirFreeBlocks(d: Integer): Integer;
var
 t    : Integer=0;
 s    : Integer=0;
 first: Integer=0;
 last : Integer=0;
begin
 Result:=0;
 CDRDirRange(d,first,last);
 for t:=first to last do
  if not CDRIsSysTrack(CDRKind,CDRSysTrack(d),t) then
   for s:=0 to CDRSecs(t)-1 do
    if CDRBamFree(d,t,s) then inc(Result);
end;

{-------------------------------------------------------------------------------
Offsets of all the directory slots (32 bytes each) of a directory
-------------------------------------------------------------------------------}
function TDiscImage.CDRDirSlots(d: Integer): TCDRList;
var
 t    : Integer=0;
 s    : Integer=0;
 i    : Integer=0;
 n    : Integer=0;
 ptr  : Cardinal=0;
 seen : array of Boolean=nil;
begin
 Result:=nil;
 SetLength(seen,(GetDataLength div $100)+1);
 ptr:=CDROff(CDRSysTrack(d),0);
 t:=ReadByte(ptr);
 s:=ReadByte(ptr+1);
 n:=0;
 while(t<>0)and(CDRValidTS(t,s))do
 begin
  ptr:=CDROff(t,s);
  if seen[ptr div $100] then break; //Loop in the chain
  seen[ptr div $100]:=True;
  for i:=0 to 7 do
  begin
   SetLength(Result,n+1);
   Result[n]:=ptr+Cardinal(i)*$20;
   inc(n);
  end;
  t:=ReadByte(ptr);
  s:=ReadByte(ptr+1);
 end;
end;

{-------------------------------------------------------------------------------
Read a name (16 bytes) from the image
-------------------------------------------------------------------------------}
function CDRReadName(Image: TDiscImage;ptr: Cardinal): TDIByteArray;
var
 i: Integer=0;
begin
 Result:=nil;
 SetLength(Result,16);
 for i:=0 to 15 do Result[i]:=Image.ReadByte(ptr+Cardinal(i));
end;

{-------------------------------------------------------------------------------
Find the directory slot of an entry
-------------------------------------------------------------------------------}
function TDiscImage.CDRFindSlot(d: Integer;const E: TDirEntry): Integer;
var
 slots: TCDRList=nil;
 i    : Integer=0;
 alt  : Integer=-1;
begin
 Result:=-1;
 slots:=CDRDirSlots(d);
 for i:=0 to Length(slots)-1 do
  if(ReadByte(slots[i]+2)<>0)
  and(ReadByte(slots[i]+3)=E.Track)
  and(ReadByte(slots[i]+4)=E.Sector)then
  begin
   if UpperCase(PetToStr(CDRReadName(Self,slots[i]+5)))=UpperCase(E.Filename) then
   begin
    Result:=slots[i];
    exit;
   end;
   if alt<0 then alt:=slots[i];
  end;
 Result:=alt;
end;

{-------------------------------------------------------------------------------
Get a free directory slot, extending the directory if needed (-1 if full)
-------------------------------------------------------------------------------}
function TDiscImage.CDRNewSlot(d: Integer): Integer;
var
 slots : TCDRList=nil;
 i     : Integer=0;
 sys   : Integer=0;
 last  : Integer=0;
 ns    : Integer=-1;
 n     : Integer=0;
 ptr   : Cardinal=0;
 step  : Integer=1;
begin
 Result:=-1;
 slots:=CDRDirSlots(d);
 for i:=0 to Length(slots)-1 do
  if ReadByte(slots[i]+2)=0 then
  begin
   Result:=slots[i];
   exit;
  end;
 //Directory full, so add another sector on the directory track
 sys:=CDRSysTrack(d);
 if Length(slots)=0 then exit;
 ptr :=slots[Length(slots)-1] AND $FFFFFF00; //Last directory sector
 last:=((ptr-CDROff(sys,0))div $100);
 n   :=CDRSecs(sys);
 if CDRKind=2 then step:=1 else step:=3;
 for i:=0 to n-1 do
 begin
  ns:=(last+step+i)mod n;
  //Not the header, nor the 1581 BAM sectors
  if(ns>0)and((CDRKind<>2)or(ns>2))and(CDRBamFree(d,sys,ns))then break;
  ns:=-1;
 end;
 if ns<0 then exit;
 //Blank the new sector
 for i:=0 to $FF do WriteByte(0,CDROff(sys,ns)+Cardinal(i));
 WriteByte($FF,CDROff(sys,ns)+1);
 //Link it in
 WriteByte(sys,ptr);
 WriteByte(ns ,ptr+1);
 CDRBamSet(d,sys,ns,True);
 Result:=CDROff(sys,ns);
end;

{-------------------------------------------------------------------------------
Is this CBM entry a 1581 partition that can be used as a directory?
-------------------------------------------------------------------------------}
function TDiscImage.CDRIsPartition(d,t,s,blocks: Integer): Boolean;
var
 n    : Integer=0;
 first: Integer=0;
 last : Integer=0;
 h    : Cardinal=0;
begin
 Result:=False;
 if CDRKind<>2 then exit;
 if(s<>0)or(blocks<120)or(blocks mod 40<>0)then exit;
 n:=blocks div 40;
 if(t<1)or(t+n-1>80)then exit;
 if(t<=40)and(t+n-1>=40)then exit; //Can't cross the directory track
 CDRDirRange(d,first,last);
 if(t<first)or(t+n-1>last)then exit;
 h:=CDROff(t,0);
 Result:=(ReadByte(h+2)=$44)and(ReadByte(h+$19)=$33)and(ReadByte(h+$1A)=$44)
      and(ReadByte(CDROff(t,1))=t)and(ReadByte(CDROff(t,1)+1)=2);
end;

{-------------------------------------------------------------------------------
Follow a chain of blocks, giving the list of t/s and the data length
-------------------------------------------------------------------------------}
function TDiscImage.CDRChain(t,s: Integer;var len: Cardinal): TCDRList;
var
 n   : Integer=0;
 ptr : Cardinal=0;
 nt  : Integer=0;
 ns  : Integer=0;
 seen: array of Boolean=nil;
begin
 Result:=nil;
 len:=0;
 SetLength(seen,(GetDataLength div $100)+1);
 while CDRValidTS(t,s) do
 begin
  ptr:=CDROff(t,s);
  if seen[ptr div $100] then break;
  seen[ptr div $100]:=True;
  SetLength(Result,n+1);
  Result[n]:=t*$100+s;
  inc(n);
  nt:=ReadByte(ptr);
  ns:=ReadByte(ptr+1);
  if nt=0 then
  begin
   //Last block: ns is the position of the last byte used
   if ns>1 then inc(len,ns-1);
   break;
  end;
  inc(len,254);
  t:=nt;
  s:=ns;
 end;
end;

{-------------------------------------------------------------------------------
Read a directory (root or 1581 partition), and any partitions inside it
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRReadDir(d: Integer);
var
 slots : TCDRList=nil;
 chain : TCDRList=nil;
 i     : Integer=0;
 k     : Integer=0;
 n     : Integer=0;
 ft    : Byte=0;
 typ   : Byte=0;
 blocks: Integer=0;
 len   : Cardinal=0;
 E     : TDirEntry;
begin
 slots:=CDRDirSlots(d);
 for i:=0 to Length(slots)-1 do
 begin
  typ:=ReadByte(slots[i]+2);
  if typ<>0 then
  begin
   ResetDirEntry(E);
   E.Parent  :=GetParent(d);
   E.Filename:=PetToStr(CDRReadName(Self,slots[i]+5));
   E.Track   :=ReadByte(slots[i]+3);
   E.Sector  :=ReadByte(slots[i]+4);
   ft:=typ AND $07;
   if ft>5 then ft:=0;
   E.ShortFileType:=LeftStr(CDRFileTypes[ft],3);
   E.Filetype     :=Copy(CDRFileTypes[ft],4);
   E.Attributes:='';
   if(typ AND $80)=$80 then E.Attributes:=E.Attributes+'C';
   if(typ AND $40)=$40 then E.Attributes:=E.Attributes+'L';
   blocks:=Read16b(slots[i]+$1E);
   E.DirRef:=-1;
   if ft=5 then //CBM - a partition, which may be a directory
   begin
    E.Length:=blocks*$100;
    if CDRIsPartition(d,E.Track,E.Sector,blocks) then
    begin
     k:=Length(FDisc);
     SetLength(FDisc,k+1);
     ResetDir(FDisc[k]);
     FDisc[k].Directory:=E.Filename;
     FDisc[k].Title    :=E.Filename;
     FDisc[k].Parent   :=d;
     FDisc[k].Sector   :=E.Track;
     FDisc[k].BeenRead :=True;
     FDisc[k].Partition:=0;
     E.DirRef:=k;
    end;
   end
   else
   begin
    chain:=CDRChain(E.Track,E.Sector,len);
    E.Length:=len;
   end;
   n:=Length(FDisc[d].Entries);
   SetLength(FDisc[d].Entries,n+1);
   FDisc[d].Entries[n]:=E;
   if E.DirRef>=0 then CDRReadDir(E.DirRef);
  end;
 end;
end;

{-------------------------------------------------------------------------------
Read Commodore Disc
-------------------------------------------------------------------------------}
function TDiscImage.ReadCDRDisc: Boolean;
var
 ptr: Cardinal=0;
begin
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 FPartitions[0].DirSep:='\'; //Names can have '.' in them, but never '\'
 FHasDirs:=CDRKind=2;        //1581 partitions are directories
 //Disc title
 ptr:=CDROff(CDRSysTrack(0),0);
 if CDRKind=2 then FPartitions[0].Name:=PetToStr(CDRReadName(Self,ptr+$04))
              else FPartitions[0].Name:=PetToStr(CDRReadName(Self,ptr+$90));
 Fdisctitle:=FPartitions[0].Name;
 //Size of the disc
 case CDRKind of
  0: FPartitions[0].TotalSize:=683*$100;
  1: FPartitions[0].TotalSize:=1366*$100;
  2: FPartitions[0].TotalSize:=3200*$100;
 end;
 //The root
 FDisc[0].Directory:=FPartitions[0].RootName;
 FDisc[0].Title    :=FPartitions[0].RootName;
 FDisc[0].Sector   :=CDRSysTrack(0);
 FDisc[0].Parent   :=-1;
 FDisc[0].BeenRead :=True;
 CDRReadDir(0);
 //Calculate the free space and map
 CDRFreeSpaceMap;
 Result:=Length(FDisc)>0;
end;

{-------------------------------------------------------------------------------
Write the header, BAM and first directory sector of a new 1581 partition
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRWritePartition(T,ntracks: Integer;const name: TDIByteArray);
var
 i   : Integer=0;
 t2  : Integer=0;
 h   : Cardinal=0;
 b   : Cardinal=0;
 e   : Cardinal=0;
 id0 : Byte=0;
 id1 : Byte=0;
begin
 //The disc ID, as used by the root
 id0:=ReadByte(CDROff(40,0)+$16);
 id1:=ReadByte(CDROff(40,0)+$17);
 //Clear the first four sectors
 for i:=0 to $3FF do WriteByte(0,CDROff(T,0)+Cardinal(i));
 //Header
 h:=CDROff(T,0);
 WriteByte(T,h);
 WriteByte(3,h+1);
 WriteByte($44,h+2);
 for i:=0 to 15 do
  if i<Length(name) then WriteByte(name[i],h+4+Cardinal(i))
                    else WriteByte($A0,h+4+Cardinal(i));
 WriteByte($A0,h+$14);
 WriteByte($A0,h+$15);
 WriteByte(id0,h+$16);
 WriteByte(id1,h+$17);
 WriteByte($A0,h+$18);
 WriteByte($33,h+$19);
 WriteByte($44,h+$1A);
 WriteByte($A0,h+$1B);
 WriteByte($A0,h+$1C);
 //BAM sectors
 for i:=1 to 2 do
 begin
  b:=CDROff(T,i);
  if i=1 then begin WriteByte(T,b); WriteByte(2,b+1); end
         else begin WriteByte(0,b); WriteByte($FF,b+1); end;
  WriteByte($44,b+2);
  WriteByte($BB,b+3);
  WriteByte(id0,b+4);
  WriteByte(id1,b+5);
  WriteByte($C0,b+6);
  for t2:=(i-1)*40+1 to i*40 do
  begin
   e:=b+$10+Cardinal((t2-1)mod 40)*6;
   if(t2>=T)and(t2<T+ntracks)then
   begin
    if t2=T then
    begin //Header, BAM and first directory sector are used
     WriteByte(36,e);
     WriteByte($F0,e+1);
    end
    else
    begin
     WriteByte(40,e);
     WriteByte($FF,e+1);
    end;
    WriteByte($FF,e+2);
    WriteByte($FF,e+3);
    WriteByte($FF,e+4);
    WriteByte($FF,e+5);
   end;
  end;
 end;
 //First directory sector
 WriteByte($00,CDROff(T,3));
 WriteByte($FF,CDROff(T,3)+1);
end;

{-------------------------------------------------------------------------------
Create a new, blank, disc
-------------------------------------------------------------------------------}
function TDiscImage.FormatCDR(minor: Byte): Boolean;
var
 t    : Integer=0;
 s    : Integer=0;
 h    : Cardinal=0;
 name : TDIByteArray=nil;
begin
 //Blank everything
 ResetVariables;
 //Set the format
 FFormat:=diCommodore<<4+minor;
 //Set the filename
 imagefilename:='Untitled.'+FormatExt;
 //Setup the data area (standard sizes, without error bytes)
 case CDRKind of
  0: SetDataLength(174848); //1541
  1: SetDataLength(349696); //1571
  2: SetDataLength(819200); //1581
 end;
 for t:=0 to GetDataLength-1 do WriteByte(0,t);
 name:=StrToPet(Fdisctitle);
 if CDRKind<2 then //1541 and 1571
 begin
  h:=CDROff(18,0);
  WriteByte(18,h);
  WriteByte(1,h+1);
  WriteByte($41,h+2);
  if CDRKind=1 then WriteByte($80,h+3);
  for t:=0 to 15 do
   if t<Length(name) then WriteByte(name[t],h+$90+Cardinal(t))
                     else WriteByte($A0,h+$90+Cardinal(t));
  WriteByte($A0,h+$A0);
  WriteByte($A0,h+$A1);
  WriteByte($30,h+$A2); //Disc ID "00"
  WriteByte($30,h+$A3);
  WriteByte($A0,h+$A4);
  WriteByte($32,h+$A5); //DOS type "2A"
  WriteByte($41,h+$A6);
  for t:=$A7 to $AA do WriteByte($A0,h+Cardinal(t));
  //All sectors free, apart from the system tracks
  for t:=1 to CDRTracks do
   if t<>53 then
    for s:=0 to CDRSecs(t)-1 do CDRBamSet(0,t,s,False);
  CDRBamSet(0,18,0,True);
  CDRBamSet(0,18,1,True);
  //First directory sector
  WriteByte($FF,CDROff(18,1)+1);
 end
 else //1581
 begin
  h:=CDROff(40,0);
  WriteByte(40,h);
  WriteByte(3,h+1);
  WriteByte($44,h+2);
  for t:=0 to 15 do
   if t<Length(name) then WriteByte(name[t],h+4+Cardinal(t))
                     else WriteByte($A0,h+4+Cardinal(t));
  WriteByte($A0,h+$14);
  WriteByte($A0,h+$15);
  WriteByte($30,h+$16); //Disc ID "00"
  WriteByte($30,h+$17);
  WriteByte($A0,h+$18);
  WriteByte($33,h+$19);
  WriteByte($44,h+$1A);
  WriteByte($A0,h+$1B);
  WriteByte($A0,h+$1C);
  for t:=1 to 2 do
  begin
   h:=CDROff(40,t);
   if t=1 then begin WriteByte(40,h); WriteByte(2,h+1); end
          else begin WriteByte(0,h);  WriteByte($FF,h+1); end;
   WriteByte($44,h+2);
   WriteByte($BB,h+3);
   WriteByte($30,h+4);
   WriteByte($30,h+5);
   WriteByte($C0,h+6);
  end;
  for t:=1 to 80 do
   for s:=0 to 39 do CDRBamSet(0,t,s,False);
  for s:=0 to 3 do CDRBamSet(0,40,s,True);
  WriteByte($FF,CDROff(40,3)+1);
 end;
 ReadCDRDisc;
 Result:=Length(FDisc)>0;
end;

{-------------------------------------------------------------------------------
Calculate the free space map
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRFreeSpaceMap;
var
 t  : Integer=0;
 s  : Integer=0;
 sys: Integer=0;
begin
 sys:=CDRSysTrack(0);
 SetLength(free_space_map,1);
 SetLength(free_space_map[0],CDRTracks);
 for t:=1 to CDRTracks do
 begin
  SetLength(free_space_map[0,t-1],CDRSecs(t));
  for s:=0 to CDRSecs(t)-1 do
   if CDRBamFree(0,t,s) then free_space_map[0,t-1,s]:=$00
   else
    if CDRIsSysTrack(CDRKind,sys,t) then free_space_map[0,t-1,s]:=$FE
                                    else free_space_map[0,t-1,s]:=$FF;
 end;
 FPartitions[0].FreeSpace:=CDRDirFreeBlocks(0)*$100;
end;

{-------------------------------------------------------------------------------
Update the disc title
-------------------------------------------------------------------------------}
function TDiscImage.UpdateCDRDiscTitle(title: String): Boolean;
var
 ptr : Cardinal=0;
 name: TDIByteArray=nil;
 i   : Integer=0;
begin
 name:=StrToPet(title);
 if CDRKind=2 then ptr:=CDROff(40,0)+$04 else ptr:=CDROff(18,0)+$90;
 for i:=0 to 15 do
  if i<Length(name) then WriteByte(name[i],ptr+Cardinal(i))
                    else WriteByte($A0,ptr+Cardinal(i));
 FPartitions[0].Name:=PetToStr(name);
 Fdisctitle:=FPartitions[0].Name;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Directory (FDisc index) from a path, or -1
-------------------------------------------------------------------------------}
function CDRDirFromPath(Image: TDiscImage;path: String): Integer;
var
 dir  : Cardinal=0;
 entry: Cardinal=0;
begin
 Result:=-1;
 if(path='')or(path=Image.Disc[0].Directory)then begin Result:=0; exit; end;
 if Image.FileExists(path,dir,entry) then
 begin
  if entry=$FFFF then Result:=dir
  else
   if(dir<Length(Image.Disc))and(entry<Length(Image.Disc[dir].Entries))then
    Result:=Image.Disc[dir].Entries[entry].DirRef;
 end;
end;

{-------------------------------------------------------------------------------
Extracts a file, filename contains complete path
-------------------------------------------------------------------------------}
function TDiscImage.ExtractCDRFile(filename: String;
                                             var buffer: TDIByteArray): Boolean;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
 E     : TDirEntry;
 chain : TCDRList=nil;
 len   : Cardinal=0;
 dest  : Cardinal=0;
 amt   : Cardinal=0;
 i     : Integer=0;
 t     : Integer=0;
 s     : Integer=0;
begin
 Result:=False;
 buffer:=nil;
 if not FileExists(filename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 E:=FDisc[dir].Entries[entry];
 if E.DirRef>=0 then exit; //Directories are not extracted as files
 if E.ShortFileType='CBM' then //Partition: contiguous blocks
 begin
  SetLength(buffer,E.Length);
  t:=E.Track;
  s:=E.Sector;
  dest:=0;
  while(dest<E.Length)and(CDRValidTS(t,s))do
  begin
   for i:=0 to $FF do buffer[dest+Cardinal(i)]:=ReadByte(CDROff(t,s)+Cardinal(i));
   inc(dest,$100);
   inc(s);
   if s>=CDRSecs(t) then begin s:=0; inc(t); end;
  end;
  Result:=dest=E.Length;
  exit;
 end;
 chain:=CDRChain(E.Track,E.Sector,len);
 SetLength(buffer,len);
 dest:=0;
 for i:=0 to Length(chain)-1 do
 begin
  amt:=254;
  if dest+amt>len then amt:=len-dest;
  if amt>0 then
   ReadDiscData(CDROff(chain[i]shr 8,chain[i]AND$FF)+2,amt,0,dest,buffer);
  inc(dest,amt);
 end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Allocate blocks for a file in a directory (marks them in the BAM). Returns
an empty list if there is not enough space.
-------------------------------------------------------------------------------}
function TDiscImage.CDRAllocate(d,blocks: Integer): TCDRList;
var
 order : array of Integer=nil;
 first : Integer=0;
 last  : Integer=0;
 sys   : Integer=0;
 t     : Integer=0;
 i     : Integer=0;
 j     : Integer=0;
 k     : Integer=0;
 n     : Integer=0;
 ti    : Integer=0;
 s     : Integer=0;
 st    : Integer=0;
 il    : Integer=0;
 fresh : Boolean=True;
 found : Boolean=False;
 function Key(tr: Integer): Integer;
 begin
  //Side 2 of a 1571 comes after side 1, nearest to track 53 first
  if(CDRKind=1)and(tr>35)then Result:=1000+Abs(tr-53)*2+Ord(tr<53)
                         else Result:=Abs(tr-sys)*2+Ord(tr>sys);
 end;
begin
 Result:=nil;
 if blocks<=0 then exit;
 sys:=CDRSysTrack(d);
 CDRDirRange(d,first,last);
 //Tracks in the order they are to be used: nearest the directory first
 for t:=first to last do
  if not CDRIsSysTrack(CDRKind,sys,t) then
  begin
   SetLength(order,Length(order)+1);
   order[Length(order)-1]:=t;
  end;
 for i:=1 to Length(order)-1 do
 begin
  k:=order[i];
  j:=i-1;
  while(j>=0)and(Key(order[j])>Key(k))do
  begin
   order[j+1]:=order[j];
   dec(j);
  end;
  order[j+1]:=k;
 end;
 case CDRKind of
  0: il:=10;
  1: il:=6;
 else il:=1;
 end;
 n:=0;
 ti:=0;
 s:=0;
 fresh:=True;
 while n<blocks do
 begin
  found:=False;
  while(ti<Length(order))and(not found)do
  begin
   t:=order[ti];
   if fresh then st:=0 else st:=(s+il)mod CDRSecs(t);
   for i:=0 to CDRSecs(t)-1 do
    if not found then
     if CDRBamFree(d,t,(st+i)mod CDRSecs(t)) then
     begin
      s:=(st+i)mod CDRSecs(t);
      found:=True;
     end;
   if not found then
   begin
    inc(ti);
    fresh:=True;
   end;
  end;
  if not found then
  begin
   //Not enough space: give back what was taken
   for i:=0 to n-1 do CDRBamSet(d,Result[i]shr 8,Result[i]AND$FF,False);
   Result:=nil;
   exit;
  end;
  CDRBamSet(d,t,s,True);
  SetLength(Result,n+1);
  Result[n]:=t*$100+s;
  inc(n);
  fresh:=False;
 end;
end;

{-------------------------------------------------------------------------------
Make a 1581 partition bigger, by whole tracks, if the tracks after it are free
-------------------------------------------------------------------------------}
function TDiscImage.CDRGrowPartition(d,tracks: Integer): Boolean;
var
 pd   : Integer=0;
 pe   : Integer=0;
 T    : Integer=0;
 n    : Integer=0;
 ne   : Integer=0;
 first: Integer=0;
 last : Integer=0;
 t2   : Integer=0;
 s    : Integer=0;
 slot : Integer=0;
begin
 Result:=False;
 if(CDRKind<>2)or(tracks<=0)then exit;
 if not CDREntryOf(d,pd,pe) then exit;
 T :=FDisc[d].Sector;
 n :=FDisc[pd].Entries[pe].Length div $2800;
 ne:=T+n-1+tracks; //New last track
 if(T<40)and(ne>39)then exit;
 if ne>80 then exit;
 CDRDirRange(pd,first,last);
 //Not enough room in the parent partition? Then make that bigger first
 if ne>last then
  if not CDRGrowPartition(pd,ne-last) then exit;
 for t2:=T+n to ne do
  if(t2=40)or(not CDRTrackAllFree(pd,t2))then exit;
 slot:=CDRFindSlot(pd,FDisc[pd].Entries[pe]);
 if slot<0 then exit;
 for t2:=T+n to ne do
  for s:=0 to 39 do
  begin
   CDRBamSet(pd,t2,s,True);  //Used, in the parent
   CDRBamSet(d ,t2,s,False); //Free, in the partition
  end;
 Write16b((n+tracks)*40,slot+$1E);
 FDisc[pd].Entries[pe].Length:=(n+tracks)*$2800;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Write the parts of a directory slot (not the link, in the first two bytes)
-------------------------------------------------------------------------------}
procedure CDRFillSlot(Image: TDiscImage;slot: Cardinal;typ,t,s: Byte;
                      const name: TDIByteArray;blocks: Word);
var
 i: Integer=0;
begin
 Image.WriteByte(typ,slot+2);
 Image.WriteByte(t,slot+3);
 Image.WriteByte(s,slot+4);
 for i:=0 to 15 do
  if i<Length(name) then Image.WriteByte(name[i],slot+5+Cardinal(i))
                    else Image.WriteByte($A0,slot+5+Cardinal(i));
 for i:=$15 to $1D do Image.WriteByte(0,slot+Cardinal(i));
 Image.WriteByte(blocks AND $FF,slot+$1E);
 Image.WriteByte(blocks shr 8,slot+$1F);
end;

{-------------------------------------------------------------------------------
Is there an entry of this name in the directory? (other than 'except')
-------------------------------------------------------------------------------}
function CDRNameUsed(Image: TDiscImage;d: Integer;name: String;
                     skip: Integer=-1): Boolean;
var
 i: Integer=0;
begin
 Result:=False;
 for i:=0 to Length(Image.Disc[d].Entries)-1 do
  if(i<>skip)and(UpperCase(Image.Disc[d].Entries[i].Filename)=UpperCase(name))then
   Result:=True;
end;

{-------------------------------------------------------------------------------
Write a file to Commodore image
-------------------------------------------------------------------------------}
function TDiscImage.WriteCDRFile(var file_details: TDirEntry;
                             var buffer: TDIByteArray): Integer;
var
 d     : Integer=0;
 ft    : Integer=-1;
 i     : Integer=0;
 j     : Integer=0;
 blocks: Integer=0;
 len   : Integer=0;
 amt   : Integer=0;
 slot  : Integer=0;
 nfree : Integer=0;
 typ   : Byte=0;
 ptr   : Cardinal=0;
 name  : TDIByteArray=nil;
 list  : TCDRList=nil;
begin
 Result:=-5;//Unknown error
 //Which directory?
 d:=CDRDirFromPath(Self,file_details.Parent);
 if d<0 then exit;
 //Name
 name:=StrToPet(file_details.Filename);
 if Length(name)=0 then name:=StrToPet('NEWFILE');
 file_details.Filename:=PetToStr(name);
 Result:=-3;//File already exists
 if CDRNameUsed(Self,d,file_details.Filename) then exit;
 //Filetype - REL and CBM files can't be made this way
 for i:=0 to 3 do
  if UpperCase(file_details.ShortFileType)=LeftStr(CDRFileTypes[i],3) then ft:=i;
 Result:=-5;
 if(UpperCase(file_details.ShortFileType)='REL')
 or(UpperCase(file_details.ShortFileType)='CBM')then exit;
 if ft<0 then ft:=2; //PRG, by default
 len:=Length(buffer);
 blocks:=(len+253)div 254;
 if blocks=0 then blocks:=1;
 //Is there enough space? A partition can grow, if there is room after it
 Result:=-2;//Disc full
 nfree:=CDRDirFreeBlocks(d);
 if(nfree<blocks)and(d>0)then
  if CDRGrowPartition(d,(blocks-nfree+39)div 40) then nfree:=CDRDirFreeBlocks(d);
 if nfree<blocks then exit;
 //Directory slot
 Result:=-4;//Catalogue full
 slot:=CDRNewSlot(d);
 if slot<0 then exit;
 //Where to put it
 Result:=-2;
 list:=CDRAllocate(d,blocks);
 if Length(list)<blocks then exit;
 //Write the data
 for i:=0 to blocks-1 do
 begin
  ptr:=CDROff(list[i]shr 8,list[i]AND$FF);
  for j:=0 to $FF do WriteByte(0,ptr+Cardinal(j));
  amt:=len-i*254;
  if amt>254 then amt:=254;
  if amt<0 then amt:=0;
  if i<blocks-1 then
  begin
   WriteByte(list[i+1]shr 8 ,ptr);
   WriteByte(list[i+1]AND$FF,ptr+1);
  end
  else
  begin
   WriteByte(0,ptr);
   WriteByte(amt+1,ptr+1); //Position of the last byte used
  end;
  for j:=0 to amt-1 do WriteByte(buffer[i*254+j],ptr+2+Cardinal(j));
 end;
 //Directory entry: always closed, locked if asked
 typ:=ft OR $80;
 if Pos('L',file_details.Attributes)>0 then typ:=typ OR $40;
 CDRFillSlot(Self,slot,typ,list[0]shr 8,list[0]AND$FF,name,blocks);
 //And our copy
 file_details.Parent       :=GetParent(d);
 file_details.Track        :=list[0]shr 8;
 file_details.Sector       :=list[0]AND$FF;
 file_details.Length       :=len;
 file_details.ShortFileType:=LeftStr(CDRFileTypes[ft],3);
 file_details.Filetype     :=Copy(CDRFileTypes[ft],4);
 file_details.Attributes   :='C';
 if(typ AND $40)=$40 then file_details.Attributes:='CL';
 file_details.DirRef       :=-1;
 i:=Length(FDisc[d].Entries);
 SetLength(FDisc[d].Entries,i+1);
 FDisc[d].Entries[i]:=file_details;
 CDRFreeSpaceMap;
 Result:=i;
end;

{-------------------------------------------------------------------------------
Create a directory: on a 1581 this is a partition (3 tracks to start with, made
bigger, as needed, while there is room after it)
-------------------------------------------------------------------------------}
function TDiscImage.CreateCDRDirectory(dirname,parent,attributes: String): Integer;
var
 d     : Integer=0;
 first : Integer=0;
 last  : Integer=0;
 t     : Integer=0;
 s     : Integer=0;
 run   : Integer=0;
 best  : Integer=0;
 bestT : Integer=0;
 slot  : Integer=0;
 k     : Integer=0;
 i     : Integer=0;
 tries : Integer=0;
 name  : TDIByteArray=nil;
 E     : TDirEntry;
 const ntr = 3; //Smallest a partition can be
begin
 Result:=-1;
 if CDRKind<>2 then exit;
 d:=CDRDirFromPath(Self,parent);
 if d<0 then exit;
 name:=StrToPet(dirname);
 if Length(name)=0 then name:=StrToPet('NEWDIR');
 Result:=-3;
 if CDRNameUsed(Self,d,PetToStr(name)) then exit;
 Result:=-2;
 for tries:=0 to 1 do
 begin
  //Find the longest run of free tracks (that does not cross track 40)
  CDRDirRange(d,first,last);
  best:=0;
  run :=0;
  for t:=first to last+1 do
  begin
   if(t<=last)and(t<>40)and(t<>CDRSysTrack(d))and(CDRTrackAllFree(d,t))then
    inc(run)
   else
   begin
    if run>best then
    begin
     best :=run;
     bestT:=t-run;
    end;
    run:=0;
   end;
  end;
  if best>=ntr then break;
  //No room: make the parent partition bigger, if it is one
  if(tries=1)or(d=0)or(not CDRGrowPartition(d,ntr))then exit;
 end;
 Result:=-4;
 slot:=CDRNewSlot(d);
 if slot<0 then exit;
 //Take the tracks, in the parent
 for t:=bestT to bestT+ntr-1 do
  for s:=0 to 39 do CDRBamSet(d,t,s,True);
 CDRWritePartition(bestT,ntr,name);
 CDRFillSlot(Self,slot,$85,bestT,0,name,ntr*40);
 //Our copy
 k:=Length(FDisc);
 SetLength(FDisc,k+1);
 ResetDir(FDisc[k]);
 FDisc[k].Directory:=PetToStr(name);
 FDisc[k].Title    :=FDisc[k].Directory;
 FDisc[k].Parent   :=d;
 FDisc[k].Sector   :=bestT;
 FDisc[k].BeenRead :=True;
 FDisc[k].Partition:=0;
 ResetDirEntry(E);
 E.Parent       :=GetParent(d);
 E.Filename     :=FDisc[k].Directory;
 E.Track        :=bestT;
 E.Sector       :=0;
 E.Length       :=ntr*$2800;
 E.ShortFileType:='CBM';
 E.Filetype     :=Copy(CDRFileTypes[5],4);
 E.Attributes   :='C';
 E.DirRef       :=k;
 i:=Length(FDisc[d].Entries);
 SetLength(FDisc[d].Entries,i+1);
 FDisc[d].Entries[i]:=E;
 CDRFreeSpaceMap;
 Result:=i;
end;

{-------------------------------------------------------------------------------
Remove a directory, and any inside it, from our copy of the tree
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRRemoveTree(d: Integer);
var
 c    : Integer=0;
 found: Boolean=True;
begin
 while found do
 begin
  found:=False;
  for c:=Length(FDisc)-1 downto 1 do
   if(not found)and(FDisc[c].Parent=d)then
   begin
    CDRRemoveTree(c);
    found:=True;
   end;
 end;
 RemoveDirectory(d);
 UpdateDirRef(d);
end;

{-------------------------------------------------------------------------------
Rename a file
-------------------------------------------------------------------------------}
function TDiscImage.RenameCDRFile(oldfilename: String;var newfilename: String):Integer;
var
 dir  : Cardinal=0;
 entry: Cardinal=0;
 slot : Integer=0;
 i    : Integer=0;
 name : TDIByteArray=nil;
begin
 Result:=-2; //File does not exist
 if not FileExists(oldfilename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 name:=StrToPet(newfilename);
 if Length(name)=0 then exit;
 Result:=-3;//Destination already exists
 if CDRNameUsed(Self,dir,PetToStr(name),entry) then exit;
 Result:=-2;
 slot:=CDRFindSlot(dir,FDisc[dir].Entries[entry]);
 if slot<0 then exit;
 for i:=0 to 15 do
  if i<Length(name) then WriteByte(name[i],slot+5+i)
                    else WriteByte($A0,slot+5+i);
 newfilename:=PetToStr(name);
 FDisc[dir].Entries[entry].Filename:=newfilename;
 //A partition also has its name in its header
 if FDisc[dir].Entries[entry].DirRef>=0 then
 begin
  for i:=0 to 15 do
   if i<Length(name) then WriteByte(name[i],CDROff(FDisc[dir].Entries[entry].Track,0)+4+Cardinal(i))
                     else WriteByte($A0,CDROff(FDisc[dir].Entries[entry].Track,0)+4+Cardinal(i));
  FDisc[FDisc[dir].Entries[entry].DirRef].Directory:=newfilename;
  FDisc[FDisc[dir].Entries[entry].DirRef].Title    :=newfilename;
 end;
 Result:=entry;
end;

{-------------------------------------------------------------------------------
Delete a file (as the drive does: the entry is marked as deleted, and the blocks
are freed in the BAM)
-------------------------------------------------------------------------------}
function TDiscImage.DeleteCDRFile(filename: String):Boolean;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
 slot  : Integer=0;
 i     : Integer=0;
 t     : Integer=0;
 s     : Integer=0;
 E     : TDirEntry;
 chain : TCDRList=nil;
 len   : Cardinal=0;
begin
 Result:=False;
 if not FileExists(filename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 E:=FDisc[dir].Entries[entry];
 slot:=CDRFindSlot(dir,E);
 if slot<0 then exit;
 if(E.DirRef>=0)or(E.ShortFileType='CBM')then
 begin //Partition: its blocks are all together
  t:=E.Track;
  s:=E.Sector;
  for i:=0 to Integer(E.Length div $100)-1 do
  begin
   CDRBamSet(dir,t,s,False);
   inc(s);
   if s>=CDRSecs(t) then begin s:=0; inc(t); end;
  end;
 end
 else
 begin
  chain:=CDRChain(E.Track,E.Sector,len);
  for i:=0 to Length(chain)-1 do
   CDRBamSet(dir,chain[i]shr 8,chain[i]AND$FF,False);
 end;
 WriteByte(0,slot+2); //Scratched
 if E.DirRef>=0 then CDRRemoveTree(E.DirRef);
 for i:=entry to Length(FDisc[dir].Entries)-2 do
  FDisc[dir].Entries[i]:=FDisc[dir].Entries[i+1];
 SetLength(FDisc[dir].Entries,Length(FDisc[dir].Entries)-1);
 CDRFreeSpaceMap;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Update a file's attributes (C = closed, L = locked)
-------------------------------------------------------------------------------}
function TDiscImage.UpdateCDRFileAttributes(filename,attributes: String):Boolean;
var
 dir  : Cardinal=0;
 entry: Cardinal=0;
 slot : Integer=0;
 typ  : Byte=0;
begin
 Result:=False;
 if not FileExists(filename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 slot:=CDRFindSlot(dir,FDisc[dir].Entries[entry]);
 if slot<0 then exit;
 typ:=ReadByte(slot+2)AND $3F;
 if Pos('C',attributes)>0 then typ:=typ OR $80;
 if Pos('L',attributes)>0 then typ:=typ OR $40;
 WriteByte(typ,slot+2);
 FDisc[dir].Entries[entry].Attributes:='';
 if(typ AND $80)=$80 then FDisc[dir].Entries[entry].Attributes:='C';
 if(typ AND $40)=$40 then
  FDisc[dir].Entries[entry].Attributes:=FDisc[dir].Entries[entry].Attributes+'L';
 Result:=True;
end;

{-------------------------------------------------------------------------------
Save as another Commodore disc format (1541, 1571 or 1581), copying the files
across. Directories can only go to a 1581; anything that can't be copied is
counted in 'skipped'.
-------------------------------------------------------------------------------}
function TDiscImage.SaveCDRAs(filename: String;minor: Byte;var skipped: Integer): Boolean;
var
 Dest: TDiscImage=nil;
 procedure CopyDir(d: Integer;destpath: String);
 var
  e     : Integer=0;
  r     : Integer=0;
  child : Integer=0;
  fname : String='';
  dname : String='';
  attr  : String='';
  buffer: TDIByteArray=nil;
  N     : TDirEntry;
  function CountFiles(dd: Integer): Integer;
  var
   x: Integer=0;
  begin
   Result:=0;
   for x:=0 to Length(FDisc[dd].Entries)-1 do
    if FDisc[dd].Entries[x].DirRef>=0 then
     inc(Result,CountFiles(FDisc[dd].Entries[x].DirRef))
    else inc(Result);
   if Result=0 then Result:=1; //The directory itself
  end;
 begin
  for e:=0 to Length(FDisc[d].Entries)-1 do
  begin
   fname:=GetParent(d)+DirSep+FDisc[d].Entries[e].Filename;
   child:=FDisc[d].Entries[e].DirRef;
   if child>=0 then
   begin
    if Dest.CDRKind=2 then
    begin
     dname:=FDisc[d].Entries[e].Filename;
     attr :='C';
     r:=Dest.CreateDirectory(dname,destpath,attr);
     if r>=0 then CopyDir(child,destpath+'\'+dname)
             else inc(skipped,CountFiles(child));
    end
    else inc(skipped,CountFiles(child));
   end
   else
   begin
    r:=-1;
    if ExtractCDRFile(fname,buffer) then
    begin
     ResetDirEntry(N);
     N.Filename     :=FDisc[d].Entries[e].Filename;
     N.ShortFileType:=FDisc[d].Entries[e].ShortFileType;
     N.Attributes   :=FDisc[d].Entries[e].Attributes;
     N.Parent       :=destpath;
     N.Length       :=Length(buffer);
     N.DirRef       :=-1;
     r:=Dest.WriteCDRFile(N,buffer);
    end;
    if r<0 then inc(skipped);
   end;
  end;
 end;
begin
 Result:=False;
 skipped:=0;
 if GetMajorFormatNumber<>diCommodore then exit;
 Dest:=TDiscImage.Create;
 try
  Dest.Fdisctitle:=FPartitions[0].Name;
  if Dest.FormatCDR(minor) then
  begin
   Dest.UpdateCDRDiscTitle(FPartitions[0].Name);
   CopyDir(0,Dest.Disc[0].Directory);
   Result:=Dest.SaveToFile(filename);
  end;
 finally
  Dest.Free;
 end;
end;

{-------------------------------------------------------------------------------
Save the PRG files as a T64 (tape image) file. Other file types, and files of
less than 2 bytes (no load address), are counted in 'skipped'.
-------------------------------------------------------------------------------}
function TDiscImage.SaveT64(filename: String;var skipped: Integer): Boolean;
var
 names : array of TDIByteArray=nil;
 datas : array of TDIByteArray=nil;
 hdr   : TDIByteArray=nil;
 n     : Integer=0;
 i     : Integer=0;
 j     : Integer=0;
 ofs   : Cardinal=0;
 start : Cardinal=0;
 name  : TDIByteArray=nil;
 F     : TFileStream=nil;
 procedure Collect(d: Integer);
 var
  e     : Integer=0;
  buffer: TDIByteArray=nil;
 begin
  for e:=0 to Length(FDisc[d].Entries)-1 do
   if FDisc[d].Entries[e].DirRef>=0 then Collect(FDisc[d].Entries[e].DirRef)
   else
    if(FDisc[d].Entries[e].ShortFileType='PRG')
    and(ExtractCDRFile(GetParent(d)+DirSep+FDisc[d].Entries[e].Filename,buffer))
    and(Length(buffer)>=2)then
    begin
     SetLength(names,n+1);
     SetLength(datas,n+1);
     names[n]:=StrToPet(FDisc[d].Entries[e].Filename);
     datas[n]:=buffer;
     inc(n);
    end
    else inc(skipped);
 end;
begin
 Result:=False;
 skipped:=0;
 if GetMajorFormatNumber<>diCommodore then exit;
 Collect(0);
 if n=0 then exit;
 //Header (64 bytes) and directory (32 bytes per file)
 SetLength(hdr,64+n*32);
 for i:=0 to Length(hdr)-1 do hdr[i]:=0;
 name:=nil;
 for i:=1 to Length('C64S tape image file') do
  hdr[i-1]:=Ord(('C64S tape image file')[i]);
 hdr[$20]:=$01; hdr[$21]:=$01;           //Version
 hdr[$22]:=n AND $FF; hdr[$23]:=n shr 8; //Directory entries
 hdr[$24]:=n AND $FF; hdr[$25]:=n shr 8; //Entries used
 name:=StrToPet(FPartitions[0].Name,24);
 for i:=0 to 23 do
  if i<Length(name) then hdr[$28+i]:=name[i] else hdr[$28+i]:=$20;
 ofs:=Length(hdr);
 for i:=0 to n-1 do
 begin
  j:=64+i*32;
  start:=datas[i][0]+datas[i][1]*$100;
  hdr[j+0]:=1;    //Normal tape file
  hdr[j+1]:=$82;  //PRG
  hdr[j+2]:=start AND $FF;
  hdr[j+3]:=start shr 8;
  hdr[j+4]:=(start+Cardinal(Length(datas[i]))-2)AND $FF;
  hdr[j+5]:=((start+Cardinal(Length(datas[i]))-2)shr 8)AND $FF;
  hdr[j+8] :=ofs AND $FF;
  hdr[j+9] :=(ofs shr 8)AND $FF;
  hdr[j+10]:=(ofs shr 16)AND $FF;
  hdr[j+11]:=(ofs shr 24)AND $FF;
  for start:=0 to 15 do
   if start<Cardinal(Length(names[i])) then hdr[j+16+start]:=names[i][start]
                                       else hdr[j+16+start]:=$20;
  inc(ofs,Length(datas[i])-2);
 end;
 try
  F:=TFileStream.Create(filename,fmCreate OR fmShareDenyNone);
  try
   F.Write(hdr[0],Length(hdr));
   for i:=0 to n-1 do
    if Length(datas[i])>2 then F.Write(datas[i][2],Length(datas[i])-2);
   Result:=True;
  finally
   F.Free;
  end;
 except
  Result:=False;
 end;
end;

{-------------------------------------------------------------------------------
Produce a report of the image's details
-------------------------------------------------------------------------------}
function TDiscImage.CDRReport{(CSV: Boolean)}: TStringList;
begin
 Result:=TStringList.Create;
 if GetDoubleSided then Result.Add('Double Sided') else Result.Add('Single Sided');
 Result.Add('Disc Size: '+IntToStr(FPartitions[0].TotalSize)+' bytes');
 Result.Add('Free Space: '+IntToStr(FPartitions[0].FreeSpace)+' bytes');
 Result.Add('Disc Name: '+FPartitions[0].Name);
 Result.Add('Root Address: 0x'+IntToHex(FPartitions[0].RootAddress,8));
 Result.Add('Tracks: '+IntToStr(Length(free_space_map[0])));
end;
