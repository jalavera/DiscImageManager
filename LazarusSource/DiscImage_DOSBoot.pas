//++++++++++++++++++ Rebuilding the boot sector of a DOS floppy +++++++++++++++++

{
A floppy whose boot sector is missing, damaged or replaced (by a game's own
loader, a copy protection or a virus) often still has a DOS FAT and root
directory. The first byte of the FAT (the media byte) says which floppy it is,
so a new boot sector can be written and the files read again.
}

const
 //Usual DOS floppies: sectors per cluster, root entries, sectors per track,
 //heads, sectors per FAT, total sectors, media byte
 CtDOSFloppies: array[0..9,0..6] of Cardinal=(
  (1, 64, 8,1,1, 320,$FE),   //160 KB
  (1, 64, 9,1,2, 360,$FC),   //180 KB
  (2,112, 8,2,1, 640,$FF),   //320 KB
  (2,112, 9,2,2, 720,$FD),   //360 KB
  (2,112, 8,2,2,1280,$FB),   //640 KB
  (2,112, 9,2,3,1440,$F9),   //720 KB
  (2,112,10,2,3,1600,$F9),   //800 KB (10 sectors per track)
  (1,224,15,2,7,2400,$F9),   //1.2 MB
  (1,224,18,2,9,2880,$F0),   //1.44 MB
  (2,240,36,2,9,5760,$F0));  //2.88 MB
 //Boot code, at $3E: shows the message, waits for a key, then INT 19h
 //(source: tests/nosys.asm)
 CtNoSysBoot: array[0..106] of Byte=(
  $FA,$31,$C0,$8E,$D0,$BC,$00,$7C,$8E,$D8,$FB,$BE,$60,$7C,$AC,$08,$C0,$74,
  $09,$B4,$0E,$BB,$07,$00,$CD,$10,$EB,$F2,$31,$C0,$CD,$16,$CD,$19,$0D,$0A,
  $44,$69,$73,$63,$20,$73,$65,$6E,$73,$65,$20,$73,$69,$73,$74,$65,$6D,$61,
  $2E,$0D,$0A,$50,$6F,$73,$65,$75,$2D,$68,$69,$20,$75,$6E,$20,$64,$69,$73,
  $63,$20,$64,$65,$20,$73,$69,$73,$74,$65,$6D,$61,$20,$69,$20,$70,$72,$65,
  $6D,$65,$75,$20,$75,$6E,$61,$20,$74,$65,$63,$6C,$61,$2E,$0D,$0A,$00);

{-------------------------------------------------------------------------------
Which usual floppy the FAT says this is (index in CtDOSFloppies, or -1).
shift is set when everything is one sector early (no boot sector at all).
-------------------------------------------------------------------------------}
function TDiscImage.CtGuessDOS(var shift: Boolean): Integer;
var
 i,f,best : Integer;
 at       : Cardinal;
 md       : Byte;
 diff,d   : Int64;
begin
 Result:=-1;
 shift :=False;
 if GetDataLength<160*1024 then exit;
 for i:=0 to 1 do
 begin
  if i=0 then at:=512 else at:=0;
  md:=ReadByte(at);
  if(md>=$F0)and(ReadByte(at+1)=$FF)and(ReadByte(at+2)=$FF)then
  begin
   //The floppy with this media byte nearest in size to the image
   best:=-1;
   diff:=High(Int64);
   for f:=0 to High(CtDOSFloppies) do
    if CtDOSFloppies[f,6]=md then
    begin
     d:=Abs(Int64(CtDOSFloppies[f,5])*512-GetDataLength);
     if d<diff then
     begin
      diff:=d;
      best:=f;
     end;
    end;
   //Without a boot sector, the second FAT has to be there too
   if(best>=0)and(i=1)then
    if ReadByte(at+CtDOSFloppies[best,4]*512)<>md then best:=-1;
   if best>=0 then
   begin
    shift :=i=1;
    Result:=best;
    exit;
   end;
  end;
 end;
end;

{-------------------------------------------------------------------------------
The floppy a boot sector can be rebuilt for, e.g. '360 KB' ('' if none).
noboot is set if there is no boot sector at all (everything moves on).
-------------------------------------------------------------------------------}
function TDiscImage.CanRebuildDOSBoot(var noboot: Boolean): String;
var
 i: Integer;
begin
 Result:='';
 noboot:=False;
 if GetDataLength=0 then exit;
 i:=CtGuessDOS(noboot);
 if i<0 then exit;
 case CtDOSFloppies[i,5] of
  2400: Result:='1.2 MB';
  2880: Result:='1.44 MB';
  5760: Result:='2.88 MB';
 else Result:=IntToStr(CtDOSFloppies[i,5]div 2)+' KB';
 end;
end;

{-------------------------------------------------------------------------------
Write a new boot sector (without a system: it says so if booted) with the
parameters of the floppy found, then read the disc as DOS. The container's own
layout is dropped: it becomes a plain raw image.
-------------------------------------------------------------------------------}
function TDiscImage.RebuildDOSBoot: Boolean;
var
 shift: Boolean=False;
 i    : Integer;
 x    : Cardinal;
 raw  : TDIByteArray=nil;
 fs   : Cardinal;
 total: Cardinal;
 md   : Byte;
 cap  : Cardinal;
 e,y  : Cardinal;
 blank: Boolean;
const
 OEM = 'DIM     ';
begin
 Result:=False;
 i:=CtGuessDOS(shift);
 if i<0 then exit;
 //Make the image the size of that floppy, if it was smaller
 if GetDataLength<CtDOSFloppies[i,5]*512 then
 begin
  x:=GetDataLength;
  SetDataLength(CtDOSFloppies[i,5]*512);
  while x<GetDataLength do begin WriteByte($F6,x); inc(x); end;
 end;
 //Nothing before the FAT: move it all one sector on (the last sector, after
 //the end of the filing system, goes)
 if shift then
 begin
  SetLength(raw,GetDataLength);
  for x:=0 to Length(raw)-1 do raw[x]:=ReadByte(x);
  for x:=Length(raw)-1 downto 512 do WriteByte(raw[x-512],x);
  raw:=nil;
 end;
 //The size of the FAT is where the second copy starts (some discs have
 //their own format with a smaller FAT than usual)
 md:=CtDOSFloppies[i,6];
 fs:=CtDOSFloppies[i,4];
 for x:=12 downto 1 do
  if(ReadByte(512+x*512)=md)and(ReadByte(513+x*512)=$FF)
  and(ReadByte(514+x*512)=$FF)then fs:=x;
 //A FAT this size can only hold so many clusters: the disc then ends there
 total:=CtDOSFloppies[i,5];
 cap:=(fs*512*2)div 3-2;
 if(total-1-2*fs-CtDOSFloppies[i,1]div 16)div CtDOSFloppies[i,0]>cap then
  total:=1+2*fs+CtDOSFloppies[i,1]div 16+cap*CtDOSFloppies[i,0];
 //The new boot sector
 for x:=0 to 511 do WriteByte(0,x);
 WriteByte($EB,0);
 WriteByte($3C,1);
 WriteByte($90,2);
 for x:=1 to 8 do WriteByte(Ord(OEM[x]),2+x);
 Write16b(512,Cardinal($0B));                     //Bytes per sector
 WriteByte(CtDOSFloppies[i,0],$0D);               //Sectors per cluster
 Write16b(1,Cardinal($0E));                       //Reserved sectors
 WriteByte(2,$10);                                //Number of FATs
 Write16b(CtDOSFloppies[i,1],Cardinal($11));      //Root entries
 Write16b(total,Cardinal($13));                   //Total sectors
 WriteByte(CtDOSFloppies[i,6],$15);               //Media byte
 Write16b(fs,Cardinal($16));                      //Sectors per FAT
 Write16b(CtDOSFloppies[i,2],Cardinal($18));      //Sectors per track
 Write16b(CtDOSFloppies[i,3],Cardinal($1A));      //Heads
 for x:=0 to High(CtNoSysBoot) do WriteByte(CtNoSysBoot[x],$3E+x);
 WriteByte($55,$1FE);
 WriteByte($AA,$1FF);
 //Root entries never written (still as formatted, all $F6) are not files
 for e:=0 to CtDOSFloppies[i,1]-1 do
 begin
  x:=(1+2*fs)*512+e*32;
  blank:=True;
  for y:=0 to 31 do if ReadByte(x+y)<>$F6 then blank:=False;
  if blank then for y:=0 to 31 do WriteByte(0,x+y);
 end;
 //Now a plain raw DOS floppy
 CtClear;
 FFormat:=diInvalidImg;
 Result:=IDImage;
 if Result then ReadImage;
end;
