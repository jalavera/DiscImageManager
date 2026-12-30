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
 //T64 or TAP tape file?
 if(FFormat=diInvalidImg)and((ID_TAP)or(ID_T64))then
 begin
  Result:=True;
  exit;
 end;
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
   //Many discs written by other tools or copiers leave the padding bytes at 0x00
   //instead of 0xA0, or have another value at offset 0x03, and the drive does not
   //mind. If the size is that of a D64 or D71 and the BAM looks like one, accept it.
   if(FFormat=diInvalidImg)and(ReadByte(BAM+$02)in[$41,$00])
   and(ReadByte(BAM)in[0,18])then
    case GetDataLength of
     174848,175531,196608,197376,205312,206114: //35, 40 and 42 tracks, with or without errors
      if(ReadByte(BAM+$A5)=$32)and(ReadByte(BAM+$A6)=$41)
      or(ctr>=4)or(ReadByte(BAM)=18)then FFormat:=diCommodore<<4;
     349696,351062: //1571
      if(ReadByte(BAM+$03)=$80)or(ReadByte(BAM+$A5)=$32)and(ReadByte(BAM+$A6)=$41)then
       FFormat:=diCommodore<<4+1;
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
PETSCII graphics characters $A1-$DF (unshifted mode) as Unicode. PetUni13 is
the Unicode 13 mapping (Symbols for Legacy Computing) by Rebecca Bettencourt,
but most systems (macOS among them) have no font with those characters, so the
names are shown with PetUni: the same, except that the 20 characters from that
block are replaced by similar ones from older blocks (scan lines, corners...),
which all systems can draw. Names typed or pasted with either are accepted. The
same graphics are also at $61-$7F ($60 for $C0) and $E1-$FE: those are given the
same character followed by U+FE0E (an invisible variation selector), so that the
exact bytes come back when the name is written.
-------------------------------------------------------------------------------}
const
 PetUni: array[$A1..$DF] of Cardinal=(
  $258C,$2584,$2594,$2581,$258F,$2592,$2595,$2B13,
  $25E4,$2590,$251C,$2597,$2514,$2510,$2582,$250C,
  $2534,$252C,$2524,$258E,$258D,$25E8,$2B12,$2580,
  $2583,$231F,$2596,$259D,$2518,$2598,$259A,$2500,
  $2660,$23AA,$23AF,$23BB,$23BA,$23BC,$2758,$2759,
  $256E,$2570,$256F,$231E,$2572,$2571,$231C,$231D,
  $25CF,$23BD,$2665,$23B8,$256D,$2573,$25CB,$2663,
  $23B9,$2666,$253C,$25E7,$2502,$3C0,$25E5
 );
 PetUni13: array[$A1..$DF] of Cardinal=(
  $258C,$2584,$2594,$2581,$258F,$2592,$2595,$1FB8F,
  $25E4,$1FB87,$251C,$2597,$2514,$2510,$2582,$250C,
  $2534,$252C,$2524,$258E,$258D,$1FB88,$1FB82,$1FB83,
  $2583,$1FB7F,$2596,$259D,$2518,$2598,$259A,$2500,
  $2660,$1FB72,$1FB78,$1FB77,$1FB76,$1FB7A,$1FB71,$1FB74,
  $256E,$2570,$256F,$1FB7C,$2572,$2571,$1FB7D,$1FB7E,
  $25CF,$1FB7B,$2665,$1FB70,$256D,$2573,$25CB,$2663,
  $1FB75,$2666,$253C,$1FB8C,$2502,$3C0,$25E5
 );
 PetAlt=$FE0E;

//A code point as UTF-8
function PetUTF8(u: Cardinal): String;
begin
 if u<$80 then Result:=Chr(u) else
 if u<$800 then Result:=Chr($C0 or(u shr 6))+Chr($80 or(u and$3F)) else
 if u<$10000 then Result:=Chr($E0 or(u shr 12))+Chr($80 or((u shr 6)and$3F))
                         +Chr($80 or(u and$3F))
 else Result:=Chr($F0 or(u shr 18))+Chr($80 or((u shr 12)and$3F))
             +Chr($80 or((u shr 6)and$3F))+Chr($80 or(u and$3F));
end;

//Read one UTF-8 code point at s[i], moving i on (an invalid byte is given as itself)
function PetNextUTF8(const s: String;var i: Integer): Cardinal;
var n,k: Integer; c: Byte;
begin
 c:=Ord(s[i]); inc(i);
 if c<$80 then exit(c);
 if(c and$E0)=$C0 then begin Result:=c and$1F; n:=1; end else
 if(c and$F0)=$E0 then begin Result:=c and$0F; n:=2; end else
 if(c and$F8)=$F0 then begin Result:=c and$07; n:=3; end else exit(c);
 for k:=1 to n do
  if(i<=Length(s))and((Ord(s[i])and$C0)=$80)then
  begin
   Result:=(Result shl 6)or(Ord(s[i])and$3F);
   inc(i);
  end
  else exit($FFFD);
end;

{-------------------------------------------------------------------------------
The PETSCII graphic ($A1-$DF) that a Unicode character stands for, as PetToStr
gives it or in the Unicode 13 mapping, or -1 if it is not one
-------------------------------------------------------------------------------}
function PetGraphic(u: Cardinal): Integer;
var k: Integer;
begin
 Result:=-1;
 if u<$80 then exit;
 for k:=$A1 to $DF do
  if(PetUni[k]=u)or(PetUni13[k]=u)then exit(k);
end;

//Read one UTF-8 character of s at i, moving i on
function PetNextChar(const s: String;var i: Integer): Cardinal;
begin
 Result:=PetNextUTF8(s,i);
end;

{-------------------------------------------------------------------------------
A name with PETSCII graphics, for places where the text is drawn by the system
(labels, window titles) rather than by DIM: each graphic becomes the nearest
character of the WGL4 set, which every Windows, macOS and Linux font has, and
the invisible variation selectors are left out. Only for showing, never to be
converted back.
-------------------------------------------------------------------------------}
function PetPlainText(const s: String): String;
const
 Plain: array[$A1..$DF] of Cardinal=(
  $258C,$2584,$AF,$5F,$7C,$2592,$7C,$2592,     //A1-A8
  $2580,$2590,$251C,$2584,$2514,$2510,$5F,$250C,//A9-B0
  $2534,$252C,$2524,$258C,$258C,$2590,$2580,$2580,//B1-B8
  $2584,$2518,$2584,$2580,$2518,$2580,$2592,$2500,//B9-C0
  $2660,$2502,$2500,$AF,$AF,$5F,$2502,$2502,   //C1-C8
  $2510,$2514,$2518,$2514,$5C,$2F,$250C,$2510, //C9-D0
  $25CF,$5F,$2665,$2502,$250C,$58,$25CB,$2663, //D1-D8
  $2502,$2666,$253C,$2592,$2502,$3C0,$2580     //D9-DF
 );
var
 i: Integer=1;
 u: Cardinal=0;
 g: Integer=0;
begin
 Result:='';
 while i<=Length(s) do
 begin
  u:=PetNextUTF8(s,i);
  if u=PetAlt then continue;
  g:=PetGraphic(u);
  if PetShifted then
  begin
   //Shifted set: A-Z are lower case, the graphics $C1-$DA are the capitals
   if(u>=Ord('A'))and(u<=Ord('Z'))then u:=u+32
   else if(g>=$C1)and(g<=$DA)then begin u:=g-$80; g:=-1; end
   else if g=$BA then begin u:=$221A; g:=-1; end; //A tick
  end;
  if g>=0 then u:=Plain[g];
  Result:=Result+PetUTF8(u);
 end;
end;

{-------------------------------------------------------------------------------
Converts PETSCII bytes (as stored in a Commodore directory) into a string.
Unshifted (upper case/graphics) mode, as the names appear on the C64/VIC-20:
$20-$5D are as ASCII (letters upper case), $5C is a pound sign, $5E an up
arrow, $5F a left arrow, and the graphics are the matching Unicode characters.
Anything else is shown as {XX}, so that it can be converted back exactly. The
name ends at the first shifted space ($A0).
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
   $A1..$DF  : Result:=Result+PetUTF8(PetUni[c]);
   $60..$7F  : Result:=Result+PetUTF8(PetUni[c+$60])+PetUTF8(PetAlt);
   $E1..$FE  : Result:=Result+PetUTF8(PetUni[c-$40])+PetUTF8(PetAlt);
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
 j : Integer=0;
 k : Integer=0;
 u : Cardinal=0;
 g : Integer=0;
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
  if c>=$80 then //Some other UTF-8 character: a PETSCII graphic, or a '-'
  begin
   j:=i;
   u:=PetNextUTF8(s,j);
   g:=-1;
   for k:=$A1 to $DF do if(PetUni[k]=u)or(PetUni13[k]=u)then begin g:=k; break; end;
   if g>=0 then
   begin
    i:=j;
    //Followed by the variation selector: the other copy of the graphic
    if i<=Length(s) then
    begin
     u:=PetNextUTF8(s,j);
     if u=PetAlt then
     begin
      i:=j;
      if g>=$C0 then g:=g-$60 else g:=g+$40;
     end;
    end;
    Add(g);
   end
   else
   if u=PetAlt then i:=j //A stray variation selector: nothing
   else
   begin
    Add($2D);
    i:=j;
   end;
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
   if(ft=0)and(blocks=0)then
    //A DEL entry of 0 blocks is a separator line of the listing: its track and
    //sector often point at the BAM or the directory, which are not its data
    E.Length:=0
   else
   begin
    chain:=CDRChain(E.Track,E.Sector,len);
    E.Length:=len;
    //PRG: the load address is its first two bytes
    if(ft=2)and(len>=2)then
     E.LoadAddr:=ReadByte(CDROff(E.Track,E.Sector)+2)
                +ReadByte(CDROff(E.Track,E.Sector)+3)*$100;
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
 if CDRIsTape then
 begin
  CDRReadTape;
  Result:=True;
  exit;
 end;
 if CDRIsTap then
 begin
  CDRReadTap;
  Result:=True;
  exit;
 end;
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
 //A new, empty, recording (C64, PAL)
 if CDRIsTap then
 begin
  SetDataLength($14);
  for t:=1 to 12 do WriteByte(Ord(('C64-TAPE-RAW')[t]),t-1);
  WriteByte(1,$0C); //Version 1
  for t:=$0D to $13 do WriteByte(0,t);
  ReadCDRDisc;
  Result:=True;
  exit;
 end;
 //A new, empty, tape
 if CDRIsTape then
 begin
  SetDataLength(64);
  for t:=0 to 63 do WriteByte(0,t);
  name:=StrToPet(Fdisctitle,24);
  for t:=0 to 23 do
   if t<Length(name) then WriteByte(name[t],$28+t) else WriteByte($20,$28+t);
  CDRTapeStore(nil,nil,nil);
  Result:=True;
  exit;
 end;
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
 if CDRIsTape or CDRIsTap then
 begin
  free_space_map:=nil;
  FPartitions[0].FreeSpace:=0;
  exit;
 end;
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
 Result:=False;
 if CDRIsTap then exit; //Raw tapes are read only
 if CDRIsTape then
 begin
  name:=StrToPet(title,24);
  for i:=0 to 23 do
   if i<Length(name) then WriteByte(name[i],$28+i) else WriteByte($20,$28+i);
  FPartitions[0].Name:=PetToStr(name);
  Fdisctitle:=FPartitions[0].Name;
  Result:=True;
  exit;
 end;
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
 names : TDIByteArrayList=nil;
 datas : TDIByteArrayList=nil;
 types : TDIByteArray=nil;
begin
 Result:=False;
 buffer:=nil;
 if not FileExists(filename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 E:=FDisc[dir].Entries[entry];
 if E.DirRef>=0 then exit; //Directories are not extracted as files
 if CDRIsTap then
 begin
  if E.Sector<Cardinal(Length(FTapDatas)) then
  begin
   buffer:=Copy(FTapDatas[E.Sector]);
   Result:=True;
  end;
  exit;
 end;
 if CDRIsTape then
 begin
  if E.Sector<Cardinal(CDRTapeParse(names,datas,types)) then
  begin
   buffer:=datas[E.Sector];
   Result:=True;
  end;
  exit;
 end;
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
 if(E.ShortFileType='DEL')and(E.Length=0)then //Separator line: no data
 begin
  SetLength(buffer,0);
  Result:=True;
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
 names : TDIByteArrayList=nil;
 datas : TDIByteArrayList=nil;
 types : TDIByteArray=nil;
 tn    : Integer=0;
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
 //A tape: add it to the end
 if CDRIsTape or CDRIsTap then
 begin
  //Needs a load address (but a SEQ on a TAP does not); no DEL files
  if((Length(buffer)<2)and not(CDRIsTap and(ft=1)))or(ft=0)then exit;
  if CDRIsTap and(ft=3)then ft:=2; //(a tape has no USR files)
  tn:=CDRTapeParse(names,datas,types);
  SetLength(names,tn+1);
  SetLength(datas,tn+1);
  SetLength(types,tn+1);
  names[tn]:=name;
  datas[tn]:=Copy(buffer);
  types[tn]:=ft;
  CDRTapeStore(names,datas,types);
  if tn<Length(FDisc[0].Entries) then
  begin
   file_details:=FDisc[0].Entries[tn];
   Result:=tn;
  end;
  exit;
 end;
 len:=Length(buffer);
 //A DEL entry with no data is a separator line of the listing: just the entry,
 //pointing where the original pointed (often the BAM), with 0 blocks
 if(ft=0)and(len=0)then
 begin
  Result:=-4;//Catalogue full
  slot:=CDRNewSlot(d);
  if slot<0 then exit;
  typ:=$80;
  if Pos('L',file_details.Attributes)>0 then typ:=typ OR $40;
  if not CDRValidTS(file_details.Track,file_details.Sector) then
  begin
   file_details.Track :=0;
   file_details.Sector:=0;
  end;
  CDRFillSlot(Self,slot,typ,file_details.Track,file_details.Sector,name,0);
  file_details.Parent       :=GetParent(d);
  file_details.Length       :=0;
  file_details.ShortFileType:=LeftStr(CDRFileTypes[0],3);
  file_details.Filetype     :=Copy(CDRFileTypes[0],4);
  file_details.Attributes   :='C';
  if(typ AND $40)=$40 then file_details.Attributes:='CL';
  file_details.DirRef       :=-1;
  file_details.LoadAddr     :=0;
  file_details.ExecAddr     :=0;
  i:=Length(FDisc[d].Entries);
  SetLength(FDisc[d].Entries,i+1);
  FDisc[d].Entries[i]:=file_details;
  CDRFreeSpaceMap;
  Result:=i;
  exit;
 end;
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
 file_details.LoadAddr     :=0;
 if(ft=2)and(len>=2)then file_details.LoadAddr:=buffer[0]+buffer[1]*$100;
 file_details.ExecAddr     :=0;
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
 names  : TDIByteArrayList=nil;
 datas  : TDIByteArrayList=nil;
 types  : TDIByteArray=nil;
 tn      : Integer=0;
begin
 Result:=-2; //File does not exist
 if not FileExists(oldfilename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 name:=StrToPet(newfilename);
 if Length(name)=0 then exit;
 Result:=-3;//Destination already exists
 if CDRNameUsed(Self,dir,PetToStr(name),entry) then exit;
 Result:=-2;
 if CDRIsTape or CDRIsTap then
 begin
  tn:=CDRTapeParse(names,datas,types);
  if FDisc[dir].Entries[entry].Sector>=Cardinal(tn) then exit;
  names[FDisc[dir].Entries[entry].Sector]:=name;
  CDRTapeStore(names,datas,types);
  newfilename:=FDisc[dir].Entries[entry].Filename;
  Result:=entry;
  exit;
 end;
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
 names : TDIByteArrayList=nil;
 datas : TDIByteArrayList=nil;
 types : TDIByteArray=nil;
 tn    : Integer=0;
begin
 Result:=False;
 if not FileExists(filename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 E:=FDisc[dir].Entries[entry];
 if CDRIsTape or CDRIsTap then
 begin
  tn:=CDRTapeParse(names,datas,types);
  if E.Sector>=Cardinal(tn) then exit;
  for i:=E.Sector to tn-2 do
  begin
   names[i]:=names[i+1];
   datas[i]:=datas[i+1];
   types[i]:=types[i+1];
  end;
  SetLength(names,tn-1);
  SetLength(datas,tn-1);
  SetLength(types,tn-1);
  CDRTapeStore(names,datas,types);
  Result:=True;
  exit;
 end;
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
 if not((E.ShortFileType='DEL')and(Read16b(slot+$1E)=0))then //Separator lines own no sectors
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
 if CDRIsTape or CDRIsTap then begin Result:=True; exit; end; //Tapes have no attributes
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
Build a T64 tape file. datas[] hold each file as a PRG (load address first).
types[] are the Commodore file types (1 SEQ, 2 PRG, 3 USR).
-------------------------------------------------------------------------------}
function BuildT64(const title: TDIByteArray;const names,datas: TDIByteArrayList;
                  const types: TDIByteArray): TDIByteArray;
var
 n    : Integer=0;
 m    : Integer=0;
 i    : Integer=0;
 j    : Integer=0;
 k    : Integer=0;
 ofs  : Cardinal=0;
 start: Cardinal=0;
 len  : Cardinal=0;
const
 sig = 'C64S tape image file';
begin
 Result:=nil;
 n:=Length(datas);
 m:=n;
 if m<1 then m:=1; //At least one directory entry (an empty one)
 SetLength(Result,64+m*32);
 for i:=0 to Length(Result)-1 do Result[i]:=0;
 for i:=1 to Length(sig) do Result[i-1]:=Ord(sig[i]);
 Result[$20]:=$01; Result[$21]:=$01;           //Version
 Result[$22]:=m AND $FF; Result[$23]:=m shr 8; //Directory entries
 Result[$24]:=n AND $FF; Result[$25]:=n shr 8; //Entries used
 for i:=0 to 23 do
  if i<Length(title) then Result[$28+i]:=title[i] else Result[$28+i]:=$20;
 ofs:=Length(Result);
 for i:=0 to n-1 do
 begin
  j:=64+i*32;
  start:=0;
  len  :=0;
  if Length(datas[i])>=2 then
  begin
   start:=datas[i][0]+datas[i][1]*$100;
   len  :=Length(datas[i])-2;
  end;
  Result[j+0]:=1;                  //Normal tape file
  Result[j+1]:=types[i] OR $80;    //Commodore file type (closed)
  Result[j+2]:=start AND $FF;
  Result[j+3]:=start shr 8;
  Result[j+4]:=(start+len)AND $FF; //End address (one past the last byte)
  Result[j+5]:=((start+len)shr 8)AND $FF;
  Result[j+8] :=ofs AND $FF;
  Result[j+9] :=(ofs shr 8)AND $FF;
  Result[j+10]:=(ofs shr 16)AND $FF;
  Result[j+11]:=(ofs shr 24)AND $FF;
  for k:=0 to 15 do
   if k<Length(names[i]) then Result[j+16+k]:=names[i][k]
                         else Result[j+16+k]:=$20;
  inc(ofs,len);
 end;
 //The data
 SetLength(Result,ofs);
 ofs:=64+m*32;
 for i:=0 to n-1 do
  if Length(datas[i])>2 then
  begin
   for k:=2 to Length(datas[i])-1 do Result[ofs+Cardinal(k)-2]:=datas[i][k];
   inc(ofs,Length(datas[i])-2);
  end;
end;

{-------------------------------------------------------------------------------
Save the PRG files as a T64 (tape image) file. Other file types, and files of
less than 2 bytes (no load address), are counted in 'skipped'.
-------------------------------------------------------------------------------}
function TDiscImage.SaveT64(filename: String;var skipped: Integer): Boolean;
var
 names : TDIByteArrayList=nil;
 datas : TDIByteArrayList=nil;
 types : TDIByteArray=nil;
 n     : Integer=0;
 buffer: TDIByteArray=nil;
 F     : TFileStream=nil;
 procedure Collect(d: Integer);
 var
  e  : Integer=0;
  buf: TDIByteArray=nil;
 begin
  for e:=0 to Length(FDisc[d].Entries)-1 do
   if FDisc[d].Entries[e].DirRef>=0 then Collect(FDisc[d].Entries[e].DirRef)
   else
    if(FDisc[d].Entries[e].ShortFileType='PRG')
    and(ExtractCDRFile(GetParent(d)+DirSep+FDisc[d].Entries[e].Filename,buf))
    and(Length(buf)>=2)then
    begin
     SetLength(names,n+1);
     SetLength(datas,n+1);
     SetLength(types,n+1);
     names[n]:=StrToPet(FDisc[d].Entries[e].Filename);
     datas[n]:=buf;
     types[n]:=2;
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
 buffer:=BuildT64(StrToPet(FPartitions[0].Name,24),names,datas,types);
 try
  F:=TFileStream.Create(filename,fmCreate OR fmShareDenyNone);
  try
   F.Write(buffer[0],Length(buffer));
   Result:=True;
  finally
   F.Free;
  end;
 except
  Result:=False;
 end;
end;

{-------------------------------------------------------------------------------
Is the open image a T64 tape file?
-------------------------------------------------------------------------------}
function TDiscImage.CDRIsTape: Boolean;
begin
 Result:=(GetMajorFormatNumber=diCommodore)and(GetMinorFormatNumber=5);
end;

{-------------------------------------------------------------------------------
Identify a T64 tape file ("C64S tape image file", "C64 tape image file"...)
-------------------------------------------------------------------------------}
function TDiscImage.ID_T64: Boolean;
var
 sig: String='';
 i  : Integer=0;
begin
 Result:=False;
 if GetDataLength<64 then exit;
 for i:=0 to 31 do sig:=sig+Chr(ReadByte(i));
 if(Copy(sig,1,3)='C64')and(Pos('TAPE',UpperCase(sig))>0)
 and(Pos('TAPE-RAW',UpperCase(sig))=0)then
 begin
  ResetVariables;
  FFormat:=diCommodore<<4+5;
  Result:=True;
 end;
end;

{-------------------------------------------------------------------------------
Read the files of a T64. Many T64s have a wrong header (entries used, end
address), so this goes by what is actually in the file, as VICE does.
datas[] are given as PRGs (load address first). Returns the number of files.
-------------------------------------------------------------------------------}
function TDiscImage.CDRTapeParse(var names,datas: TDIByteArrayList;
                                 var types: TDIByteArray): Integer;
var
 size  : Cardinal=0;
 maxe  : Integer=0;
 i     : Integer=0;
 j     : Integer=0;
 k     : Integer=0;
 e     : Cardinal=0;
 n     : Integer=0;
 start : Cardinal=0;
 endA  : Cardinal=0;
 off   : Cardinal=0;
 len   : Int64=0;
 next  : Cardinal=0;
 t     : Byte=0;
 offs  : array of Cardinal=nil;
 lens  : array of Int64=nil;
 starts: array of Cardinal=nil;
 nm    : TDIByteArray=nil;
begin
 names:=nil;
 datas:=nil;
 types:=nil;
 Result:=0;
 if CDRIsTap then begin Result:=CDRTapParse(names,datas,types); exit; end;
 size:=GetDataLength;
 if size<64 then exit;
 maxe:=Read16b($22);
 if maxe=0 then maxe:=Read16b($24);
 if maxe>(Integer(size)-64)div 32 then maxe:=(Integer(size)-64)div 32;
 n:=0;
 for i:=0 to maxe-1 do
 begin
  e:=64+Cardinal(i)*32;
  if ReadByte(e)=0 then continue; //Empty entry
  start:=Read16b(e+2);
  endA :=Read16b(e+4);
  off  :=Read32b(e+8);
  if(off<64)or(off>=size)then continue;
  //Name: 16 bytes, padded with spaces (or shifted spaces)
  nm:=nil;
  SetLength(nm,16);
  for j:=0 to 15 do nm[j]:=ReadByte(e+16+Cardinal(j));
  k:=16;
  while(k>0)and((nm[k-1]=$20)or(nm[k-1]=$A0))do dec(k);
  SetLength(nm,k);
  t:=ReadByte(e+1)AND $07;
  if(t=0)or(t>3)then t:=2; //PRG if unknown (T64s often have 0 here)
  SetLength(names,n+1);
  SetLength(types,n+1);
  SetLength(offs,n+1);
  SetLength(lens,n+1);
  SetLength(starts,n+1);
  names[n] :=nm;
  types[n] :=t;
  offs[n]  :=off;
  starts[n]:=start;
  lens[n]  :=Int64(endA)-Int64(start);
  inc(n);
 end;
 //Check the lengths against where the next file starts, and the file size
 for i:=0 to n-1 do
 begin
  next:=size;
  for j:=0 to n-1 do
   if(offs[j]>offs[i])and(offs[j]<next)then next:=offs[j];
  len:=lens[i];
  if(len<=0)or(offs[i]+len>next)then len:=next-offs[i];
  lens[i]:=len;
 end;
 SetLength(datas,n);
 for i:=0 to n-1 do
 begin
  SetLength(datas[i],lens[i]+2);
  datas[i][0]:=starts[i]AND $FF;
  datas[i][1]:=starts[i]shr 8;
  for j:=0 to lens[i]-1 do datas[i][j+2]:=ReadByte(offs[i]+Cardinal(j));
 end;
 Result:=n;
end;

{-------------------------------------------------------------------------------
Replace the T64 with these files (a clean header), and read it again
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRTapeStore(const names,datas: TDIByteArrayList;
                                  const types: TDIByteArray);
var
 ttl : TDIByteArray=nil;
 buffer: TDIByteArray=nil;
 i     : Integer=0;
begin
 if CDRIsTap then begin CDRTapStore(names,datas,types); exit; end;
 //Keep the tape name as it is
 SetLength(ttl,24);
 for i:=0 to 23 do
  if GetDataLength>=64 then ttl[i]:=ReadByte($28+i) else ttl[i]:=$20;
 buffer:=BuildT64(ttl,names,datas,types);
 SetDataLength(Length(buffer));
 for i:=0 to Length(buffer)-1 do WriteByte(buffer[i],i);
 ReadCDRDisc;
end;

{-------------------------------------------------------------------------------
Read a T64 into the (single, flat) directory
-------------------------------------------------------------------------------}
procedure TDiscImage.CDRReadTape;
var
 names: TDIByteArrayList=nil;
 datas: TDIByteArrayList=nil;
 types: TDIByteArray=nil;
 ttl: TDIByteArray=nil;
 n    : Integer=0;
 i    : Integer=0;
 k    : Integer=0;
 nm   : String='';
 E    : TDirEntry;
begin
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 FPartitions[0].DirSep:='\';
 FHasDirs:=False;
 //Tape name
 SetLength(ttl,24);
 for i:=0 to 23 do ttl[i]:=ReadByte($28+i);
 k:=24;
 while(k>0)and((ttl[k-1]=$20)or(ttl[k-1]=$A0)or(ttl[k-1]=0))do dec(k);
 SetLength(ttl,k);
 FPartitions[0].Name:=PetToStr(ttl);
 Fdisctitle:=FPartitions[0].Name;
 FPartitions[0].TotalSize:=GetDataLength;
 FPartitions[0].FreeSpace:=0;
 free_space_map:=nil;
 FDisc[0].Directory:=FPartitions[0].RootName;
 FDisc[0].Title    :=FPartitions[0].RootName;
 FDisc[0].Parent   :=-1;
 FDisc[0].BeenRead :=True;
 n:=CDRTapeParse(names,datas,types);
 SetLength(FDisc[0].Entries,0);
 for i:=0 to n-1 do
 begin
  ResetDirEntry(E);
  //Tapes can have two files of the same name: these are told apart here
  nm:=PetToStr(names[i]);
  k:=1;
  while CDRNameUsed(Self,0,nm,i) do
  begin
   inc(k);
   nm:=PetToStr(names[i])+' #'+IntToStr(k);
  end;
  E.Parent       :=FDisc[0].Directory;
  E.Filename     :=nm;
  E.ShortFileType:=LeftStr(CDRFileTypes[types[i]],3);
  E.Filetype     :=Copy(CDRFileTypes[types[i]],4);
  E.Attributes   :='C';
  E.Length       :=Length(datas[i]);
  if(types[i]=2)and(Length(datas[i])>=2)then
   E.LoadAddr:=datas[i][0]+datas[i][1]*$100;
  E.Track        :=0;
  E.Sector       :=i; //Which file on the tape
  E.DirRef       :=-1;
  SetLength(FDisc[0].Entries,i+1);
  FDisc[0].Entries[i]:=E;
 end;
end;

{-------------------------------------------------------------------------------
Which machine a PRG's load address is for
-------------------------------------------------------------------------------}
function CDRMemoryName(addr: Integer): String;
begin
 case addr of
  $1001: Result:='VIC-20';
  $0401: Result:='VIC-20 +3K';
  $1201: Result:='VIC-20 +8K';
  $0801: Result:='C64';
  $1C01: Result:='C128';
  -1   : Result:='';
 else Result:='$'+IntToHex(addr,4);
 end;
end;

{-------------------------------------------------------------------------------
Is this PRG a BASIC program? Gives the number of lines, or -1 if it is not
(the line links must go, one after the other, to the end of the program)
-------------------------------------------------------------------------------}
function CDRBasicLines(const b: TDIByteArray): Integer;
var
 load: Integer=0;
 pos : Integer=0;
 next: Integer=0;
 link: Integer=0;
begin
 Result:=-1;
 if Length(b)<4 then exit;
 load:=b[0]+b[1]*$100;
 pos:=2;
 Result:=0;
 while pos+1<Length(b) do
 begin
  link:=b[pos]+b[pos+1]*$100;
  if link=0 then exit; //End of the program
  //Find the end of this line
  next:=pos+4;
  while(next<Length(b))and(b[next]<>0)do inc(next);
  inc(next);
  if(next>=Length(b))or(link<>load+next-2)then
  begin
   Result:=-1;
   exit;
  end;
  inc(Result);
  pos:=next;
 end;
 Result:=-1; //No end marker
end;

{-------------------------------------------------------------------------------
Has this BASIC program got a SYS in it? (so it also has machine code)
-------------------------------------------------------------------------------}
function CDRHasSys(const b: TDIByteArray): Boolean;
var
 pos  : Integer=2;
 i    : Integer=0;
 quote: Boolean=False;
begin
 Result:=False;
 if CDRBasicLines(b)<=0 then exit;
 while(pos+1<Length(b))and(b[pos]+b[pos+1]<>0)do
 begin
  i:=pos+4;
  quote:=False;
  while(i<Length(b))and(b[i]<>0)do
  begin
   if b[i]=$22 then quote:=not quote;
   if(not quote)and(b[i]=$9E)then Result:=True; //SYS token
   inc(i);
  end;
  pos:=i+1;
 end;
end;

{-------------------------------------------------------------------------------
Move a BASIC program to a new address: the line links are worked out again
-------------------------------------------------------------------------------}
function CDRRelinkBasic(var b: TDIByteArray;addr: Integer): Boolean;
var
 pos : Integer=2;
 next: Integer=0;
 link: Integer=0;
begin
 Result:=CDRBasicLines(b)>=0;
 if not Result then exit;
 b[0]:=addr AND $FF;
 b[1]:=(addr shr 8)AND $FF;
 while pos+1<Length(b) do
 begin
  if b[pos]+b[pos+1]=0 then exit;
  next:=pos+4;
  while b[next]<>0 do inc(next);
  inc(next);
  link:=addr+next-2;
  b[pos]  :=link AND $FF;
  b[pos+1]:=(link shr 8)AND $FF;
  pos:=next;
 end;
end;

{-------------------------------------------------------------------------------
Load address of a file (from its first two bytes), or -1
-------------------------------------------------------------------------------}
function TDiscImage.CDRLoadAddress(filename: String): Integer;
var
 buffer: TDIByteArray=nil;
begin
 Result:=-1;
 if GetMajorFormatNumber<>diCommodore then exit;
 if ExtractCDRFile(filename,buffer) then
  if Length(buffer)>=2 then Result:=buffer[0]+buffer[1]*$100;
end;

{-------------------------------------------------------------------------------
Replace a file's data with data of the same length (written in place, so the
file keeps its place on the disc and in the directory)
-------------------------------------------------------------------------------}
function TDiscImage.CDRReplaceData(filename: String;const buffer: TDIByteArray): Boolean;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
 E     : TDirEntry;
 chain : TCDRList=nil;
 len   : Cardinal=0;
 i     : Integer=0;
 j     : Integer=0;
 src   : Integer=0;
 names : TDIByteArrayList=nil;
 datas : TDIByteArrayList=nil;
 types : TDIByteArray=nil;
begin
 Result:=False;
 if not FileExists(filename,dir,entry) then exit;
 if(dir>=Length(FDisc))or(entry>=Length(FDisc[dir].Entries))then exit;
 E:=FDisc[dir].Entries[entry];
 if(E.DirRef>=0)or(E.ShortFileType='CBM')then exit;
 if CDRIsTape or CDRIsTap then
 begin
  if E.Sector>=Cardinal(CDRTapeParse(names,datas,types)) then exit;
  if Length(datas[E.Sector])<>Length(buffer) then exit;
  datas[E.Sector]:=Copy(buffer);
  CDRTapeStore(names,datas,types);
  Result:=True;
  exit;
 end;
 if(E.ShortFileType='DEL')and(E.Length=0)then exit; //Separator line: no data to overwrite
 chain:=CDRChain(E.Track,E.Sector,len);
 if len<>Cardinal(Length(buffer)) then exit;
 src:=0;
 for i:=0 to Length(chain)-1 do
  for j:=0 to 253 do
   if src<Length(buffer) then
   begin
    WriteByte(buffer[src],CDROff(chain[i]shr 8,chain[i]AND$FF)+2+Cardinal(j));
    inc(src);
   end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Change the load address of a file. A BASIC program has its line links worked
out again ('basic' is set). Returns 0 if done, -1 if it could not be.
-------------------------------------------------------------------------------}
function TDiscImage.CDRSetLoadAddress(filename: String;addr: Integer;
                                      var basic: Boolean): Integer;
var
 buffer: TDIByteArray=nil;
 dir   : Cardinal=0;
 entry : Cardinal=0;
begin
 Result:=-1;
 basic:=False;
 if(addr<0)or(addr>$FFFF)then exit;
 if not ExtractCDRFile(filename,buffer) then exit;
 if Length(buffer)<2 then exit;
 basic:=CDRBasicLines(buffer)>=0;
 if basic then CDRRelinkBasic(buffer,addr)
 else
 begin
  buffer[0]:=addr AND $FF;
  buffer[1]:=addr shr 8;
 end;
 if CDRReplaceData(filename,buffer) then
 begin
  Result:=0;
  //Our copy (a tape is read again, so is already up to date)
  if(not(CDRIsTape or CDRIsTap))and(FileExists(filename,dir,entry))then
   if(dir<Length(FDisc))and(entry<Length(FDisc[dir].Entries))then
    FDisc[dir].Entries[entry].LoadAddr:=addr;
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
 if Length(free_space_map)>0 then
  Result.Add('Tracks: '+IntToStr(Length(free_space_map[0])));
 if CDRIsTap then
  Result.Add('Blocks that could not be read: '+IntToStr(FTapLost)
            +' (turbo loaders can not be read)');
end;

{===============================================================================
 Arranging the directory, and validating the disc (as the drive's V command)
===============================================================================}

{-------------------------------------------------------------------------------
Can the directory of this image be arranged (a Commodore disc, not a tape)?
-------------------------------------------------------------------------------}
function TDiscImage.CDRCanArrange: Boolean;
begin
 Result:=(GetMajorFormatNumber=diCommodore)and(not CDRIsTape)and(not CDRIsTap)
       and(Length(FDisc)>0);
end;

{-------------------------------------------------------------------------------
The slots in use of a directory, in their order (the same order as its entries)
-------------------------------------------------------------------------------}
function TDiscImage.CDRUsedSlots(d: Integer): TCDRList;
var
 slots: TCDRList=nil;
 i,n  : Integer;
begin
 Result:=nil;
 n:=0;
 slots:=CDRDirSlots(d);
 for i:=0 to Length(slots)-1 do
  if ReadByte(slots[i]+2)<>0 then
  begin
   SetLength(Result,n+1);
   Result[n]:=slots[i];
   inc(n);
  end;
end;

{-------------------------------------------------------------------------------
Move an entry of a directory to another place in the listing (the slots keep
their places: the 30 bytes of each entry are moved between them)
-------------------------------------------------------------------------------}
function TDiscImage.CDRMoveEntry(d,from,dest: Integer): Boolean;
var
 used : TCDRList=nil;
 data : array of array[0..29] of Byte;
 tmp  : array[0..29] of Byte;
 i,k,n: Integer;
begin
 Result:=False;
 if not CDRCanArrange then exit;
 if(d<0)or(d>=Length(FDisc))then exit;
 used:=CDRUsedSlots(d);
 n:=Length(used);
 if(from<0)or(from>=n)or(dest<0)or(dest>=n)then exit;
 if from=dest then exit(True);
 SetLength(data,n);
 for i:=0 to n-1 do
  for k:=0 to 29 do data[i][k]:=ReadByte(used[i]+2+Cardinal(k));
 tmp:=data[from];
 if from<dest then
  for i:=from to dest-1 do data[i]:=data[i+1]
 else
  for i:=from downto dest+1 do data[i]:=data[i-1];
 data[dest]:=tmp;
 for i:=0 to n-1 do
  for k:=0 to 29 do WriteByte(data[i][k],used[i]+2+Cardinal(k));
 //Read the directories again, so that the entries follow the new order
 ReadCDRDisc;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Put a separator line (a DEL entry of 0 blocks) at a place in the listing. The
name is in the same form as the others ('' gives a line of 16 dashes).
-------------------------------------------------------------------------------}
function TDiscImage.CDRInsertSeparator(d,at: Integer;name: String): Boolean;
var
 slot: Integer;
 used: TCDRList=nil;
 n   : Integer;
 nm  : TDIByteArray;
begin
 Result:=False;
 if not CDRCanArrange then exit;
 if(d<0)or(d>=Length(FDisc))then exit;
 if name='' then name:=StringOfChar('-',16);
 slot:=CDRNewSlot(d);
 if slot<0 then exit;
 nm:=StrToPet(name);
 //Closed DEL, pointing at the header of the directory, 0 blocks
 CDRFillSlot(Self,slot,$80,CDRSysTrack(d),0,nm,0);
 //Where it went, and then where it is wanted
 used:=CDRUsedSlots(d);
 n:=0;
 while(n<Length(used))and(used[n]<>slot)do inc(n);
 ReadCDRDisc;
 if at<0 then at:=0;
 if at>Length(used)-1 then at:=Length(used)-1;
 if n<Length(used) then CDRMoveEntry(d,n,at);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Validate the disc, as the drive's V(alidate) command does: which sectors the
directory, the files (and REL side sectors, GEOS info and VLIR records) and the
1581 partitions really use, against the BAM. Files whose chain is broken, that
share sectors, or whose block count is wrong, are reported. With fix, the BAM
(and the block counts) are written as they should be. Files left open (not
closed: "splat" files) are reported but kept. Returns the number of problems.
-------------------------------------------------------------------------------}
function TDiscImage.CDRValidate(fix: Boolean;report: TStringList): Integer;
var
 owner  : array of array of Integer; //-1 free, -2 system, else the file
 names  : array of String;
 used   : TCDRList=nil;
 i,t,s,n,k,blocks,count,ft,typ,sys,lost,claimed: Integer;
 slot   : Cardinal;
 msgs   : Integer=0;
 chain  : TCDRList=nil;
 len    : Cardinal=0;
 counts : array of Integer;
 procedure Note(const m: String);
 begin
  if report<>nil then report.Add(m);
 end;
 procedure Problem(const m: String);
 begin
  inc(msgs);
  Note(m);
 end;
 //Mark one sector for a file; false if it could not be
 function Mark(tt,ss,who: Integer): Boolean;
 begin
  Result:=False;
  if not CDRValidTS(tt,ss) then exit;
  if(tt>CDRTracks)then exit;
  if owner[tt][ss]=-2 then
  begin
   Problem(Format(CDRValMsg1,[names[who],tt,ss]));
   exit;
  end;
  if owner[tt][ss]>=0 then
  begin
   if owner[tt][ss]<>who then
    Problem(Format(CDRValMsg2,[names[owner[tt][ss]],names[who],tt,ss]));
   exit;
  end;
  owner[tt][ss]:=who;
  Result:=True;
 end;
 //Follow a chain of sectors, marking them; how many
 function Follow(tt,ss,who: Integer;var broken: Boolean): Integer;
 var nt,ns,guard: Integer; p: Cardinal;
 begin
  Result:=0;
  broken:=False;
  guard:=0;
  while tt<>0 do
  begin
   if(not CDRValidTS(tt,ss))or(tt>CDRTracks)then
   begin
    broken:=True;
    exit;
   end;
   if owner[tt][ss]=who then begin broken:=True; exit; end; //Loop
   Mark(tt,ss,who);
   inc(Result);
   p:=CDROff(tt,ss);
   nt:=ReadByte(p);
   ns:=ReadByte(p+1);
   tt:=nt; ss:=ns;
   inc(guard);
   if guard>4000 then begin broken:=True; exit; end;
  end;
 end;
 procedure SysSector(tt,ss: Integer);
 begin
  if CDRValidTS(tt,ss) then owner[tt][ss]:=-2;
 end;
var
 broken: Boolean;
 vt,vs : Integer;
 badcnt: Integer;
 bcnt,bbits: Cardinal;
 p     : Cardinal;
 j     : Integer;
begin
 Result:=0;
 if not CDRCanArrange then exit;
 //Everything starts free
 SetLength(owner,CDRTracks+1);
 for t:=1 to CDRTracks do
 begin
  SetLength(owner[t],CDRSecs(t));
  for s:=0 to CDRSecs(t)-1 do owner[t][s]:=-1;
 end;
 //The header, the BAM and the directory chain
 sys:=CDRSysTrack(0);
 SysSector(sys,0);
 case CDRKind of
  1: for k:=0 to CDRSecs(53)-1 do SysSector(53,k); //(the 1571 keeps all of track 53)
  2: begin SysSector(sys,1); SysSector(sys,2); end;
 end;
 slot:=CDROff(sys,0);
 t:=ReadByte(slot); s:=ReadByte(slot+1);
 n:=0;
 while(t<>0)and CDRValidTS(t,s)and(n<100)do
 begin
  if owner[t][s]=-2 then
   if not((t=sys)and(s=0))then break;
  SysSector(t,s);
  p:=CDROff(t,s);
  t:=ReadByte(p); s:=ReadByte(p+1);
  inc(n);
 end;
 //The files of the root
 used:=CDRUsedSlots(0);
 SetLength(names,Length(used));
 SetLength(counts,Length(used));
 for i:=0 to Length(used)-1 do
 begin
  slot:=used[i];
  names[i]:='"'+PetToStr(CDRReadName(Self,slot+5))+'"';
  counts[i]:=-1;
  typ:=ReadByte(slot+2);
  ft:=typ AND 7;
  blocks:=Read16b(slot+$1E);
  t:=ReadByte(slot+3); s:=ReadByte(slot+4);
  if(ft=0)and(blocks=0)then continue; //A separator line
  if(typ AND $80)=0 then
   Note(Format(CDRValMsg3,[names[i]]));
  if ft=5 then //CBM: a 1581 partition, its sectors in a row
  begin
   n:=0;
   vt:=t; vs:=s;
   for k:=1 to blocks do
   begin
    Mark(vt,vs,i);
    inc(n);
    inc(vs);
    if vs>=CDRSecs(vt) then begin vs:=0; inc(vt); end;
    if vt>CDRTracks then break;
   end;
   continue;
  end;
  count:=Follow(t,s,i,broken);
  if broken then Problem(Format(CDRValMsg4,[names[i]]));
  //REL: the side sectors too
  if ft=4 then
  begin
   inc(count,Follow(ReadByte(slot+$15),ReadByte(slot+$16),i,broken));
   if broken then Problem(Format(CDRValMsg5,[names[i]]));
  end
  else
  //GEOS: the info block, and the records of a VLIR file
  if(ReadByte(slot+$18)<>0)and CDRValidTS(ReadByte(slot+$15),ReadByte(slot+$16))then
  begin
   if Mark(ReadByte(slot+$15),ReadByte(slot+$16),i) then inc(count);
   if ReadByte(slot+$17)=1 then //VLIR: the first chain is the index
   begin
    p:=CDROff(t,s);
    for j:=1 to 127 do
    begin
     vt:=ReadByte(p+Cardinal(j*2));
     vs:=ReadByte(p+Cardinal(j*2+1));
     if vt=0 then continue;
     inc(count,Follow(vt,vs,i,broken));
    end;
   end;
  end;
  counts[i]:=count;
  if count<>blocks then
   Problem(Format(CDRValMsg6,[names[i],blocks,count]));
 end;
 //Against the BAM
 lost:=0; claimed:=0;
 for t:=1 to CDRTracks do
  for s:=0 to CDRSecs(t)-1 do
   if(owner[t][s]=-1)and(not CDRBamFree(0,t,s))then inc(lost)
   else if(owner[t][s]<>-1)and CDRBamFree(0,t,s)then inc(claimed);
 if lost>0 then
  Problem(Format(CDRValMsg7,[lost]));
 if claimed>0 then
  Problem(Format(CDRValMsg8,[claimed]));
 //The free counts of each track, against its bits
 badcnt:=0;
 for t:=1 to CDRTracks do
  if CDRBamPtr(0,t,bcnt,bbits) then
  begin
   n:=0;
   for s:=0 to CDRSecs(t)-1 do if CDRBamFree(0,t,s) then inc(n);
   if ReadByte(bcnt)<>n then inc(badcnt);
  end;
 if badcnt>0 then Problem(Format(CDRValMsg11,[badcnt]));
 if fix and(msgs>0)then
 begin
  for t:=1 to CDRTracks do
   for s:=0 to CDRSecs(t)-1 do
    //(set every sector: this also counts each track again)
    CDRBamSet(0,t,s,owner[t][s]<>-1);
  for i:=0 to Length(used)-1 do
   if(counts[i]>=0)and(counts[i]<>Read16b(used[i]+$1E))then
   begin
    WriteByte(counts[i]AND $FF,used[i]+$1E);
    WriteByte(counts[i]shr 8,used[i]+$1F);
   end;
  ReadCDRDisc;
  Note(CDRValMsg9);
 end;
 if msgs=0 then Note(CDRValMsg10);
 Result:=msgs;
end;

{-------------------------------------------------------------------------------
Give a new name to the entry at a place in the listing (by place, as separator
lines often share their names). The name is in the form PetToStr gives.
-------------------------------------------------------------------------------}
function TDiscImage.CDRRenameEntry(d,index: Integer;name: String): Boolean;
var
 used: TCDRList=nil;
 nm  : TDIByteArray;
 i   : Integer;
begin
 Result:=False;
 if not CDRCanArrange then exit;
 if(d<0)or(d>=Length(FDisc))then exit;
 used:=CDRUsedSlots(d);
 if(index<0)or(index>=Length(used))then exit;
 nm:=StrToPet(name);
 for i:=0 to 15 do
  if i<Length(nm) then WriteByte(nm[i],used[index]+5+Cardinal(i))
  else WriteByte($A0,used[index]+5+Cardinal(i));
 ReadCDRDisc;
 Result:=True;
end;
