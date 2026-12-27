unit OpticalCore;

{
Optical disc images for Disc Image Manager: sectors of .iso, .bin/.cue (raw
2352 byte sectors, any number of files, tracks and sessions, audio tracks),
read from the file as they are needed, so images of any size (CD, DVD,
Blu-ray, Ultra HD Blu-ray) can be opened.
Also: EDC and ECC of CD-ROM sectors (ECMA-130): checking, making and
correcting errors; CUE sheets; WAV files; and the list of unreadable sectors
of an image (a ddrescue map file, image.map).

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Math;

type
 TODBytes = array of Byte;

 //A track of a disc
 TODTrack = record
  Number    : Integer;  //1..99
  Session   : Integer;  //1..
  Mode      : Integer;  //0 audio, 1 Mode 1, 2 Mode 2 (XA, form 1 data)
  SecSize   : Integer;  //Bytes per sector in its file: 2048, 2336 or 2352
  FileName  : String;   //Its file (full path)
  FileOfs   : Int64;    //Where INDEX 01 starts, in that file
  Start     : Int64;    //Absolute LBA of INDEX 01
  Length    : Int64;    //Sectors from INDEX 01 on
  PregapFile: Int64;    //Sectors of INDEX 00 that are in the file
  Pregap    : Int64;    //PREGAP command: sectors not in the file
  Postgap   : Int64;    //POSTGAP command
  Title,
  Performer : String;   //CD-TEXT, from the CUE sheet
  Isrc      : String;
  Flags     : String;   //DCP, 4CH, PRE, SCMS
 end;
 TODTracks = array of TODTrack;

 //State of a sector, in the map of an image read from a drive
 TODSectorState = (ssGood, ssBad, ssUntried);

 { TODImage }

 TODImage = class
 private
  FFiles   : TStringList;   //Open files (Objects = TFileStream)
  FCache   : TODBytes;      //Last sectors read, of one track
  FCacheTrk: Integer;
  FCacheLBA: Int64;
  FCacheCnt: Integer;
  FBadList : array of Int64;//Sorted list of the start of each bad range
  FBadLen  : array of Int64;
  FCorrected,
  FUncorrect: Int64;        //Raw sectors repaired with ECC / not repairable
  function OpenFile(name: String): TFileStream;
  function FillCache(t: Integer;lba: Int64): Boolean;
 public
  Tracks     : TODTracks;
  CueName    : String;      //The CUE sheet, if any
  ImageName  : String;      //The .iso or the first .bin
  IsRaw      : Boolean;     //BIN/CUE (or a raw .bin without a CUE)
  Catalog    : String;      //CATALOG (UPC/EAN)
  DiscTitle,
  DiscPerformer: String;
  CDText     : String;      //CDTEXTFILE
  Comments   : TStringList; //REM lines that are not sessions
  RepairECC  : Boolean;     //Correct raw sectors with ECC as they are read
  constructor Create;
  destructor Destroy; override;
  procedure Close;
  function Open(filename: String): Boolean;
  function OpenISO(AFile: String): Boolean;
  function OpenCue(filename: String): Boolean;
  function OpenBin(AFile: String): Boolean;
  //Number of sectors (to the end of the last track)
  function SectorCount: Int64;
  function TrackOf(lba: Int64): Integer;
  function FirstDataTrack(session: Integer=0): Integer;
  function LastSession: Integer;
  function SessionStart(session: Integer): Int64;
  //2048 bytes of user data of a sector (data tracks). False if the sector
  //is not in the image, is audio, or is known to be bad.
  function ReadData(lba: Int64;var buf;count: Integer=1): Boolean;
  //The whole sector as it is in the file (2352 for raw; 2048 for ISO)
  function ReadRaw(lba: Int64;var buf): Boolean;
  //Audio of a track, from sector 'first' (relative to INDEX 01)
  function ReadAudio(t: Integer;first: Int64;count: Integer;var buf): Integer;
  //Bad sectors, from the map file beside the image
  procedure LoadMap(mapfile: String);
  function IsBad(lba: Int64): Boolean;
  function BadCount: Int64;
  property Corrected: Int64 read FCorrected;
  property Uncorrectable: Int64 read FUncorrect;
 end;

//EDC and ECC of CD-ROM sectors
procedure ODMakeSector(var s: array of Byte;lba: Int64;mode: Integer);
function ODCheckSector(const s: array of Byte): Integer; //0 ok, 1 bad, 2 not data
function ODRepairSector(var s: array of Byte): Boolean;
function ODSectorMode(const s: array of Byte): Integer;  //-1 not data, 1, 2 (form 1), 3 (form 2)
function ODEDC(const s: array of Byte;first,count: Integer): Cardinal;
procedure ODLBAToMSF(lba: Int64;var m,s,f: Byte);
function ODMSFToStr(sectors: Int64): String;
function ODStrToMSF(s: String): Int64;
function ODIsSync(const s: array of Byte): Boolean;
//WAV
function ODWavHeader(datalen: Int64): TODBytes;
function ODWavData(filename: String;var ofs,len: Int64): Boolean;
//CUE sheets
function ODWriteCue(cuefile: String;const tracks: TODTracks;
                    title,performer,catalog: String): Boolean;
//Map files (ddrescue's format)
function ODReadMap(mapfile: String;var pos,len: array of Int64;
                   var st: array of Char): Integer;

const
 ODGapFirst = 11250; //Lead-out + lead-in between sessions 1 and 2
 ODGapNext  =  6750; //...and between later ones
 ODPregap   =   150; //Pregap of the first track of a session

implementation

var
 EccF, EccB: array[0..255] of Byte;
 EdcLut    : array[0..255] of Cardinal;
 GfLog, GfExp: array[0..511] of Integer;

procedure InitTables;
var i,j: Integer; edc: Cardinal;
begin
 for i:=0 to 255 do
 begin
  j:=(i shl 1) xor (IfThen((i and $80)<>0,$11D,0));
  EccF[i]:=j and $FF;
  EccB[i xor (j and $FF)]:=i;
  edc:=i;
  for j:=0 to 7 do
   if(edc and 1)<>0 then edc:=(edc shr 1) xor $D8018001 else edc:=edc shr 1;
  EdcLut[i]:=edc;
 end;
 //GF(256) with the polynomial x^8+x^4+x^3+x^2+1 ($11D), primitive element 2
 j:=1;
 for i:=0 to 254 do
 begin
  GfExp[i]:=j; GfExp[i+255]:=j;
  GfLog[j]:=i;
  j:=j shl 1;
  if j>$FF then j:=j xor $11D;
 end;
 GfLog[0]:=-1;
end;

function ODEDC(const s: array of Byte;first,count: Integer): Cardinal;
var i: Integer;
begin
 Result:=0;
 for i:=first to first+count-1 do
  Result:=(Result shr 8) xor EdcLut[(Result xor s[i]) and $FF];
end;

//P and Q parity (ECM's method). src is the sector, from offset 12.
procedure EccBlock(var s: array of Byte;majc,minc,majm,mini,dest: Integer);
var
 size,maj,mn,idx: Integer;
 a,b,t: Byte;
begin
 size:=majc*minc;
 for maj:=0 to majc-1 do
 begin
  idx:=(maj shr 1)*majm+(maj and 1);
  a:=0; b:=0;
  for mn:=0 to minc-1 do
  begin
   t:=s[12+idx];
   inc(idx,mini); if idx>=size then dec(idx,size);
   a:=a xor t; b:=b xor t; a:=EccF[a];
  end;
  a:=EccB[EccF[a] xor b];
  s[dest+maj]:=a;
  s[dest+maj+majc]:=a xor b;
 end;
end;

procedure EccMake(var s: array of Byte;zeroaddr: Boolean);
var keep: array[0..3] of Byte; i: Integer;
begin
 if zeroaddr then for i:=0 to 3 do begin keep[i]:=s[12+i]; s[12+i]:=0; end;
 EccBlock(s,86,24,2,86,$81C);
 EccBlock(s,52,43,86,88,$8C8);
 if zeroaddr then for i:=0 to 3 do s[12+i]:=keep[i];
end;

function ODIsSync(const s: array of Byte): Boolean;
var i: Integer;
begin
 Result:=(s[0]=0)and(s[11]=0);
 if Result then for i:=1 to 10 do if s[i]<>$FF then Result:=False;
end;

function BCD(b: Byte): Byte; begin Result:=(b div 10)*16+(b mod 10); end;

procedure ODLBAToMSF(lba: Int64;var m,s,f: Byte);
var a: Int64;
begin
 a:=lba+150;
 m:=(a div (60*75))mod 100; s:=(a div 75)mod 60; f:=a mod 75;
end;

function ODMSFToStr(sectors: Int64): String;
begin
 Result:=Format('%.2d:%.2d:%.2d',[sectors div (60*75),(sectors div 75)mod 60,sectors mod 75]);
end;

function ODStrToMSF(s: String): Int64;
var p: TStringArray;
begin
 Result:=0;
 p:=Trim(s).Split(':');
 if Length(p)=3 then
  Result:=(StrToIntDef(p[0],0)*60+StrToIntDef(p[1],0))*75+StrToIntDef(p[2],0);
end;

{-------------------------------------------------------------------------------
Make sync, header, EDC and ECC of a raw sector, whose user data is in place
(mode 1: at 16; mode 2 form 1: subheader at 16, data at 24)
-------------------------------------------------------------------------------}
procedure ODMakeSector(var s: array of Byte;lba: Int64;mode: Integer);
var m,sc,f: Byte; i: Integer; e: Cardinal;
begin
 s[0]:=0; for i:=1 to 10 do s[i]:=$FF; s[11]:=0;
 ODLBAToMSF(lba,m,sc,f);
 s[12]:=BCD(m); s[13]:=BCD(sc); s[14]:=BCD(f);
 if mode=1 then
 begin
  s[15]:=1;
  e:=ODEDC(s,0,2064);
  for i:=0 to 3 do s[2064+i]:=(e shr(8*i))and$FF;
  for i:=2068 to 2075 do s[i]:=0;
  EccMake(s,False);
 end
 else
 begin
  s[15]:=2;
  //Form 1 unless the subheader says form 2
  if(s[18] and $20)=0 then
  begin
   e:=ODEDC(s,16,2056);
   for i:=0 to 3 do s[2072+i]:=(e shr(8*i))and$FF;
   EccMake(s,True);
  end
  else
  begin
   e:=ODEDC(s,16,2332);
   for i:=0 to 3 do s[2348+i]:=(e shr(8*i))and$FF;
  end;
 end;
end;

function ODSectorMode(const s: array of Byte): Integer;
begin
 Result:=-1;
 if not ODIsSync(s) then exit;
 case s[15] of
  1: Result:=1;
  2: if(s[18] and $20)<>0 then Result:=3 else Result:=2;
 end;
end;

function StoredEDC(const s: array of Byte;at: Integer): Cardinal;
begin
 Result:=s[at] or (s[at+1] shl 8) or (s[at+2] shl 16) or (Cardinal(s[at+3]) shl 24);
end;

function ODCheckSector(const s: array of Byte): Integer;
begin
 Result:=2;
 case ODSectorMode(s) of
  1: if ODEDC(s,0,2064)=StoredEDC(s,2064) then Result:=0 else Result:=1;
  2: if ODEDC(s,16,2056)=StoredEDC(s,2072) then Result:=0 else Result:=1;
  3: if(StoredEDC(s,2348)=0)or(ODEDC(s,16,2332)=StoredEDC(s,2348))then Result:=0
     else Result:=1;
 end;
end;

{-------------------------------------------------------------------------------
Correct a raw sector with its P and Q parity: each codeword can have one byte
wrong; P and Q passes are repeated while they correct something, so many more
errors can be put right. True if the EDC is right in the end.
-------------------------------------------------------------------------------}
function ODRepairSector(var s: array of Byte): Boolean;
var
 mode,pass,fixes: Integer;
 keep: array[0..3] of Byte;
 i: Integer;
 function Pass1(majc,minc,majm,mini,dest: Integer): Integer;
 var
  size,maj,mn,idx,n,k,pos,e: Integer;
  s0,s1,v: Byte;
  where: array[0..63] of Integer;
 begin
  Result:=0;
  size:=majc*minc;
  n:=minc+2; //Codeword length
  for maj:=0 to majc-1 do
  begin
   idx:=(maj shr 1)*majm+(maj and 1);
   s0:=0; s1:=0;
   for mn:=0 to minc-1 do
   begin
    where[mn]:=12+idx;
    inc(idx,mini); if idx>=size then dec(idx,size);
   end;
   where[minc]:=dest+maj; where[minc+1]:=dest+maj+majc;
   for k:=0 to n-1 do
   begin
    v:=s[where[k]];
    s0:=s0 xor v;
    if v<>0 then s1:=s1 xor GfExp[GfLog[v]+(n-1-k)];
   end;
   if(s0=0)and(s1=0)then continue;
   if(s0=0)or(s1=0)then continue; //More than one error: not here
   e:=(GfLog[s1]-GfLog[s0]+255)mod 255; //= n-1-pos
   pos:=n-1-e;
   if(pos<0)or(pos>=n)then continue;
   s[where[pos]]:=s[where[pos]] xor s0;
   inc(Result);
  end;
 end;
begin
 mode:=ODSectorMode(s);
 Result:=ODCheckSector(s)=0;
 if Result or not(mode in[1,2])then exit;
 if mode=2 then for i:=0 to 3 do begin keep[i]:=s[12+i]; s[12+i]:=0; end;
 for pass:=1 to 8 do
 begin
  fixes:=Pass1(86,24,2,86,$81C)+Pass1(52,43,86,88,$8C8);
  if mode=2 then
  begin
   for i:=0 to 3 do s[12+i]:=keep[i];
   Result:=ODCheckSector(s)=0;
   for i:=0 to 3 do s[12+i]:=0;
  end
  else Result:=ODCheckSector(s)=0;
  if Result or(fixes=0)then break;
 end;
 if mode=2 then for i:=0 to 3 do s[12+i]:=keep[i];
 Result:=ODCheckSector(s)=0;
end;

{-------------------------------------------------------------------------------
WAV files: a header for 44.1 kHz, 16 bit, stereo; and where the PCM data of
a WAV file is (only that format can go on a CD)
-------------------------------------------------------------------------------}
function ODWavHeader(datalen: Int64): TODBytes;
 procedure P32(at: Integer;v: Cardinal);
 begin
  Result[at]:=v and$FF; Result[at+1]:=(v shr 8)and$FF;
  Result[at+2]:=(v shr 16)and$FF; Result[at+3]:=(v shr 24)and$FF;
 end;
 procedure PS(at: Integer;t: String);
 var i: Integer;
 begin for i:=1 to Length(t) do Result[at+i-1]:=Ord(t[i]); end;
begin
 Result:=nil;
 SetLength(Result,44);
 PS(0,'RIFF'); P32(4,Cardinal(Min(datalen+36,$FFFFFFFF)));
 PS(8,'WAVEfmt '); P32(16,16);
 Result[20]:=1; Result[21]:=0; Result[22]:=2; Result[23]:=0; //PCM, stereo
 P32(24,44100); P32(28,44100*4);
 Result[32]:=4; Result[33]:=0; Result[34]:=16; Result[35]:=0;
 PS(36,'data'); P32(40,Cardinal(Min(datalen,$FFFFFFFF)));
end;

function ODWavData(filename: String;var ofs,len: Int64): Boolean;
var
 F: TFileStream;
 h: array[0..11] of Byte;
 c: array[0..7] of Byte;
 fmt: array[0..15] of Byte;
 id: String;
 sz: Int64;
 okfmt: Boolean=False;
begin
 Result:=False; ofs:=0; len:=0;
 try F:=TFileStream.Create(filename,fmOpenRead or fmShareDenyNone); except exit; end;
 try
  if(F.Read(h,12)<>12)or(Chr(h[0])+Chr(h[1])+Chr(h[2])+Chr(h[3])<>'RIFF')
  or(Chr(h[8])+Chr(h[9])+Chr(h[10])+Chr(h[11])<>'WAVE')then exit;
  while F.Read(c,8)=8 do
  begin
   id:=Chr(c[0])+Chr(c[1])+Chr(c[2])+Chr(c[3]);
   sz:=c[4] or(c[5] shl 8)or(c[6] shl 16)or(Int64(c[7]) shl 24);
   if id='fmt ' then
   begin
    if sz<16 then exit;
    F.Read(fmt,16);
    okfmt:=(fmt[0]=1)and(fmt[1]=0)and(fmt[2]=2)and(fmt[3]=0)
           and((fmt[4] or(fmt[5] shl 8)or(fmt[6] shl 16))=44100)and(fmt[14]=16);
    F.Seek(sz-16+(sz and 1),soCurrent);
   end
   else if id='data' then
   begin
    ofs:=F.Position;
    len:=Min(sz,F.Size-ofs);
    if sz=$FFFFFFFF then len:=F.Size-ofs; //Too big for the field
    Result:=okfmt;
    exit;
   end
   else F.Seek(sz+(sz and 1),soCurrent);
  end;
 finally
  F.Free;
 end;
end;

{-------------------------------------------------------------------------------
Write a CUE sheet, for one .bin file holding all the tracks
-------------------------------------------------------------------------------}
function ODWriteCue(cuefile: String;const tracks: TODTracks;
                    title,performer,catalog: String): Boolean;
var
 L: TStringList;
 t: Integer;
 lastfile: String='';
 sess: Integer=0;
 mode: String;
 function Q(s: String): String;
 begin Result:='"'+StringReplace(s,'"','''',[rfReplaceAll])+'"'; end;
begin
 Result:=False;
 L:=TStringList.Create;
 try
  if catalog<>'' then L.Add('CATALOG '+catalog);
  if performer<>'' then L.Add('PERFORMER '+Q(performer));
  if title<>'' then L.Add('TITLE '+Q(title));
  for t:=0 to Length(tracks)-1 do
  begin
   if(tracks[t].Session<>sess)and((Length(tracks)>0)and(tracks[Length(tracks)-1].Session>1))then
   begin
    sess:=tracks[t].Session;
    L.Add('REM SESSION '+Format('%.2d',[sess]));
   end;
   if tracks[t].FileName<>lastfile then
   begin
    lastfile:=tracks[t].FileName;
    L.Add('FILE '+Q(ExtractFileName(lastfile))+' BINARY');
   end;
   case tracks[t].Mode of
    0: mode:='AUDIO';
    1: mode:='MODE1/'+IntToStr(tracks[t].SecSize);
   else mode:='MODE2/'+IntToStr(tracks[t].SecSize);
   end;
   L.Add('  TRACK '+Format('%.2d',[tracks[t].Number])+' '+mode);
   if tracks[t].Flags<>'' then L.Add('    FLAGS '+tracks[t].Flags);
   if tracks[t].Isrc<>'' then L.Add('    ISRC '+tracks[t].Isrc);
   if tracks[t].Performer<>'' then L.Add('    PERFORMER '+Q(tracks[t].Performer));
   if tracks[t].Title<>'' then L.Add('    TITLE '+Q(tracks[t].Title));
   if tracks[t].Pregap>0 then L.Add('    PREGAP '+ODMSFToStr(tracks[t].Pregap));
   if tracks[t].PregapFile>0 then
   begin
    L.Add('    INDEX 00 '+ODMSFToStr((tracks[t].FileOfs div tracks[t].SecSize)-tracks[t].PregapFile));
    L.Add('    INDEX 01 '+ODMSFToStr(tracks[t].FileOfs div tracks[t].SecSize));
   end
   else
    L.Add('    INDEX 01 '+ODMSFToStr(tracks[t].FileOfs div tracks[t].SecSize));
   if tracks[t].Postgap>0 then L.Add('    POSTGAP '+ODMSFToStr(tracks[t].Postgap));
  end;
  try
   L.SaveToFile(cuefile);
   Result:=True;
  except
  end;
 finally
  L.Free;
 end;
end;

{-------------------------------------------------------------------------------
Map files, as ddrescue writes them (and ddrescueview reads them):
 # comment
 0x00000000  +  1           (current position, status, pass)
 0x00000000  0x00010000  +  (position, size, status)
Status: + finished, - bad, ? not tried, * not trimmed, / not scraped
-------------------------------------------------------------------------------}
function ODReadMap(mapfile: String;var pos,len: array of Int64;
                   var st: array of Char): Integer;
var
 L: TStringList;
 i,n: Integer;
 p: TStringArray;
 first: Boolean=True;
begin
 Result:=0;
 if not FileExists(mapfile) then exit;
 L:=TStringList.Create;
 try
  try L.LoadFromFile(mapfile); except exit; end;
  n:=0;
  for i:=0 to L.Count-1 do
  begin
   if(Trim(L[i])='')or(Trim(L[i])[1]='#')then continue;
   p:=Trim(StringReplace(L[i],#9,' ',[rfReplaceAll])).Split(' ',TStringSplitOptions.ExcludeEmpty);
   if first then begin first:=False; continue; end; //Current position line
   if(Length(p)>=3)and(n<=High(pos))then
   begin
    pos[n]:=StrToInt64Def(p[0],0);
    len[n]:=StrToInt64Def(p[1],0);
    st[n]:=p[2][1];
    inc(n);
   end;
  end;
  Result:=n;
 finally
  L.Free;
 end;
end;

{ TODImage }

constructor TODImage.Create;
begin
 inherited Create;
 FFiles:=TStringList.Create;
 Comments:=TStringList.Create;
 FCacheTrk:=-1;
 RepairECC:=True;
end;

destructor TODImage.Destroy;
begin
 Close;
 FFiles.Free;
 Comments.Free;
 inherited Destroy;
end;

procedure TODImage.Close;
var i: Integer;
begin
 for i:=0 to FFiles.Count-1 do FFiles.Objects[i].Free;
 FFiles.Clear;
 Comments.Clear;
 SetLength(Tracks,0);
 SetLength(FBadList,0);
 SetLength(FBadLen,0);
 FCacheTrk:=-1;
 CueName:=''; ImageName:=''; IsRaw:=False;
 Catalog:=''; DiscTitle:=''; DiscPerformer:=''; CDText:='';
 FCorrected:=0; FUncorrect:=0;
end;

function TODImage.OpenFile(name: String): TFileStream;
var i: Integer;
begin
 Result:=nil;
 i:=FFiles.IndexOf(name);
 if i>=0 then exit(TFileStream(FFiles.Objects[i]));
 try
  Result:=TFileStream.Create(name,fmOpenRead or fmShareDenyNone);
  FFiles.AddObject(name,Result);
 except
  Result:=nil;
 end;
end;

function TODImage.Open(filename: String): Boolean;
var ext: String;
begin
 Close;
 ext:=LowerCase(ExtractFileExt(filename));
 if ext='.cue' then Result:=OpenCue(filename)
 else
 begin
  //A .bin (or .img) of raw sectors: look for its CUE sheet
  if FileExists(ChangeFileExt(filename,'.cue'))and(ext<>'.iso')then
   Result:=OpenCue(ChangeFileExt(filename,'.cue'))
  else Result:=False;
  if not Result then
  begin
   Close;
   Result:=OpenBin(filename);
   if not Result then begin Close; Result:=OpenISO(filename); end;
  end;
 end;
 if Result then LoadMap(ImageName+'.map');
 if Result and(Length(FBadList)=0)then LoadMap(ChangeFileExt(ImageName,'.map'));
end;

function TODImage.OpenISO(AFile: String): Boolean;
var F: TFileStream;
begin
 Result:=False;
 F:=OpenFile(AFile);
 if F=nil then exit;
 SetLength(Tracks,1);
 with Tracks[0] do
 begin
  Number:=1; Session:=1; Mode:=1; SecSize:=2048; FileName:=AFile;
  FileOfs:=0; Start:=0; Length:=F.Size div 2048;
  PregapFile:=0; Pregap:=0; Postgap:=0;
  Title:=''; Performer:=''; Isrc:=''; Flags:='';
 end;
 ImageName:=AFile;
 IsRaw:=False;
 Result:=True;
end;

//A .bin with no CUE sheet: raw sectors, one data track
function TODImage.OpenBin(AFile: String): Boolean;
var
 F: TFileStream;
 s: array[0..2351] of Byte;
 m: Integer;
begin
 Result:=False;
 F:=OpenFile(AFile);
 if(F=nil)or(F.Size<2352*17)or(F.Size mod 2352<>0)then exit;
 F.Position:=2352*16;
 F.Read(s,2352);
 m:=ODSectorMode(s);
 if m<1 then exit;
 SetLength(Tracks,1);
 with Tracks[0] do
 begin
  Number:=1; Session:=1; if m=1 then Mode:=1 else Mode:=2;
  SecSize:=2352; FileName:=AFile;
  FileOfs:=0; Start:=0; Length:=F.Size div 2352;
  PregapFile:=0; Pregap:=0; Postgap:=0;
  Title:=''; Performer:=''; Isrc:=''; Flags:='';
 end;
 ImageName:=AFile;
 IsRaw:=True;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Read a CUE sheet
-------------------------------------------------------------------------------}
function TODImage.OpenCue(filename: String): Boolean;
var
 L: TStringList;
 i,t,n: Integer;
 line,cmd,rest,curfile,dir: String;
 sess: Integer=1;
 idx0,idx1: array of Int64;
 lba: Int64;
 F: TFileStream;
 fileof: array of String;
 function Unq(s: String): String;
 begin
  s:=Trim(s);
  if(Length(s)>=2)and(s[1]='"')then
  begin
   Delete(s,1,1);
   if Pos('"',s)>0 then s:=Copy(s,1,Pos('"',s)-1);
  end;
  Result:=s;
 end;
 function FileSectors(name: String;ss: Integer): Int64;
 var G: TFileStream;
 begin
  G:=OpenFile(name);
  if G=nil then Result:=0 else Result:=G.Size div ss;
 end;
begin
 Result:=False;
 L:=TStringList.Create;
 try
  try L.LoadFromFile(filename); except exit; end;
  dir:=ExtractFilePath(ExpandFileName(filename));
  curfile:='';
  t:=-1;
  idx0:=nil; idx1:=nil; fileof:=nil;
  for i:=0 to L.Count-1 do
  begin
   line:=Trim(L[i]);
   if line='' then continue;
   n:=Pos(' ',line+' ');
   cmd:=UpperCase(Copy(line,1,n-1));
   rest:=Trim(Copy(line,n+1,Length(line)));
   if cmd='FILE' then
   begin
    //The name may have spaces, and ends before the type
    if(rest<>'')and(rest[1]='"')then curfile:=Unq(rest)
    else curfile:=Copy(rest,1,LastDelimiter(' ',rest)-1);
    if curfile='' then curfile:=rest;
    if not FileExists(curfile) then curfile:=dir+ExtractFileName(curfile);
    if not FileExists(curfile) then curfile:=dir+ExtractFileName(StringReplace(curfile,'\','/',[rfReplaceAll]));
   end
   else if cmd='TRACK' then
   begin
    inc(t);
    SetLength(Tracks,t+1);
    SetLength(idx0,t+1); SetLength(idx1,t+1); SetLength(fileof,t+1);
    idx0[t]:=-1; idx1[t]:=-1; fileof[t]:=curfile;
    with Tracks[t] do
    begin
     Number:=StrToIntDef(Copy(rest,1,Pos(' ',rest+' ')-1),t+1);
     Session:=sess; FileName:=curfile;
     rest:=UpperCase(Trim(Copy(rest,Pos(' ',rest+' ')+1,99)));
     if rest='AUDIO' then begin Mode:=0; SecSize:=2352; end
     else if Copy(rest,1,5)='MODE1' then begin Mode:=1; SecSize:=StrToIntDef(Copy(rest,7,4),2352); end
     else if Copy(rest,1,5)='MODE2' then begin Mode:=2; SecSize:=StrToIntDef(Copy(rest,7,4),2352); end
     else if rest='CDG' then begin Mode:=0; SecSize:=2448; end
     else begin Mode:=1; SecSize:=2352; end;
     FileOfs:=0; Start:=0; Length:=0; PregapFile:=0; Pregap:=0; Postgap:=0;
     Title:=''; Performer:=''; Isrc:=''; Flags:='';
    end;
   end
   else if cmd='INDEX' then
   begin
    if t<0 then continue;
    n:=StrToIntDef(Copy(rest,1,Pos(' ',rest+' ')-1),1);
    lba:=ODStrToMSF(Copy(rest,Pos(' ',rest+' ')+1,99));
    if n=0 then idx0[t]:=lba else if n=1 then idx1[t]:=lba;
   end
   else if cmd='PREGAP' then begin if t>=0 then Tracks[t].Pregap:=ODStrToMSF(rest); end
   else if cmd='POSTGAP' then begin if t>=0 then Tracks[t].Postgap:=ODStrToMSF(rest); end
   else if cmd='TITLE' then begin if t>=0 then Tracks[t].Title:=Unq(rest) else DiscTitle:=Unq(rest); end
   else if cmd='PERFORMER' then begin if t>=0 then Tracks[t].Performer:=Unq(rest) else DiscPerformer:=Unq(rest); end
   else if cmd='ISRC' then begin if t>=0 then Tracks[t].Isrc:=rest; end
   else if cmd='FLAGS' then begin if t>=0 then Tracks[t].Flags:=rest; end
   else if cmd='CATALOG' then Catalog:=rest
   else if cmd='CDTEXTFILE' then CDText:=Unq(rest)
   else if cmd='REM' then
   begin
    if UpperCase(Copy(rest,1,8))='SESSION ' then sess:=StrToIntDef(Trim(Copy(rest,9,9)),sess)
    else Comments.Add(rest);
   end;
  end;
  if t<0 then exit;
  //Work out where each track is
  for i:=0 to t do
  begin
   if idx1[i]<0 then idx1[i]:=Max(idx0[i],0);
   Tracks[i].FileOfs:=idx1[i]*Tracks[i].SecSize;
   if idx0[i]>=0 then Tracks[i].PregapFile:=idx1[i]-idx0[i];
   //Length: to the next track in the same file, or to the end of the file
   if(i<t)and(fileof[i+1]=fileof[i])then
   begin
    if idx0[i+1]>=0 then Tracks[i].Length:=idx0[i+1]-idx1[i]
    else Tracks[i].Length:=idx1[i+1]-idx1[i];
   end
   else Tracks[i].Length:=FileSectors(fileof[i],Tracks[i].SecSize)-idx1[i];
   if Tracks[i].Length<0 then Tracks[i].Length:=0;
  end;
  //Absolute addresses
  lba:=0;
  for i:=0 to t do
  begin
   if(i>0)and(Tracks[i].Session<>Tracks[i-1].Session)then
   begin
    //Between sessions: lead-out and lead-in, then the pregap of the new one
    if Tracks[i-1].Session=1 then inc(lba,ODGapFirst) else inc(lba,ODGapNext);
    inc(lba,ODPregap);
   end
   else
   begin
    inc(lba,Tracks[i].Pregap+Tracks[i].PregapFile);
   end;
   Tracks[i].Start:=lba;
   inc(lba,Tracks[i].Length+Tracks[i].Postgap);
  end;
  //Every file has to be there
  for i:=0 to t do
  begin
   F:=OpenFile(Tracks[i].FileName);
   if F=nil then begin SetLength(Tracks,0); exit; end;
  end;
  CueName:=filename;
  ImageName:=Tracks[0].FileName;
  IsRaw:=Tracks[0].SecSize<>2048;
  for i:=0 to t do if Tracks[i].SecSize<>2048 then IsRaw:=True;
  Result:=True;
 finally
  L.Free;
 end;
end;

function TODImage.SectorCount: Int64;
var t: Integer;
begin
 Result:=0;
 t:=Length(Tracks)-1;
 if t>=0 then Result:=Tracks[t].Start+Tracks[t].Length;
end;

function TODImage.TrackOf(lba: Int64): Integer;
var t: Integer;
begin
 Result:=-1;
 for t:=0 to Length(Tracks)-1 do
  if(lba>=Tracks[t].Start-Tracks[t].PregapFile)and(lba<Tracks[t].Start+Tracks[t].Length)then
   exit(t);
end;

function TODImage.FirstDataTrack(session: Integer=0): Integer;
var t: Integer;
begin
 Result:=-1;
 for t:=0 to Length(Tracks)-1 do
  if(Tracks[t].Mode<>0)and((session=0)or(Tracks[t].Session=session))then exit(t);
end;

function TODImage.LastSession: Integer;
begin
 if Length(Tracks)=0 then Result:=0 else Result:=Tracks[Length(Tracks)-1].Session;
end;

function TODImage.SessionStart(session: Integer): Int64;
var t: Integer;
begin
 Result:=0;
 for t:=0 to Length(Tracks)-1 do
  if Tracks[t].Session=session then exit(Tracks[t].Start);
end;

//Read some sectors of a track into the cache
function TODImage.FillCache(t: Integer;lba: Int64): Boolean;
const CacheSecs=16;
var
 F: TFileStream;
 n: Integer;
 ofs: Int64;
begin
 Result:=False;
 F:=OpenFile(Tracks[t].FileName);
 if F=nil then exit;
 n:=CacheSecs;
 if lba+n>Tracks[t].Start+Tracks[t].Length then n:=Tracks[t].Start+Tracks[t].Length-lba;
 if n<=0 then exit;
 SetLength(FCache,CacheSecs*Tracks[t].SecSize);
 ofs:=Tracks[t].FileOfs+(lba-Tracks[t].Start)*Tracks[t].SecSize;
 if ofs<0 then exit;
 try
  F.Position:=ofs;
  n:=F.Read(FCache[0],n*Tracks[t].SecSize) div Tracks[t].SecSize;
 except
  n:=0;
 end;
 if n<=0 then exit;
 FCacheTrk:=t; FCacheLBA:=lba; FCacheCnt:=n;
 Result:=True;
end;

function TODImage.ReadRaw(lba: Int64;var buf): Boolean;
var t,ss: Integer;
begin
 Result:=False;
 t:=TrackOf(lba);
 if t<0 then exit;
 if lba<Tracks[t].Start then exit; //Pregap: not read here
 if(FCacheTrk<>t)or(lba<FCacheLBA)or(lba>=FCacheLBA+FCacheCnt)then
  if not FillCache(t,lba) then exit;
 ss:=Tracks[t].SecSize;
 Move(FCache[(lba-FCacheLBA)*ss],buf,ss);
 Result:=True;
end;

function TODImage.ReadData(lba: Int64;var buf;count: Integer=1): Boolean;
var
 i,t,ofs: Integer;
 s: array[0..2447] of Byte;
 p: PByte;
begin
 Result:=True;
 p:=@buf;
 for i:=0 to count-1 do
 begin
  t:=TrackOf(lba+i);
  if(t<0)or(Tracks[t].Mode=0)or IsBad(lba+i)or not ReadRaw(lba+i,s) then
  begin
   FillChar(p[i*2048],2048,0);
   Result:=False;
   continue;
  end;
  case Tracks[t].SecSize of
   2048: ofs:=0;
   2336: ofs:=8;   //Mode 2 without sync and header: subheader, then data
  else
   begin
    //Raw: check it, and correct it if it can be
    if ODCheckSector(s)=1 then
     if RepairECC and ODRepairSector(s) then inc(FCorrected)
     else begin inc(FUncorrect); Result:=False; end;
    if s[15]=2 then ofs:=24 else ofs:=16;
   end;
  end;
  Move(s[ofs],p[i*2048],2048);
 end;
end;

function TODImage.ReadAudio(t: Integer;first: Int64;count: Integer;var buf): Integer;
var
 F: TFileStream;
 n: Int64;
begin
 Result:=0;
 if(t<0)or(t>=Length(Tracks))then exit;
 n:=Min(Int64(count),Tracks[t].Length-first);
 if n<=0 then exit;
 F:=OpenFile(Tracks[t].FileName);
 if F=nil then exit;
 try
  F.Position:=Tracks[t].FileOfs+first*Tracks[t].SecSize;
  if Tracks[t].SecSize=2352 then
   Result:=F.Read(buf,n*2352) div 2352
  else Result:=0;
 except
  Result:=0;
 end;
end;

{-------------------------------------------------------------------------------
Bad sectors: a ddrescue map file beside the image. Positions are bytes of the
image file (of the .iso, or of the .bin of the first track).
-------------------------------------------------------------------------------}
procedure TODImage.LoadMap(mapfile: String);
var
 pos,len: array of Int64;
 st: array of Char;
 n,i,ss: Integer;
begin
 SetLength(FBadList,0); SetLength(FBadLen,0);
 if not FileExists(mapfile) then exit;
 pos:=nil; len:=nil; st:=nil;
 SetLength(pos,100000); SetLength(len,100000); SetLength(st,100000);
 n:=ODReadMap(mapfile,pos,len,st);
 if Length(Tracks)=0 then exit;
 ss:=Tracks[0].SecSize;
 for i:=0 to n-1 do
  if st[i]<>'+' then
  begin
   SetLength(FBadList,Length(FBadList)+1);
   SetLength(FBadLen,Length(FBadLen)+1);
   //Offset in the file -> sectors from the start of the file
   FBadList[High(FBadList)]:=pos[i] div ss;
   FBadLen[High(FBadLen)]:=(pos[i]+len[i]+ss-1) div ss-pos[i] div ss;
  end;
end;

function TODImage.IsBad(lba: Int64): Boolean;
var lo,hi,mid: Integer; fs: Int64;
begin
 Result:=False;
 if Length(FBadList)=0 then exit;
 //The map is of the first file: sector of that file
 fs:=lba-Tracks[0].Start+Tracks[0].FileOfs div Tracks[0].SecSize;
 lo:=0; hi:=High(FBadList);
 while lo<=hi do
 begin
  mid:=(lo+hi)div 2;
  if fs<FBadList[mid] then hi:=mid-1
  else if fs>=FBadList[mid]+FBadLen[mid] then lo:=mid+1
  else exit(True);
 end;
end;

function TODImage.BadCount: Int64;
var i: Integer;
begin
 Result:=0;
 for i:=0 to High(FBadLen) do inc(Result,FBadLen[i]);
end;

initialization
 InitTables;
end.
