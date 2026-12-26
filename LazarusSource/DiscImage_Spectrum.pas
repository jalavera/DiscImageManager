//++++++++++++++++++ Spectrum +3, Amstrad CPC and PCW (CP/M) discs +++++++++++++

{
DSK (CPCEMU) and Extended DSK containers, with a CP/M file system: AMSDOS on
the CPC (Data and System formats), +3DOS on the Spectrum +3, CP/M on the PCW.
The layout of the disc comes from its sector numbers and, on the +3 and PCW,
from the specification in the boot sector, so blocks of 1 KB and 2 KB, one or
two sides and 8 or 16 bit block numbers are all read and written.
Files keep their AMSDOS or PLUS3DOS header on the disc; it is taken off when a
file is extracted, and its details (type, load and start addresses) are shown.
}

const
 //New discs: CPC Data, CPC System, +3 (180K), PCW (720K), PCW (180K)
 //  first sector ID, cylinders, heads, reserved tracks, block size,
 //  directory blocks, sidedness (0 one side, 1 alternate)
 CPMNew: array[0..4,0..6] of Integer=(
  ($C1,40,1,0,1024,2,0),
  ($41,40,1,2,1024,2,0),
  ($01,40,1,1,1024,2,0),
  ($01,80,2,1,2048,4,1),
  ($01,40,1,1,1024,2,0));
 CPMNames: array[0..4] of String=('Amstrad CPC Data','Amstrad CPC System',
                                  'Spectrum +3','Amstrad PCW 720K','Amstrad PCW 180K');

{-------------------------------------------------------------------------------
Identify a DSK
-------------------------------------------------------------------------------}
function TDiscImage.ID_Sinclair: Boolean;
var
 IDStr: String='';
begin
 if FFormat=diInvalidImg then
 begin
  ResetVariables;
  if GetDataLength>=$100+$100 then
  begin
   IDStr:=ReadString(0,-$21);
   if LeftStr(IDStr,8)='MV - CPC'          then FFormat:=diSinclair<<4+0;
   if LeftStr(IDStr,16)='EXTENDED CPC DSK' then FFormat:=diSinclair<<4+1;
   if not(ReadByte($31)in[1,2])then FFormat:=diInvalidImg;
   if FFormat<>diInvalidImg then
   begin
    DSKParse;
    if not CPMGuess then FFormat:=diInvalidImg;
   end;
  end;
 end;
 Result:=FFormat<>diInvalidImg;
end;

{-------------------------------------------------------------------------------
The tracks and sectors of the DSK
-------------------------------------------------------------------------------}
procedure TDiscImage.DSKParse;
var
 t,s,n   : Integer;
 ptr     : Cardinal;
 tsize   : Cardinal;
 sz      : Cardinal;
 sofs    : Cardinal;
 ext     : Boolean;
 id      : String;
 x       : Integer;
begin
 ext:=(FFormat AND $F)=1;
 FDSKImage.NumTracks:=ReadByte($30);
 FDSKImage.Sides    :=ReadByte($31);
 FCreator:=ReadString($22,-14);
 SetLength(FDSKImage.Tracks,FDSKImage.NumTracks*FDSKImage.Sides);
 ptr:=$100;
 for t:=0 to Length(FDSKImage.Tracks)-1 do
 begin
  FDSKImage.Tracks[t].Valid:=False;
  SetLength(FDSKImage.Tracks[t].Sectors,0);
  if ext then tsize:=ReadByte($34+t)<<8 else tsize:=Read16b($32);
  FDSKImage.Tracks[t].Offset:=ptr;
  FDSKImage.Tracks[t].Size  :=tsize;
  if(tsize>0)and(ptr+$100<=GetDataLength)then
  begin
   id:='';
   for x:=0 to 9 do id:=id+Chr(ReadByte(ptr+x));
   if id='Track-Info' then
   begin
    FDSKImage.Tracks[t].Valid :=True;
    FDSKImage.Tracks[t].Number:=ReadByte(ptr+$10);
    FDSKImage.Tracks[t].Side  :=ReadByte(ptr+$11);
    FDSKImage.Tracks[t].Sector:=128 shl(ReadByte(ptr+$14)AND 7);
    FDSKImage.Tracks[t].Filler:=ReadByte(ptr+$17);
    n:=ReadByte(ptr+$15);
    if n>29 then n:=29;
    SetLength(FDSKImage.Tracks[t].Sectors,n);
    sofs:=ptr+$100;
    for s:=0 to n-1 do
    begin
     FDSKImage.Tracks[t].Sectors[s].ID:=ReadByte(ptr+$18+s*8+2);
     //Extended DSK: each sector says how much data it has
     if ext then sz:=Read16b(ptr+$18+s*8+6)
            else sz:=FDSKImage.Tracks[t].Sector;
     if(not ext)and(sz=0)then sz:=128 shl(ReadByte(ptr+$18+s*8+3)AND 7);
     FDSKImage.Tracks[t].Sectors[s].Size  :=sz;
     FDSKImage.Tracks[t].Sectors[s].Offset:=sofs;
     inc(sofs,sz);
    end;
   end;
  end;
  inc(ptr,tsize);
 end;
end;

{-------------------------------------------------------------------------------
Where a sector is in the image (-1 if it is not there)
-------------------------------------------------------------------------------}
function TDiscImage.DSKSector(cyl,head,id: Integer): Int64;
var
 t,s: Integer;
begin
 Result:=-1;
 t:=cyl*FDSKImage.Sides+head;
 if(t<0)or(t>=Length(FDSKImage.Tracks))then exit;
 if not FDSKImage.Tracks[t].Valid then exit;
 for s:=0 to Length(FDSKImage.Tracks[t].Sectors)-1 do
  if FDSKImage.Tracks[t].Sectors[s].ID=id then
  begin
   Result:=FDSKImage.Tracks[t].Sectors[s].Offset;
   exit;
  end;
end;

{-------------------------------------------------------------------------------
The n-th sector of the disc, as CP/M counts them (from track 0)
-------------------------------------------------------------------------------}
function TDiscImage.CPMSec(n: Integer): Int64;
var
 lt,ls,cyl,head: Integer;
begin
 lt:=n div FCPM.spt;
 ls:=n mod FCPM.spt;
 case FCPM.sided of
  1: begin cyl:=lt div FCPM.heads; head:=lt mod FCPM.heads; end; //Alternate
  2: if lt<FCPM.cyls then begin cyl:=lt; head:=0; end            //Successive
     else begin cyl:=lt-FCPM.cyls; head:=1; end;
 else begin cyl:=lt; head:=0; end;
 end;
 Result:=DSKSector(cyl,head,FCPM.firstid+ls);
end;

//Where byte b of block blk is
function TDiscImage.CPMBlockByte(blk,b: Integer): Int64;
var
 n: Integer;
begin
 n:=FCPM.restrk*FCPM.spt+(blk*FCPM.bls+b)div FCPM.secsize;
 Result:=CPMSec(n);
 if Result>=0 then inc(Result,(blk*FCPM.bls+b)mod FCPM.secsize);
end;

{-------------------------------------------------------------------------------
Work out the layout of the disc
-------------------------------------------------------------------------------}
function TDiscImage.CPMGuess: Boolean;
var
 minid,s,t: Integer;
 boot     : Int64;
 spec     : array[0..15] of Byte;
 x        : Integer;
 good     : Boolean;
begin
 Result:=False;
 //The first track there is
 t:=0;
 while(t<Length(FDSKImage.Tracks))and(not FDSKImage.Tracks[t].Valid)do inc(t);
 if(t>=Length(FDSKImage.Tracks))or(Length(FDSKImage.Tracks[t].Sectors)=0)then exit;
 minid:=255;
 for s:=0 to Length(FDSKImage.Tracks[t].Sectors)-1 do
  if FDSKImage.Tracks[t].Sectors[s].ID<minid then minid:=FDSKImage.Tracks[t].Sectors[s].ID;
 FCPM.cyls   :=FDSKImage.NumTracks;
 FCPM.heads  :=FDSKImage.Sides;
 FCPM.spt    :=Length(FDSKImage.Tracks[t].Sectors);
 FCPM.secsize:=FDSKImage.Tracks[t].Sector;
 FCPM.firstid:=minid;
 FCPM.sided  :=0;
 if FCPM.heads=2 then FCPM.sided:=1;
 FCPM.bls    :=1024;
 FCPM.dirblk :=2;
 case minid of
  $C1: begin FCPM.kind:=0; FCPM.restrk:=0; end; //CPC Data
  $41: begin FCPM.kind:=1; FCPM.restrk:=2; end; //CPC System
 else
  begin
   //+3 / PCW: the boot sector says, if it is there
   FCPM.kind:=2;
   FCPM.restrk:=1;
   FCPM.spt:=9;
   FCPM.secsize:=512;
   boot:=DSKSector(0,0,minid);
   good:=False;
   if boot>=0 then
   begin
    for x:=0 to 15 do spec[x]:=ReadByte(boot+x);
    good:=(spec[0]in[0,1,2,3])and(spec[2]in[35..85])and(spec[3]in[8..18])
       and(spec[4]in[1,2])and(spec[6]in[3..5])and(spec[7]in[1..16]);
   end;
   if good then
   begin
    if spec[0]=3 then FCPM.kind:=3 else FCPM.kind:=2;
    FCPM.sided  :=spec[1]AND 3;
    FCPM.cyls   :=spec[2];
    FCPM.spt    :=spec[3];
    FCPM.secsize:=128 shl spec[4];
    FCPM.restrk :=spec[5];
    FCPM.bls    :=128 shl spec[6];
    FCPM.dirblk :=spec[7];
    if FCPM.sided=0 then FCPM.heads:=1 else FCPM.heads:=2;
    if FCPM.heads>FDSKImage.Sides then begin FCPM.heads:=FDSKImage.Sides; FCPM.sided:=0; end;
    if FCPM.cyls>FDSKImage.NumTracks then FCPM.cyls:=FDSKImage.NumTracks;
   end
   else
    //No specification: a 720K disc is a PCW's, otherwise a +3's (or 180K PCW)
    if(FDSKImage.Sides=2)and(FDSKImage.NumTracks>=80)then
    begin
     FCPM.kind:=3;
     FCPM.bls:=2048;
     FCPM.dirblk:=4;
     FCPM.sided:=1;
    end
    else
    begin
     FCPM.heads:=1;
     FCPM.sided:=0;
    end;
  end;
 end;
 if FCPM.secsize=0 then exit;
 FCPM.dirents:=FCPM.dirblk*FCPM.bls div 32;
 FCPM.dsm:=((FCPM.cyls*FCPM.heads-FCPM.restrk)*FCPM.spt*FCPM.secsize)div FCPM.bls-1;
 if FCPM.dsm<FCPM.dirblk then exit;
 FCPM.wide:=FCPM.dsm>255;
 if FCPM.wide then x:=8 else x:=16;
 FCPM.exm:=(x*FCPM.bls)div 16384-1;
 if FCPM.exm<0 then FCPM.exm:=0;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Directory entry e (32 bytes)
-------------------------------------------------------------------------------}
function TDiscImage.CPMEntryOfs(e: Integer): Int64;
begin
 Result:=CPMBlockByte((e*32)div FCPM.bls,(e*32)mod FCPM.bls);
end;

{-------------------------------------------------------------------------------
Read the disc
-------------------------------------------------------------------------------}
function TDiscImage.ReadSinclairDisc: Boolean;
type
 TEnt = record user: Byte; name: String; ext: Integer; first: Integer; end;
var
 e,x,f,k     : Integer;
 ofs         : Int64;
 u           : Byte;
 nm,ex       : String;
 lext        : Integer;
 E2          : TDirEntry;
 files       : array of record
                key   : String;
                user  : Byte;
                name  : String;
                ro,sys,arc: Boolean;
                exts  : array of Integer;  //Logical extent of each entry
                ents  : array of Integer;  //Directory entry numbers
               end;
 used        : array of Boolean;
 blk,n,last  : Integer;
 recs        : Integer;
 buf         : TDIByteArray;
 h           : TDSKHeaderType;
 hlen        : Cardinal;
 cyl,head,ls,lt: Integer;
 function Bnum(o: Int64;i: Integer): Integer;
 begin
  if FCPM.wide then Result:=ReadByte(o+16+i*2)+ReadByte(o+17+i*2)*256
               else Result:=ReadByte(o+16+i);
 end;
begin
 Result:=False;
 if GetMajorFormatNumber<>diSinclair then exit;
 if GetMinorFormatNumber>1 then begin Result:=ZXReadTape; exit; end;
 DSKParse;
 if not CPMGuess then exit;
 files:=nil;
 SetLength(used,FCPM.dsm+1);
 for x:=0 to FCPM.dsm do used[x]:=x<FCPM.dirblk;
 //Every entry in the directory
 for e:=0 to FCPM.dirents-1 do
 begin
  ofs:=CPMEntryOfs(e);
  if ofs<0 then continue;
  u:=ReadByte(ofs);
  if u>15 then continue; //Free ($E5), labels, time stamps
  nm:='';
  for x:=1 to 8 do nm:=nm+Chr(ReadByte(ofs+x)AND $7F);
  ex:='';
  for x:=9 to 11 do ex:=ex+Chr(ReadByte(ofs+x)AND $7F);
  nm:=TrimRight(nm);
  ex:=TrimRight(ex);
  if ex<>'' then nm:=nm+'.'+ex;
  if u>0 then nm:=nm+'['+IntToStr(u)+']';
  lext:=ReadByte(ofs+12)+ReadByte(ofs+14)*32;
  f:=0;
  while(f<Length(files))and(files[f].key<>nm)do inc(f);
  if f=Length(files) then
  begin
   SetLength(files,f+1);
   files[f].key :=nm;
   files[f].user:=u;
   files[f].exts:=nil;
   files[f].ents:=nil;
   files[f].ro  :=(ReadByte(ofs+9)AND $80)<>0;
   files[f].sys :=(ReadByte(ofs+10)AND $80)<>0;
   files[f].arc :=(ReadByte(ofs+11)AND $80)<>0;
  end;
  k:=Length(files[f].exts);
  SetLength(files[f].exts,k+1);
  SetLength(files[f].ents,k+1);
  files[f].exts[k]:=lext;
  files[f].ents[k]:=e;
 end;
 //The directory
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 SetLength(FPartitions,1);
 FPartitions[0].RootName :='A';
 FPartitions[0].DirSep   :=':';
 FPartitions[0].Format   :=FFormat;
 FPartitions[0].TotalSize:=(FCPM.dsm+1-FCPM.dirblk)*FCPM.bls;
 FDisc[0].Directory:='A';
 FDisc[0].Title    :=CPMNames[FCPM.kind];
 FDisc[0].Parent   :=-1;
 FDisc[0].BeenRead :=True;
 FDisc[0].Partition:=0;
 FHasDirs:=False;
 for f:=0 to Length(files)-1 do
 begin
  //Entries in the order of their extents
  for x:=0 to Length(files[f].exts)-2 do
   for k:=x+1 to Length(files[f].exts)-1 do
    if files[f].exts[k]<files[f].exts[x] then
    begin
     n:=files[f].exts[k]; files[f].exts[k]:=files[f].exts[x]; files[f].exts[x]:=n;
     n:=files[f].ents[k]; files[f].ents[k]:=files[f].ents[x]; files[f].ents[x]:=n;
    end;
  ResetDirEntry(E2);
  E2.Filename:=files[f].key;
  E2.Parent  :='A';
  E2.UserNumber:=files[f].user;
  E2.DirRef  :=-1;
  E2.Attributes:=ConvertDSKAttributes(files[f].ro,files[f].sys,files[f].arc,False);
  E2.Clusters:=nil;
  for x:=0 to Length(files[f].ents)-1 do
  begin
   ofs:=CPMEntryOfs(files[f].ents[x]);
   if FCPM.wide then n:=8 else n:=16;
   for k:=0 to n-1 do
   begin
    blk:=Bnum(ofs,k);
    if(blk>0)and(blk<=FCPM.dsm)then
    begin
     SetLength(E2.Clusters,Length(E2.Clusters)+1);
     E2.Clusters[Length(E2.Clusters)-1]:=blk;
     used[blk]:=True;
    end;
   end;
  end;
  //The size: from the last entry's extent and record count
  last:=Length(files[f].ents)-1;
  ofs:=CPMEntryOfs(files[f].ents[last]);
  recs:=files[f].exts[last]*128+ReadByte(ofs+15);
  E2.Length:=recs*128;
  if E2.Length>Length(E2.Clusters)*FCPM.bls then E2.Length:=Length(E2.Clusters)*FCPM.bls;
  //A header?
  E2.HeaderType:=diNone;
  E2.Filetype:='';
  if Length(E2.Clusters)>0 then
  begin
   buf:=nil;
   SetLength(buf,128);
   for x:=0 to 127 do
   begin
    ofs:=CPMBlockByte(E2.Clusters[0],x);
    if ofs>=0 then buf[x]:=ReadByte(ofs) else buf[x]:=0;
   end;
   h:=CPMHeader(buf,hlen);
   E2.HeaderType:=h;
   if h=diPLUS3DOS then
   begin
    case buf[15] of
     0: E2.Filetype:='Program';
     1: E2.Filetype:='Number array';
     2: E2.Filetype:='Character array';
     3: E2.Filetype:='Bytes';
    end;
    E2.LoadAddr:=buf[18]+buf[19]*256;
    E2.ExecAddr:=buf[20]+buf[21]*256;
    E2.Length  :=hlen;
   end;
   if h=diSOFT968 then
   begin
    case buf[18]AND $0E of
     0: E2.Filetype:='BASIC';
     2: E2.Filetype:='Binary';
    else E2.Filetype:='AMSDOS';
    end;
    if(buf[18]AND 1)<>0 then E2.Filetype:=E2.Filetype+' (protected)';
    E2.LoadAddr:=buf[21]+buf[22]*256;
    E2.ExecAddr:=buf[26]+buf[27]*256;
    E2.Length  :=hlen;
   end;
  end;
  E2.TimeStamp:=0;
  SetLength(FDisc[0].Entries,Length(FDisc[0].Entries)+1);
  FDisc[0].Entries[Length(FDisc[0].Entries)-1]:=E2;
 end;
 //Free space and its map
 n:=0;
 for x:=FCPM.dirblk to FCPM.dsm do if not used[x] then inc(n);
 FPartitions[0].FreeSpace:=n*FCPM.bls;
 SetLength(free_space_map,FCPM.heads);
 for head:=0 to FCPM.heads-1 do
 begin
  SetLength(free_space_map[head],FCPM.cyls);
  for cyl:=0 to FCPM.cyls-1 do
  begin
   SetLength(free_space_map[head,cyl],FCPM.spt);
   for ls:=0 to FCPM.spt-1 do free_space_map[head,cyl,ls]:=diFSMBlank;
  end;
 end;
 for n:=0 to FCPM.cyls*FCPM.heads*FCPM.spt-1 do
 begin
  lt:=n div FCPM.spt;
  ls:=n mod FCPM.spt;
  case FCPM.sided of
   1: begin cyl:=lt div FCPM.heads; head:=lt mod FCPM.heads; end;
   2: if lt<FCPM.cyls then begin cyl:=lt; head:=0; end
      else begin cyl:=lt-FCPM.cyls; head:=1; end;
  else begin cyl:=lt; head:=0; end;
  end;
  if(cyl>=FCPM.cyls)or(head>=FCPM.heads)then continue;
  if lt<FCPM.restrk then free_space_map[head,cyl,ls]:=diFSMSystem
  else
  begin
   blk:=((n-FCPM.restrk*FCPM.spt)*FCPM.secsize)div FCPM.bls;
   if blk<FCPM.dirblk then free_space_map[head,cyl,ls]:=diFSMSystem
   else if(blk<=FCPM.dsm)and used[blk] then free_space_map[head,cyl,ls]:=diFSMUsed;
  end;
 end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
A file header: AMSDOS (with its checksum) or PLUS3DOS. len: the data's length
-------------------------------------------------------------------------------}
function TDiscImage.CPMHeader(const b: TDIByteArray;out len: Cardinal): TDSKHeaderType;
var
 x  : Integer;
 sum: Cardinal;
begin
 Result:=diNone;
 len:=0;
 if Length(b)<128 then exit;
 if(Chr(b[0])+Chr(b[1])+Chr(b[2])+Chr(b[3])+Chr(b[4])+Chr(b[5])+Chr(b[6])+Chr(b[7])='PLUS3DOS')
 and(b[8]=$1A)then
 begin
  sum:=0;
  for x:=0 to 126 do inc(sum,b[x]);
  if(sum AND $FF)=b[127] then
  begin
   Result:=diPLUS3DOS;
   len:=b[11]+b[12]shl 8+b[13]shl 16+b[14]shl 24;
   if len>=128 then dec(len,128) else len:=0;
   exit;
  end;
 end;
 sum:=0;
 for x:=0 to 66 do inc(sum,b[x]);
 if((sum AND $FFFF)=b[67]+b[68]*256)and(sum<>0)then
 begin
  Result:=diSOFT968;
  len:=b[64]+b[65]shl 8+b[66]shl 16;
  if len=0 then len:=b[24]+b[25]shl 8;
 end;
end;

{-------------------------------------------------------------------------------
A PLUS3DOS header (type, length, the two parameters)
-------------------------------------------------------------------------------}
function TDiscImage.MakePlus3Header(typ: Byte;len,p1,p2: Cardinal): TDIByteArray;
var
 x  : Integer;
 sum: Cardinal;
const
 sig = 'PLUS3DOS';
begin
 Result:=nil;
 SetLength(Result,128);
 FillChar(Result[0],128,0);
 for x:=1 to 8 do Result[x-1]:=Ord(sig[x]);
 Result[8]:=$1A;
 Result[9]:=1;
 Result[10]:=0;
 len:=len+128;
 Result[11]:=len AND $FF; Result[12]:=(len shr 8)AND $FF;
 Result[13]:=(len shr 16)AND $FF; Result[14]:=(len shr 24)AND $FF;
 len:=len-128;
 Result[15]:=typ;
 Result[16]:=len AND $FF; Result[17]:=(len shr 8)AND $FF;
 Result[18]:=p1 AND $FF;  Result[19]:=(p1 shr 8)AND $FF;
 Result[20]:=p2 AND $FF;  Result[21]:=(p2 shr 8)AND $FF;
 sum:=0;
 for x:=0 to 126 do inc(sum,Result[x]);
 Result[127]:=sum AND $FF;
end;

{-------------------------------------------------------------------------------
An AMSDOS header (name 8.3, type, load, start, length)
-------------------------------------------------------------------------------}
function TDiscImage.MakeAmsdosHeader(const name: String;typ: Byte;load,exec,len: Cardinal): TDIByteArray;
var
 x  : Integer;
 sum: Cardinal;
 n,e: String;
begin
 Result:=nil;
 SetLength(Result,128);
 FillChar(Result[0],128,0);
 n:=UpperCase(name);
 e:='';
 if Pos('.',n)>0 then
 begin
  e:=Copy(n,Pos('.',n)+1,3);
  n:=Copy(n,1,Pos('.',n)-1);
 end;
 n:=Copy(n+'        ',1,8);
 e:=Copy(e+'   ',1,3);
 for x:=1 to 8 do Result[x]:=Ord(n[x]);
 for x:=1 to 3 do Result[8+x]:=Ord(e[x]);
 Result[18]:=typ;
 Result[19]:=len AND $FF;  Result[20]:=(len shr 8)AND $FF;
 Result[21]:=load AND $FF; Result[22]:=(load shr 8)AND $FF;
 Result[23]:=$FF;
 Result[24]:=len AND $FF;  Result[25]:=(len shr 8)AND $FF;
 Result[26]:=exec AND $FF; Result[27]:=(exec shr 8)AND $FF;
 Result[64]:=len AND $FF;  Result[65]:=(len shr 8)AND $FF; Result[66]:=(len shr 16)AND $FF;
 sum:=0;
 for x:=0 to 66 do inc(sum,Result[x]);
 Result[67]:=sum AND $FF;
 Result[68]:=(sum shr 8)AND $FF;
end;

function TDiscImage.ConvertDSKAttributes(ReadOnly,Hidden,Archive,
                                                      Deleted: Boolean): String;
begin
 Result:='';
 if ReadOnly then Result:=Result+'R';
 if Hidden   then Result:=Result+'H';
 if Archive  then Result:=Result+'A';
 if Deleted  then Result:=Result+'D';
end;

{-------------------------------------------------------------------------------
A name for CP/M: user number (from a [n] at the end), name, extension
-------------------------------------------------------------------------------}
function TDiscImage.CPMSplitName(fn: String;var user: Byte;var nm,ex: String): Boolean;
var
 p,x: Integer;
 c  : Char;
begin
 Result:=False;
 user:=0;
 if Pos(':',fn)>0 then fn:=Copy(fn,LastDelimiter(':',fn)+1,Length(fn));
 p:=Pos('[',fn);
 if(p>0)and(fn.EndsWith(']'))then
 begin
  user:=StrToIntDef(Copy(fn,p+1,Length(fn)-p-1),0);
  if user>15 then user:=0;
  fn:=Copy(fn,1,p-1);
 end;
 fn:=UpperCase(fn);
 ex:='';
 p:=LastDelimiter('.',fn);
 if p>0 then
 begin
  ex:=Copy(fn,p+1,Length(fn));
  fn:=Copy(fn,1,p-1);
 end;
 nm:='';
 for x:=1 to Length(fn) do
 begin
  c:=fn[x];
  if(c<=' ')or(c>#126)or(c in['.',',',';',':','=','?','*','[',']','<','>','|','/','\','"'])then c:='_';
  nm:=nm+c;
 end;
 nm:=Copy(nm,1,8);
 x:=1;
 while x<=Length(ex) do
 begin
  if(ex[x]<=' ')or(ex[x]>#126)or(ex[x]in['.',',',';',':','=','?','*','[',']'])then ex[x]:='_';
  inc(x);
 end;
 ex:=Copy(ex,1,3);
 Result:=nm<>'';
end;

{-------------------------------------------------------------------------------
Write a file (replacing one of the same name)
-------------------------------------------------------------------------------}
function TDiscImage.WriteSpectrumFile(file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
var
 user        : Byte;
 nm,ex,full  : String;
 data        : TDIByteArray;
 used        : array of Boolean;
 freeents    : array of Integer;
 blocks      : array of Integer;
 e,x,k,nb,ne : Integer;
 per,cap     : Integer;
 ofs,o2      : Int64;
 lext,n16,rec: Integer;
 left        : Integer;
 hdr         : TDIByteArray;
 hl          : Cardinal;
 attrs       : String;
 typ         : Byte;
begin
 Result:=-1;
 if GetMinorFormatNumber>1 then begin Result:=ZXWriteFile(file_details,buffer); exit; end;
 if not CPMSplitName(file_details.Filename,user,nm,ex) then exit;
 full:=nm;
 if ex<>'' then full:=full+'.'+ex;
 //The same name already there: it goes
 if FileExists('A:'+file_details.Filename,e,x) then DeleteSinclairFile('A:'+file_details.Filename)
 else if(user=0)and FileExists('A:'+full,e,x) then DeleteSinclairFile('A:'+full);
 //The data, with a header if the file came with its details and has none
 data:=Copy(buffer);
 if CPMHeader(data,hl)=diNone then
 begin
  if(file_details.HeaderType=diPLUS3DOS)then
  begin
   typ:=3;
   if file_details.Filetype='Program'         then typ:=0;
   if file_details.Filetype='Number array'    then typ:=1;
   if file_details.Filetype='Character array' then typ:=2;
   hdr:=MakePlus3Header(typ,Length(data),file_details.LoadAddr,file_details.ExecAddr);
   data:=Concat(hdr,data);
  end;
  if(file_details.HeaderType=diSOFT968)then
  begin
   if file_details.Filetype='BASIC' then typ:=0 else typ:=2;
   hdr:=MakeAmsdosHeader(full,typ,file_details.LoadAddr,file_details.ExecAddr,Length(data));
   data:=Concat(hdr,data);
  end;
 end;
 //Free blocks and directory entries
 SetLength(used,FCPM.dsm+1);
 for x:=0 to FCPM.dsm do used[x]:=x<FCPM.dirblk;
 for e:=0 to Length(FDisc[0].Entries)-1 do
  for x:=0 to Length(FDisc[0].Entries[e].Clusters)-1 do
   if FDisc[0].Entries[e].Clusters[x]<=FCPM.dsm then used[FDisc[0].Entries[e].Clusters[x]]:=True;
 freeents:=nil;
 for e:=0 to FCPM.dirents-1 do
 begin
  ofs:=CPMEntryOfs(e);
  if(ofs>=0)and(ReadByte(ofs)>15)and(ReadByte(ofs)<>$20)and(ReadByte(ofs)<>$21)then
  begin
   SetLength(freeents,Length(freeents)+1);
   freeents[Length(freeents)-1]:=e;
  end;
 end;
 nb:=(Length(data)+FCPM.bls-1)div FCPM.bls;
 if FCPM.wide then per:=8 else per:=16;
 ne:=(nb+per-1)div per;
 if ne=0 then ne:=1;
 if ne>Length(freeents) then exit; //Directory full
 blocks:=nil;
 for x:=FCPM.dirblk to FCPM.dsm do
  if(not used[x])and(Length(blocks)<nb)then
  begin
   SetLength(blocks,Length(blocks)+1);
   blocks[Length(blocks)-1]:=x;
  end;
 if Length(blocks)<nb then exit; //Disc full
 //The data (the last record filled with $1A)
 for k:=0 to nb-1 do
  for x:=0 to FCPM.bls-1 do
  begin
   ofs:=CPMBlockByte(blocks[k],x);
   if ofs<0 then exit;
   if k*FCPM.bls+x<Length(data) then WriteByte(data[k*FCPM.bls+x],ofs)
   else WriteByte($1A,ofs);
  end;
 //The directory entries
 cap :=per*FCPM.bls;  //Bytes in an entry
 attrs:=file_details.Attributes;
 nm:=Copy(nm+'        ',1,8);
 ex:=Copy(ex+'   ',1,3);
 for k:=0 to ne-1 do
 begin
  ofs:=CPMEntryOfs(freeents[k]);
  left:=Length(data)-k*cap;
  if left>cap then left:=cap;
  if left<0 then left:=0;
  rec:=(left+127)div 128;
  n16:=(rec+127)div 128;
  if n16=0 then n16:=1;
  lext:=k*(FCPM.exm+1)+n16-1;
  WriteByte(user,ofs);
  for x:=1 to 8 do WriteByte(Ord(nm[x]),ofs+x);
  for x:=1 to 3 do WriteByte(Ord(ex[x]),ofs+8+x);
  if Pos('R',attrs)>0 then WriteByte(ReadByte(ofs+9)OR $80,ofs+9);
  if Pos('H',attrs)>0 then WriteByte(ReadByte(ofs+10)OR $80,ofs+10);
  if Pos('A',attrs)>0 then WriteByte(ReadByte(ofs+11)OR $80,ofs+11);
  WriteByte(lext AND $1F,ofs+12);
  WriteByte(0,ofs+13);
  WriteByte(lext shr 5,ofs+14);
  WriteByte(rec-(n16-1)*128,ofs+15);
  for x:=16 to 31 do WriteByte(0,ofs+x);
  for x:=0 to per-1 do
   if k*per+x<nb then
    if FCPM.wide then
    begin
     o2:=ofs+16+x*2;
     WriteByte(blocks[k*per+x]AND $FF,o2);
     WriteByte(blocks[k*per+x]shr 8,o2+1);
    end
    else WriteByte(blocks[k*per+x],ofs+16+x);
 end;
 ReadSinclairDisc;
 //Where it is now
 full:=Trim(nm);
 if Trim(ex)<>'' then full:=full+'.'+Trim(ex);
 if user>0 then full:=full+'['+IntToStr(user)+']';
 for e:=0 to Length(FDisc[0].Entries)-1 do
  if FDisc[0].Entries[e].Filename=full then Result:=e;
end;

{-------------------------------------------------------------------------------
Create a new disc: 0 CPC Data, 1 CPC System, 2 +3, 3 PCW 720K, 4 PCW 180K
(tapes: $10 Spectrum TAP, $11 TZX, $12 CPC CDT)
-------------------------------------------------------------------------------}
function TDiscImage.FormatSpectrum(minor: Byte): Boolean;
var
 k,cyl,head,s,t: Integer;
 tsize        : Cardinal;
 ptr          : Cardinal;
 sig          : String;
 boot         : Int64;
const
 spec3  : array[0..9] of Byte=($00,$00,$28,$09,$02,$01,$03,$02,$2A,$52);
 specpcw: array[0..9] of Byte=($03,$81,$50,$09,$02,$01,$04,$04,$2A,$52);
begin
 Result:=False;
 if minor in[5..7] then begin Result:=ZXNewTape(minor-5); exit; end;
 if minor>4 then exit;
 k:=minor;
 FFormat:=diSinclair<<4+0;
 tsize:=$100+9*512;
 SetDataLength($100+tsize*CPMNew[k,1]*CPMNew[k,2]);
 for ptr:=0 to GetDataLength-1 do WriteByte(0,ptr);
 sig:='MV - CPCEMU Disk-File'#13#10'Disk-Info'#13#10;
 for t:=1 to Length(sig) do WriteByte(Ord(sig[t]),t-1);
 sig:='Disc Image Mgr';
 for t:=1 to Length(sig) do WriteByte(Ord(sig[t]),$21+t);
 WriteByte(CPMNew[k,1],$30);
 WriteByte(CPMNew[k,2],$31);
 Write16b(tsize,$32);
 ptr:=$100;
 for cyl:=0 to CPMNew[k,1]-1 do
  for head:=0 to CPMNew[k,2]-1 do
  begin
   sig:='Track-Info'#13#10;
   for t:=1 to Length(sig) do WriteByte(Ord(sig[t]),ptr+t-1);
   WriteByte(cyl,ptr+$10);
   WriteByte(head,ptr+$11);
   WriteByte(2,ptr+$14);   //512 bytes
   WriteByte(9,ptr+$15);
   WriteByte($4E,ptr+$16);
   WriteByte($E5,ptr+$17);
   for s:=0 to 8 do
   begin
    WriteByte(cyl,ptr+$18+s*8);
    WriteByte(head,ptr+$19+s*8);
    WriteByte(CPMNew[k,0]+s,ptr+$1A+s*8);
    WriteByte(2,ptr+$1B+s*8);
   end;
   for t:=0 to 9*512-1 do WriteByte($E5,ptr+$100+t);
   inc(ptr,tsize);
  end;
 DSKParse;
 //The +3 and PCW 720K boot sector says what the disc is
 if k in[2,3] then
 begin
  boot:=DSKSector(0,0,1);
  for t:=0 to 511 do WriteByte(0,boot+t);
  for t:=0 to 9 do
   if k=2 then WriteByte(spec3[t],boot+t) else WriteByte(specpcw[t],boot+t);
 end;
 Result:=ReadSinclairDisc;
end;

{-------------------------------------------------------------------------------
Rename a file
-------------------------------------------------------------------------------}
function TDiscImage.RenameSpectrumFile(oldfilename: String;var newfilename: String):Integer;
var
 dir,entry: Cardinal;
 user     : Byte;
 nm,ex    : String;
 e,x,f    : Integer;
 ofs      : Int64;
 E1       : TDirEntry;
begin
 Result:=-1;
 if GetMinorFormatNumber>1 then begin Result:=ZXRenameFile(oldfilename,newfilename); exit; end;
 if not FileExists(oldfilename,dir,entry) then exit;
 E1:=FDisc[dir].Entries[entry];
 if not CPMSplitName(newfilename,user,nm,ex) then begin Result:=-3; exit; end;
 newfilename:=nm;
 if ex<>'' then newfilename:=newfilename+'.'+ex;
 if E1.UserNumber>0 then newfilename:=newfilename+'['+IntToStr(E1.UserNumber)+']';
 for f:=0 to Length(FDisc[0].Entries)-1 do
  if(f<>Integer(entry))and(FDisc[0].Entries[f].Filename=newfilename)then begin Result:=-3; exit; end;
 nm:=Copy(nm+'        ',1,8);
 ex:=Copy(ex+'   ',1,3);
 for e:=0 to FCPM.dirents-1 do
 begin
  ofs:=CPMEntryOfs(e);
  if(ofs<0)or not CPMEntryIs(ofs,E1) then continue;
  for x:=1 to 8 do WriteByte(Ord(nm[x])OR(ReadByte(ofs+x)AND $80),ofs+x);
  for x:=1 to 3 do WriteByte(Ord(ex[x])OR(ReadByte(ofs+8+x)AND $80),ofs+8+x);
 end;
 ReadSinclairDisc;
 for f:=0 to Length(FDisc[0].Entries)-1 do
  if FDisc[0].Entries[f].Filename=newfilename then Result:=f;
end;

//Is this directory entry one of this file's?
function TDiscImage.CPMEntryIs(ofs: Int64;const E1: TDirEntry): Boolean;
var
 nm,ex: String;
 x    : Integer;
begin
 Result:=False;
 if ReadByte(ofs)<>E1.UserNumber then exit;
 nm:='';
 for x:=1 to 8 do nm:=nm+Chr(ReadByte(ofs+x)AND $7F);
 ex:='';
 for x:=9 to 11 do ex:=ex+Chr(ReadByte(ofs+x)AND $7F);
 nm:=TrimRight(nm);
 ex:=TrimRight(ex);
 if ex<>'' then nm:=nm+'.'+ex;
 if E1.UserNumber>0 then nm:=nm+'['+IntToStr(E1.UserNumber)+']';
 Result:=nm=E1.Filename;
end;

{-------------------------------------------------------------------------------
Delete a file
-------------------------------------------------------------------------------}
function TDiscImage.DeleteSinclairFile(filename: String):Boolean;
var
 dir,entry: Cardinal;
 e        : Integer;
 ofs      : Int64;
 E1       : TDirEntry;
begin
 Result:=False;
 if GetMinorFormatNumber>1 then begin Result:=ZXDeleteFile(filename); exit; end;
 if not FileExists(filename,dir,entry) then exit;
 E1:=FDisc[dir].Entries[entry];
 for e:=0 to FCPM.dirents-1 do
 begin
  ofs:=CPMEntryOfs(e);
  if(ofs>=0)and CPMEntryIs(ofs,E1) then WriteByte($E5,ofs);
 end;
 ReadSinclairDisc;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Attributes: R read only, H system (hidden), A archived
-------------------------------------------------------------------------------}
function TDiscImage.UpdateSinclairFileAttributes(filename,attributes: String):Boolean;
var
 dir,entry: Cardinal;
 e        : Integer;
 ofs      : Int64;
 E1       : TDirEntry;
 procedure Bit(o: Int64;on: Boolean);
 begin
  if on then WriteByte(ReadByte(o)OR $80,o) else WriteByte(ReadByte(o)AND $7F,o);
 end;
begin
 Result:=False;
 if GetMinorFormatNumber>1 then exit;
 if not FileExists(filename,dir,entry) then exit;
 E1:=FDisc[dir].Entries[entry];
 for e:=0 to FCPM.dirents-1 do
 begin
  ofs:=CPMEntryOfs(e);
  if(ofs<0)or not CPMEntryIs(ofs,E1) then continue;
  Bit(ofs+9 ,Pos('R',attributes)>0);
  Bit(ofs+10,Pos('H',attributes)>0);
  Bit(ofs+11,Pos('A',attributes)>0);
 end;
 ReadSinclairDisc;
 Result:=True;
end;

function TDiscImage.UpdateSinclairDiscTitle(title: String): Boolean;
begin
 Result:=False;
end;

{-------------------------------------------------------------------------------
Extract a file (without its header)
-------------------------------------------------------------------------------}
function TDiscImage.ExtractSpectrumFile(filename: String;
                                             var buffer: TDIByteArray): Boolean;
var
 dir,entry: Cardinal;
 E1       : TDirEntry;
 x,size   : Integer;
 ofs      : Int64;
 hl       : Cardinal;
 h        : TDSKHeaderType;
begin
 Result:=False;
 buffer:=nil;
 if GetMinorFormatNumber>1 then begin Result:=ZXExtractFile(filename,buffer); exit; end;
 if not FileExists(filename,dir,entry) then exit;
 E1:=FDisc[dir].Entries[entry];
 size:=Length(E1.Clusters)*FCPM.bls;
 SetLength(buffer,size);
 for x:=0 to size-1 do
 begin
  ofs:=CPMBlockByte(E1.Clusters[x div FCPM.bls],x mod FCPM.bls);
  if ofs>=0 then buffer[x]:=ReadByte(ofs) else buffer[x]:=0;
 end;
 h:=CPMHeader(buffer,hl);
 if h<>diNone then
 begin
  buffer:=Copy(buffer,128,hl);
 end
 else
 begin
  //By records: the length the directory says
  if E1.Length<Length(buffer) then SetLength(buffer,E1.Length);
 end;
 Result:=True;
end;
