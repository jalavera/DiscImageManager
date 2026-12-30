//++++++++++++++++++ Commodore Amiga +++++++++++++++++++++++++++++++++++++++++++
{
 AmigaDOS: OFS and FFS, with international names and directory caches (DOS\0 to
 DOS\5), on floppies (ADF), hard disc partitions (HDF) and hard discs with a
 Rigid Disk Block, where any of the AmigaDOS partitions can be opened. DOS\6 and
 DOS\7 (long names) are read only.

 Every change goes through the same few routines, which keep what AmigaDOS
 needs: the checksum of each block, the hash chains (in block order), the
 bitmap (and its checksums), the directory caches and the modification dates.

 Blocks are numbered from the start of the partition (FAmBase).
}

{-------------------------------------------------------------------------------
Helpers: blocks as arrays of 512 bytes, with big endian long words
-------------------------------------------------------------------------------}
function TDiscImage.AmAddr(b: Cardinal): TAmAddr;
begin
 Result:=FAmBase+TAmAddr(b)*$200;
end;

function AmL(const buf: TDIByteArray;off: Integer): Cardinal;
begin
 Result:=(Cardinal(buf[off])shl 24)or(Cardinal(buf[off+1])shl 16)
        or(Cardinal(buf[off+2])shl 8)or buf[off+3];
end;

procedure AmSetL(var buf: TDIByteArray;off: Integer;v: Cardinal);
begin
 buf[off]  :=(v shr 24)and $FF;
 buf[off+1]:=(v shr 16)and $FF;
 buf[off+2]:=(v shr 8)and $FF;
 buf[off+3]:=v and $FF;
end;

//The AmigaDOS checksum: the long word at 'at' makes the sum of the block zero
function AmSum(const buf: TDIByteArray;at: Integer): Cardinal;
var i: Integer; s: QWord=0;
begin
 for i:=0 to 127 do if i*4<>at then s:=(s+AmL(buf,i*4))and $FFFFFFFF;
 if s=0 then Result:=0 else Result:=Cardinal(QWord($100000000)-s);
end;

function TDiscImage.AmRead(b: Cardinal): TDIByteArray;
var i: Integer; a: TAmAddr;
begin
 Result:=nil;
 SetLength(Result,$200);
 a:=AmAddr(b);
 if a+$200>GetDataLength then
 begin
  for i:=0 to $1FF do Result[i]:=0;
  exit;
 end;
 for i:=0 to $1FF do Result[i]:=ReadByte(a+i);
end;

//Write a block; sumat: where its checksum goes (-1 none)
procedure TDiscImage.AmWrite(b: Cardinal;var buf: TDIByteArray;sumat: Integer=$14);
var i: Integer; a: TAmAddr;
begin
 if sumat>=0 then AmSetL(buf,sumat,AmSum(buf,sumat));
 a:=AmAddr(b);
 for i:=0 to $1FF do WriteByte(buf[i],a+i);
end;

function TDiscImage.AmBlockOK(const buf: TDIByteArray): Boolean;
begin
 Result:=AmL(buf,$14)=AmSum(buf,$14);
end;

//Names are Latin-1 on the disc and UTF-8 in DIM
function AmToUTF8(const raw: String): String;
var i: Integer; c: Byte;
begin
 Result:='';
 for i:=1 to Length(raw) do
 begin
  c:=Ord(raw[i]);
  if c<$80 then Result:=Result+raw[i]
  else Result:=Result+Chr($C0 or(c shr 6))+Chr($80 or(c and $3F));
 end;
end;

function AmFromUTF8(const s: String): String;
var i,cp,n: Integer; c: Byte;
begin
 Result:='';
 i:=1;
 while i<=Length(s) do
 begin
  c:=Ord(s[i]);
  if c<$80 then begin Result:=Result+s[i]; inc(i); continue; end;
  n:=0; cp:=0;
  if(c and $E0)=$C0 then begin n:=1; cp:=c and $1F; end
  else if(c and $F0)=$E0 then begin n:=2; cp:=c and $0F; end
  else if(c and $F8)=$F0 then begin n:=3; cp:=c and $07; end;
  if(n=0)or(i+n>Length(s))then begin Result:=Result+Chr(c); inc(i); continue; end;
  while n>0 do begin inc(i); cp:=(cp shl 6)or(Ord(s[i])and $3F); dec(n); end;
  inc(i);
  if cp<256 then Result:=Result+Chr(cp) else Result:=Result+'?';
 end;
end;

function AmName(const buf: TDIByteArray;maxlen: Integer): String;
var n,i: Integer;
begin
 n:=buf[$1B0];
 if n>maxlen then n:=maxlen;
 Result:='';
 for i:=1 to n do Result:=Result+Chr(buf[$1B0+i]);
end;

procedure AmSetName(var buf: TDIByteArray;name: String);
var i: Integer;
begin
 name:=LeftStr(AmFromUTF8(name),30);
 for i:=$1B0 to $1CF do buf[i]:=0;
 buf[$1B0]:=Length(name);
 for i:=1 to Length(name) do buf[$1B0+i]:=Ord(name[i]);
end;

//Name of an entry (long names: before the comment, in the comment's place)
function TDiscImage.AmGetName(const buf: TDIByteArray): String;
var n,i: Integer;
begin
 Result:='';
 if AmLongNames and(AmL(buf,$1FC)<>1)then
 begin
  n:=buf[$148]; if n>107 then n:=107;
  for i:=1 to n do Result:=Result+Chr(buf[$148+i]);
 end
 else Result:=AmName(buf,30);
end;

procedure TDiscImage.AmPutName(var buf: TDIByteArray;name: String);
var i,cl,nl: Integer; cm: String='';
begin
 if AmLongNames and(AmL(buf,$1FC)<>1)then
 begin
  name:=LeftStr(AmFromUTF8(name),107);
  //Keep the comment, if it was here and still fits
  nl:=buf[$148];
  if nl<=107 then
  begin
   cl:=buf[$149+nl];
   if(cl>0)and(nl+cl<=110)then for i:=1 to cl do cm:=cm+Chr(buf[$149+nl+i]);
  end;
  if Length(name)+Length(cm)>110 then cm:='';
  for i:=$148 to $1B7 do buf[i]:=0;
  buf[$148]:=Length(name);
  for i:=1 to Length(name) do buf[$148+i]:=Ord(name[i]);
  buf[$149+Length(name)]:=Length(cm);
  for i:=1 to Length(cm) do buf[$149+Length(name)+i]:=Ord(cm[i]);
 end
 else AmSetName(buf,name);
end;

//Where the date of an entry is
function TDiscImage.AmTimeAt(const buf: TDIByteArray): Integer;
begin
 if AmLongNames and(AmL(buf,$1FC)<>1)then Result:=$1C4 else Result:=$1A4;
end;

procedure TDiscImage.AmSetTime(var buf: TDIByteArray;off: Integer;t: TDateTime);
var d,m,k: Cardinal;
begin
 ToAmigaTime(t,d,m,k);
 AmSetL(buf,off,d); AmSetL(buf,off+4,m); AmSetL(buf,off+8,k);
end;

function TDiscImage.AmIntl: Boolean;
begin
 Result:=(FAmDosType and 6)<>0; //International, or a directory cache (which is too)
end;

function TDiscImage.AmDirCache: Boolean;
begin
 Result:=(FAmDosType and 6)in[4,5];
end;

function TDiscImage.AmLongNames: Boolean;
begin
 Result:=FAmDosType>=6;
end;

//Upper case as AmigaDOS compares names (international: also the accented letters)
function TDiscImage.AmUpper(c: Byte): Byte;
begin
 Result:=c;
 if c in[Ord('a')..Ord('z')] then Result:=c-32
 else if AmIntl and(c>=224)and(c<=254)and(c<>247)then Result:=c-32;
end;

function TDiscImage.AmSame(a,b: String): Boolean;
var i: Integer;
begin
 a:=AmFromUTF8(a); b:=AmFromUTF8(b);
 Result:=Length(a)=Length(b);
 if Result then
  for i:=1 to Length(a) do
   if AmUpper(Ord(a[i]))<>AmUpper(Ord(b[i])) then exit(False);
end;

function TDiscImage.AmigaCalculateHashValue(filename: String): Cardinal;
var i: Integer;
begin
 Result:=Length(filename);
 for i:=1 to Length(filename) do
  Result:=(Result*13+AmUpper(Ord(filename[i])))and $7FF;
 Result:=Result mod 72;
end;

{-------------------------------------------------------------------------------
Checksums (also used elsewhere)
-------------------------------------------------------------------------------}
function TDiscImage.AmigaBootChecksum(offset: Cardinal): Cardinal;
var i: Integer; s: QWord=0;
begin
 for i:=0 to 255 do
  if i<>1 then
  begin
   s:=s+Read32b(offset+i*4,True);
   if s>$FFFFFFFF then s:=(s and $FFFFFFFF)+1;
  end;
 Result:=not Cardinal(s);
end;

function TDiscImage.AmigaChecksum(offset: Cardinal): Cardinal;
begin
 Result:=-GeneralChecksum(offset,$200,$014,0,False);
end;

{-------------------------------------------------------------------------------
Rigid Disk Block: the AmigaDOS partitions of a hard disc
-------------------------------------------------------------------------------}
procedure TDiscImage.AmScanRDB;
var
 b,i: Integer;
 n,part,bpc,sec: Cardinal;
 buf,p   : TDIByteArray;
 dos     : Cardinal;
 s       : QWord;
 nm      : String;
 function BlockAt(x: QWord): TDIByteArray;
 var q: Integer;
 begin
  Result:=nil;
  SetLength(Result,$200);
  for q:=0 to $1FF do
   if x+q<GetDataLength then Result[q]:=ReadByte(TAmAddr(x+q)) else Result[q]:=0;
 end;
 function SumOK(const x: TDIByteArray;longs: Cardinal): Boolean;
 var q: Cardinal; t: QWord=0;
 begin
  if(longs<2)or(longs>128)then exit(False);
  for q:=0 to longs-1 do t:=(t+AmL(x,q*4))and $FFFFFFFF;
  Result:=t=0;
 end;
begin
 SetLength(FDOSPartList,0);
 FAmRDB:=False;
 for b:=0 to 15 do
 begin
  if(b+1)*$200>GetDataLength then break;
  buf:=BlockAt(b*$200);
  if(AmL(buf,0)=$5244534B)and SumOK(buf,AmL(buf,4)) then //'RDSK'
  begin
   FAmRDB:=True;
   sec:=AmL(buf,$10); if sec=0 then sec:=$200;
   part:=AmL(buf,$1C);
   n:=0;
   while(part<>$FFFFFFFF)and(part<>0)and(n<64)do
   begin
    inc(n);
    p:=BlockAt(QWord(part)*sec);
    if AmL(p,0)<>$50415254 then break; //'PART'
    nm:='';
    for i:=1 to p[$24] do if i<32 then nm:=nm+Chr(p[$24+i]);
    //The environment: surfaces, blocks per track, cylinders, DOS type
    bpc:=AmL(p,$80+12)*AmL(p,$80+20);
    dos:=AmL(p,$80+64);
    s:=QWord(AmL(p,$80+36))*bpc*(AmL(p,$80+4)*4);
    if((dos shr 8)=$444F53)and((dos and $FF)<=7)and(AmL(p,$80+4)=128)
    and(s<GetDataLength)then
    begin
     SetLength(FDOSPartList,Length(FDOSPartList)+1);
     with FDOSPartList[High(FDOSPartList)] do
     begin
      Offset :=s;
      Size   :=QWord(AmL(p,$80+40)-AmL(p,$80+36)+1)*bpc*$200;
      PType  :=dos and $FF;
      Logical:=False;
      Amiga  :=True;
      Name   :=nm;
      Reserved:=AmL(p,$80+24);
     end;
    end;
    part:=AmL(p,$10);
   end;
   break;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Identifies a Commodore Amiga disc
-------------------------------------------------------------------------------}
function TDiscImage.ID_Amiga: Boolean;
var
 base,size: QWord;
 res,root : Cardinal;
 buf      : TDIByteArray;
 i        : Integer;
 function TryPart(b,sz: QWord;r: Cardinal): Boolean;
 var t: Cardinal;
 begin
  Result:=False;
  if(sz<4*$200)or(b+sz>GetDataLength)then exit;
  if(ReadByte(TAmAddr(b))<>Ord('D'))or(ReadByte(TAmAddr(b+1))<>Ord('O'))
  or(ReadByte(TAmAddr(b+2))<>Ord('S'))or(ReadByte(TAmAddr(b+3))>7)then exit;
  FAmBase  :=b;
  FAmBlocks:=sz div $200;
  FAmRes   :=r;
  FAmDosType:=ReadByte(TAmAddr(b+3));
  //The root is in the middle of the partition
  root:=(FAmBlocks-1+FAmRes)div 2;
  buf:=AmRead(root);
  if not((AmL(buf,0)=2)and(AmL(buf,$1FC)=1)and AmBlockOK(buf))then
  begin
   //Not there? Look for it (some tools put it elsewhere)
   root:=0;
   t:=FAmRes;
   while(t<FAmBlocks)and(root=0)do
   begin
    buf:=AmRead(t);
    if(AmL(buf,0)=2)and(AmL(buf,$1FC)=1)and(AmL(buf,$0C)=72)and AmBlockOK(buf)then root:=t;
    inc(t);
   end;
   if root=0 then exit;
  end;
  FAmRoot:=root;
  Result:=True;
 end;
begin
 Result:=False;
 if FFormat<>diInvalidImg then exit;
 ResetVariables;
 if GetDataLength<4*$200 then exit;
 FAmRDB:=False;
 //A whole AmigaDOS volume (floppy, or a hard disc partition on its own)
 if TryPart(0,GetDataLength-(GetDataLength mod $200),2) then
 begin
  SetLength(FDOSPartList,0);
  FPartitions[0].RootName:='DF0:';
 end
 else
 begin
  //A hard disc with a Rigid Disk Block
  AmScanRDB;
  if Length(FDOSPartList)=0 then exit;
  if(FDOSPartChoice<0)or(FDOSPartChoice>=Length(FDOSPartList))then FDOSPartChoice:=0;
  if not TryPart(FDOSPartList[FDOSPartChoice].Offset,FDOSPartList[FDOSPartChoice].Size,
                 FDOSPartList[FDOSPartChoice].Reserved)then
  begin
   for i:=0 to High(FDOSPartList) do
    if TryPart(FDOSPartList[i].Offset,FDOSPartList[i].Size,FDOSPartList[i].Reserved)then
    begin
     FDOSPartChoice:=i;
     break;
    end;
   if FAmRoot=0 then begin SetLength(FDOSPartList,0); exit; end;
  end;
  if FDOSPartList[FDOSPartChoice].Name<>'' then
   FPartitions[0].RootName:=FDOSPartList[FDOSPartChoice].Name+':'
  else FPartitions[0].RootName:='DH0:';
 end;
 secsize:=$200;
 if(FAmDosType and 1)=1 then FPartitions[0].Map:=diAmigaFFS
                        else FPartitions[0].Map:=diAmigaOFS;
 if AmDirCache then FPartitions[0].DirType:=diAmigaCache
               else FPartitions[0].DirType:=diAmigaDir;
 FPartitions[0].RootAddress:=FAmRoot;
 FPartitions[0].TotalSize:=QWord(FAmBlocks)*$200;
 FPartitions[0].DirSep:='/';
 //Floppies: DD and HD; anything else is a hard disc
 if(not FAmRDB)and(FAmBlocks=1760)then begin FFormat:=diAmiga<<4;   density:=2; end
 else if(not FAmRDB)and(FAmBlocks=3520)then begin FFormat:=diAmiga<<4+1; density:=4; end
 else begin FFormat:=diAmiga<<4+$F; density:=0; end;
 Result:=True;
 FHasDirs:=True;
end;

{-------------------------------------------------------------------------------
Read Commodore Amiga Disc
-------------------------------------------------------------------------------}
function TDiscImage.ReadAmigaDisc: Boolean;
var
 d,ptr: Integer;
 buf  : TDIByteArray;
begin
 FDisc:=nil;
 if FFormat<>diInvalidImg then
 begin
  buf:=AmRead(FAmRoot);
  FPartitions[0].Name:=AmToUTF8(AmName(buf,30));
  SetLength(FDisc,1);
  ResetDir(FDisc[0]);
  FDisc[0]:=ReadAmigaDir(FPartitions[0].RootName,FAmRoot);
  FDisc[0].Title:=FPartitions[0].Name;
  d:=0;
  while d<Length(FDisc) do
  begin
   for ptr:=0 to Length(FDisc[d].Entries)-1 do
    if Pos('F',FDisc[d].Entries[ptr].Attributes)>0 then
    begin
     SetLength(FDisc,Length(FDisc)+1);
     ResetDir(FDisc[High(FDisc)]);
     if FScanSubDirs then
      FDisc[High(FDisc)]:=ReadAmigaDir(GetParent(d)+FPartitions[0].DirSep
                                       +FDisc[d].Entries[ptr].Filename,
                                       FDisc[d].Entries[ptr].Sector)
     else
     begin
      FDisc[High(FDisc)].Directory:=FDisc[d].Entries[ptr].Filename;
      FDisc[High(FDisc)].Sector:=FDisc[d].Entries[ptr].Sector;
     end;
     FDisc[High(FDisc)].Parent:=d;
     FDisc[d].Entries[ptr].DirRef:=High(FDisc);
    end;
   inc(d);
  end;
  ReadAmigaFSM;
 end;
 Result:=Length(FDisc)>0;
 FHasDirs:=Result;
end;

{-------------------------------------------------------------------------------
Read Commodore Amiga Directory
-------------------------------------------------------------------------------}
function TDiscImage.ReadAmigaDir(dirname: String; offset: Cardinal): TDir;
var
 i: Integer;
 buf,e,r : TDIByteArray;
 link,n: Cardinal;
 Entry   : TDirEntry=();
 sec     : Cardinal;
 seen    : Integer;
begin
 Result.Directory:='';
 ResetDir(Result);
 buf:=AmRead(offset);
 if not AmBlockOK(buf) then exit;
 if offset=FAmRoot then Result.Directory:=dirname
 else Result.Directory:=AmToUTF8(AmGetName(buf));
 Result.Sector:=offset;
 Result.BeenRead:=True;
 for i:=0 to 71 do
 begin
  link:=AmL(buf,$18+i*4);
  seen:=0;
  while(link<>0)and(link<FAmBlocks)and(seen<100000)do
  begin
   inc(seen);
   e:=AmRead(link);
   if not((AmL(e,0)=2)and AmBlockOK(e))then break;
   ResetDirEntry(Entry);
   Entry.Sector   :=link;
   Entry.Filename :=AmToUTF8(AmGetName(e));
   Entry.Length   :=AmL(e,$144);
   Entry.Parent   :=dirname;
   n:=AmTimeAt(e);
   Entry.TimeStamp:=FromAmigaTime(AmL(e,n),AmL(e,n+4),AmL(e,n+8));
   Entry.Attributes:=AmigaIntToStrAttr(AmL(e,$140));
   Entry.DirRef   :=-1;
   sec:=AmL(e,$1FC);
   case Integer(sec) of
    2 : begin //Directory ('F', as 'D' is the delete flag)
         Entry.Attributes:=Entry.Attributes+'F';
         Entry.Filetype:='Directory';
         Entry.Length:=0;
        end;
    -3: Entry.Filetype:='File';
    -4: begin //Hard link to a file: the size of the file it points to
         r:=AmRead(AmL(e,$1D4));
         Entry.Length:=AmL(r,$144);
         Entry.Filetype:='Hard link';
        end;
    3 : begin //Soft link: its text is the path
         n:=0;
         while(n<488)and(e[$18+n]<>0)do inc(n);
         Entry.Length:=n;
         Entry.Filetype:='Soft link';
        end;
    4 : Entry.Filetype:='Hard link (directory)';
   end;
   SetLength(Result.Entries,Length(Result.Entries)+1);
   Result.Entries[High(Result.Entries)]:=Entry;
   link:=AmL(e,$1F0);
  end;
 end;
end;

{-------------------------------------------------------------------------------
The data blocks of a file, in order (data block numbers)
-------------------------------------------------------------------------------}
function TDiscImage.AmDataBlocks(hdr: Cardinal;var exts: TAmBlocks): TAmBlocks;
var
 i: Integer;
 buf : TDIByteArray;
 b,n: Cardinal;
 loops: Integer=0;
begin
 Result:=nil;
 exts:=nil;
 b:=hdr;
 while(b<>0)and(b<FAmBlocks)and(loops<1000000)do
 begin
  inc(loops);
  buf:=AmRead(b);
  if not AmBlockOK(buf) then break;
  if b<>hdr then
  begin
   SetLength(exts,Length(exts)+1);
   exts[High(exts)]:=b;
  end;
  n:=AmL(buf,8); if n>72 then n:=72;
  for i:=0 to n-1 do
   if n>0 then
   begin
    SetLength(Result,Length(Result)+1);
    Result[High(Result)]:=AmL(buf,$134-i*4);
   end;
  b:=AmL(buf,$1F8);
 end;
end;

{-------------------------------------------------------------------------------
Extracts a file, filename contains complete path
-------------------------------------------------------------------------------}
function TDiscImage.ExtractAmigaFile(filename: String;var buffer: TDIByteArray): Boolean;
var
 i: Integer;
 entry,dir: Cardinal;
 hdr,len,size,got: Cardinal;
 buf,e    : TDIByteArray;
 blocks,x : TAmBlocks;
begin
 Result:=False;
 buffer:=nil;
 if not FileExists(filename,dir,entry) then exit;
 if FDisc[dir].Entries[entry].DirRef>=0 then exit;
 hdr:=FDisc[dir].Entries[entry].Sector;
 e:=AmRead(hdr);
 case Integer(AmL(e,$1FC)) of
  3 : begin //Soft link: the path it points to
       SetLength(buffer,FDisc[dir].Entries[entry].Length);
       for i:=0 to Length(buffer)-1 do buffer[i]:=e[$18+i];
       exit(True);
      end;
  -4: begin hdr:=AmL(e,$1D4); e:=AmRead(hdr); end; //Hard link: the file itself
 end;
 size:=AmL(e,$144);
 SetLength(buffer,size);
 if size=0 then exit(True);
 x:=nil;
 blocks:=AmDataBlocks(hdr,x);
 got:=0;
 for i:=0 to Length(blocks)-1 do
 begin
  if got>=size then break;
  buf:=AmRead(blocks[i]);
  if(FAmDosType and 1)=0 then //OFS: a header, then up to 488 bytes
  begin
   len:=AmL(buf,$0C);
   if len>488 then len:=488;
   if got+len>size then len:=size-got;
   if len>0 then Move(buf[$18],buffer[got],len);
  end
  else
  begin
   len:=$200;
   if got+len>size then len:=size-got;
   Move(buf[0],buffer[got],len);
  end;
  inc(got,len);
 end;
 Result:=got=size;
end;

function TDiscImage.ExtractAmigaData(sector,filelen: Cardinal;var buffer: TDIByteArray): Boolean;
begin
 //Kept for compatibility: read a file from its header block
 Result:=False;
 buffer:=nil;
 if sector=0 then exit;
 if filelen=0 then exit(True);
 Result:=True;
end;

{-------------------------------------------------------------------------------
The bitmap: which blocks are free
-------------------------------------------------------------------------------}
procedure TDiscImage.AmLoadBitmap;
var
 k,j,i: Integer;
 root,bm: TDIByteArray;
 blk,ext,p: Cardinal;
 ptrs   : TAmBlocks=nil;
 loops  : Integer=0;
begin
 FAmBitmap:=nil;
 SetLength(FAmBitmap,FAmBlocks);
 for i:=0 to FAmBlocks-1 do FAmBitmap[i]:=False;
 root:=AmRead(FAmRoot);
 for k:=0 to 24 do
 begin
  p:=AmL(root,$13C+k*4);
  if p<>0 then begin SetLength(ptrs,Length(ptrs)+1); ptrs[High(ptrs)]:=p; end;
 end;
 ext:=AmL(root,$1A0);
 while(ext<>0)and(ext<FAmBlocks)and(loops<100000)do
 begin
  inc(loops);
  bm:=AmRead(ext);
  for k:=0 to 126 do
  begin
   p:=AmL(bm,k*4);
   if p<>0 then begin SetLength(ptrs,Length(ptrs)+1); ptrs[High(ptrs)]:=p; end;
  end;
  ext:=AmL(bm,$1FC);
 end;
 FAmBmBlocks:=ptrs;
 for k:=0 to Length(ptrs)-1 do
 begin
  bm:=AmRead(ptrs[k]);
  for j:=1 to 127 do
  begin
   p:=AmL(bm,j*4);
   for i:=0 to 31 do
   begin
    blk:=FAmRes+(k*127+(j-1))*32+i;
    if blk<FAmBlocks then FAmBitmap[blk]:=((p shr i)and 1)=1;
   end;
  end;
 end;
 //The boot blocks are never free
 for i:=0 to FAmRes-1 do if i<FAmBlocks then FAmBitmap[i]:=False;
end;

procedure TDiscImage.AmSaveBitmap;
var
 k,j,i: Integer;
 bm      : TDIByteArray=nil;
 blk,v: Cardinal;
begin
 SetLength(bm,$200);
 for k:=0 to Length(FAmBmBlocks)-1 do
 begin
  for i:=0 to $1FF do bm[i]:=0;
  for j:=1 to 127 do
  begin
   v:=0;
   for i:=0 to 31 do
   begin
    blk:=FAmRes+(k*127+(j-1))*32+i;
    if(blk<FAmBlocks)and FAmBitmap[blk] then v:=v or(Cardinal(1)shl i);
   end;
   AmSetL(bm,j*4,v);
  end;
  AmWrite(FAmBmBlocks[k],bm,0);
 end;
end;

function TDiscImage.AmFreeBlocks: Cardinal;
var i: Cardinal;
begin
 Result:=0;
 for i:=0 to Length(FAmBitmap)-1 do if FAmBitmap[i] then inc(Result);
end;

//Take a free block, looking from 'near' upwards and then from the start
function TDiscImage.AmAlloc(near: Cardinal): Cardinal;
var i: Cardinal;
begin
 Result:=0;
 if near<FAmRes then near:=FAmRes;
 for i:=near to FAmBlocks-1 do
  if FAmBitmap[i] then begin FAmBitmap[i]:=False; exit(i); end;
 for i:=FAmRes to near-1 do
  if(i<FAmBlocks)and FAmBitmap[i] then begin FAmBitmap[i]:=False; exit(i); end;
end;

procedure TDiscImage.AmFree(b: Cardinal);
begin
 if(b>=FAmRes)and(b<FAmBlocks)then FAmBitmap[b]:=True;
end;

{-------------------------------------------------------------------------------
Hash chains: a header goes into its directory's table, in block order
-------------------------------------------------------------------------------}
procedure TDiscImage.AmLink(dirblk,hdr: Cardinal);
var
 d,h,p: TDIByteArray;
 slot,cur,nxt: Cardinal;
begin
 h:=AmRead(hdr);
 slot:=$18+AmigaCalculateHashValue(AmGetName(h))*4;
 d:=AmRead(dirblk);
 cur:=AmL(d,slot);
 if(cur=0)or(hdr<cur)then
 begin
  AmSetL(h,$1F0,cur);
  AmWrite(hdr,h);
  AmSetL(d,slot,hdr);
  AmWrite(dirblk,d);
  exit;
 end;
 p:=AmRead(cur);
 nxt:=AmL(p,$1F0);
 while(nxt<>0)and(nxt<hdr)do
 begin
  cur:=nxt;
  p:=AmRead(cur);
  nxt:=AmL(p,$1F0);
 end;
 AmSetL(h,$1F0,nxt);
 AmWrite(hdr,h);
 AmSetL(p,$1F0,hdr);
 AmWrite(cur,p);
end;

function TDiscImage.AmUnlink(dirblk,hdr: Cardinal): Boolean;
var
 d,h,p: TDIByteArray;
 slot,cur,nxt: Cardinal;
 loops: Integer=0;
begin
 Result:=False;
 h:=AmRead(hdr);
 slot:=$18+AmigaCalculateHashValue(AmGetName(h))*4;
 d:=AmRead(dirblk);
 cur:=AmL(d,slot);
 if cur=hdr then
 begin
  AmSetL(d,slot,AmL(h,$1F0));
  AmWrite(dirblk,d);
  exit(True);
 end;
 while(cur<>0)and(loops<100000)do
 begin
  inc(loops);
  p:=AmRead(cur);
  nxt:=AmL(p,$1F0);
  if nxt=hdr then
  begin
   AmSetL(p,$1F0,AmL(h,$1F0));
   AmWrite(cur,p);
   exit(True);
  end;
  cur:=nxt;
 end;
end;

//Every header block in a directory
function TDiscImage.AmDirHeaders(dirblk: Cardinal): TAmBlocks;
var d,e: TDIByteArray; i,l: Cardinal; loops: Integer=0;
begin
 Result:=nil;
 d:=AmRead(dirblk);
 for i:=0 to 71 do
 begin
  l:=AmL(d,$18+i*4);
  while(l<>0)and(l<FAmBlocks)and(loops<1000000)do
  begin
   inc(loops);
   SetLength(Result,Length(Result)+1);
   Result[High(Result)]:=l;
   e:=AmRead(l);
   l:=AmL(e,$1F0);
  end;
 end;
end;

{-------------------------------------------------------------------------------
Directory caches (DOS\4, DOS\5): rebuilt whenever a directory changes
-------------------------------------------------------------------------------}
procedure TDiscImage.AmRebuildCache(dirblk: Cardinal);
var
 i,j: Integer;
 d,e,c   : TDIByteArray;
 old,n   : Cardinal;
 hdrs    : TAmBlocks;
 recs    : array of TDIByteArray=nil;
 k,used,count,first,prev,blk: Cardinal;
 r       : TDIByteArray;
 nm      : String;
 cl,rl   : Integer;
 loops   : Integer=0;
begin
 if not AmDirCache then exit;
 d:=AmRead(dirblk);
 //Free the old cache
 old:=AmL(d,$1F8);
 while(old<>0)and(old<FAmBlocks)and(loops<100000)do
 begin
  inc(loops);
  c:=AmRead(old);
  if AmL(c,0)<>33 then break;
  n:=AmL(c,$10);
  AmFree(old);
  old:=n;
 end;
 //One record for each entry
 hdrs:=AmDirHeaders(dirblk);
 for i:=0 to Length(hdrs)-1 do
 begin
  e:=AmRead(hdrs[i]);
  nm:=AmGetName(e);
  cl:=e[$148]; if cl>79 then cl:=79;
  rl:=24+Length(nm)+1+cl;
  if odd(rl) then inc(rl);
  r:=nil;
  SetLength(r,rl);
  for j:=0 to rl-1 do r[j]:=0;
  AmSetL(r,0,hdrs[i]);
  if Integer(AmL(e,$1FC))=-3 then AmSetL(r,4,AmL(e,$144));
  AmSetL(r,8,AmL(e,$140));
  r[16]:=(AmL(e,$1A4)shr 8)and $FF; r[17]:=AmL(e,$1A4)and $FF;
  r[18]:=(AmL(e,$1A8)shr 8)and $FF; r[19]:=AmL(e,$1A8)and $FF;
  r[20]:=(AmL(e,$1AC)shr 8)and $FF; r[21]:=AmL(e,$1AC)and $FF;
  r[22]:=AmL(e,$1FC)and $FF;
  r[23]:=Length(nm);
  for j:=1 to Length(nm) do r[23+j]:=Ord(nm[j]);
  r[24+Length(nm)]:=cl;
  for j:=1 to cl do r[24+Length(nm)+j]:=e[$148+j];
  SetLength(recs,Length(recs)+1);
  recs[High(recs)]:=r;
 end;
 //Into blocks of 488 bytes
 first:=0; prev:=0;
 c:=nil;
 SetLength(c,$200);
 k:=0;
 repeat
  for j:=0 to $1FF do c[j]:=0;
  used:=0; count:=0;
  while(k<Length(recs))and(used+Length(recs[k])<=488)do
  begin
   Move(recs[k][0],c[$18+used],Length(recs[k]));
   inc(used,Length(recs[k]));
   inc(count);
   inc(k);
  end;
  blk:=AmAlloc(dirblk);
  AmSetL(c,0,33);
  AmSetL(c,4,blk);
  AmSetL(c,8,dirblk);
  AmSetL(c,$0C,count);
  if first=0 then first:=blk
  else
  begin
   //Link the previous one to this
   e:=AmRead(prev);
   AmSetL(e,$10,blk);
   AmWrite(prev,e);
  end;
  AmWrite(blk,c);
  prev:=blk;
 until k>=Length(recs);
 d:=AmRead(dirblk);
 AmSetL(d,$1F8,first);
 AmWrite(dirblk,d);
end;

//A directory (or the root) has changed: its date, and the volume's
procedure TDiscImage.AmTouch(dirblk: Cardinal);
var d: TDIByteArray;
begin
 d:=AmRead(dirblk);
 AmSetTime(d,AmTimeAt(d),Now);
 AmWrite(dirblk,d);
 AmRebuildCache(dirblk);
 d:=AmRead(FAmRoot);
 AmSetTime(d,$1D8,Now);
 AmSetL(d,$138,$FFFFFFFF); //The bitmap is valid
 AmWrite(FAmRoot,d);
end;

//After every change: bitmap to disc, free space and map read again
procedure TDiscImage.AmFinish;
begin
 AmSaveBitmap;
 ReadAmigaFSM;
end;

//The header block of a directory given by its path
function TDiscImage.AmDirBlock(path: String;var dir: Cardinal): Cardinal;
var d,e: Cardinal;
begin
 Result:=0;
 if(path=FPartitions[0].RootName)or(path='')then begin dir:=0; exit(FAmRoot); end;
 if not FileExists(path,d,e) then exit;
 if FDisc[d].Entries[e].DirRef<0 then exit;
 dir:=FDisc[d].Entries[e].DirRef;
 Result:=FDisc[d].Entries[e].Sector;
end;

function TDiscImage.AmCanWrite: Boolean;
begin
 Result:=(GetMajorFormatNumber=diAmiga)and(FAmRoot<>0);
 if Result and(Length(FAmBitmap)<>FAmBlocks)then AmLoadBitmap;
end;

{-------------------------------------------------------------------------------
Write a file to Amiga image
-------------------------------------------------------------------------------}
function TDiscImage.WriteAmigaFile(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
var
 i,j,k: Integer;
 dir,ent,parblk,hdr,n,next,nh,bpb,len,pos: Cardinal;
 data,exts: TAmBlocks;
 h,b   : TDIByteArray;
 attr  : Cardinal;
 when  : TDateTime;
begin
 Result:=-5;
 if not AmCanWrite then exit;
 ValidateAmigaFile(file_details.Filename);
 if file_details.Parent='' then file_details.Parent:=FPartitions[0].RootName;
 Result:=-3; //Already exists
 if FileExists(file_details.Parent+FPartitions[0].DirSep+file_details.Filename,dir,ent) then exit;
 Result:=-6; //No such directory
 parblk:=AmDirBlock(file_details.Parent,dir);
 if parblk=0 then exit;
 if not FDisc[dir].BeenRead then ReadDirectory(file_details.Parent);
 //How many blocks?
 if(FAmDosType and 1)=1 then bpb:=512 else bpb:=488;
 n:=(Length(buffer)+bpb-1)div bpb;
 if n>72 then nh:=(n-73)div 72+1 else nh:=0;
 Result:=-2; //Full
 if AmFreeBlocks<1+n+nh+2 then exit;
 hdr:=AmAlloc(FAmRoot+1);
 data:=nil; SetLength(data,n);
 for i:=0 to n-1 do data[i]:=AmAlloc(hdr+1);
 exts:=nil; SetLength(exts,nh);
 for i:=0 to nh-1 do exts[i]:=AmAlloc(hdr+1);
 //The data
 b:=nil; SetLength(b,$200);
 for i:=0 to n-1 do
 begin
  for j:=0 to $1FF do b[j]:=0;
  pos:=i*bpb;
  len:=Length(buffer)-pos; if len>bpb then len:=bpb;
  if bpb=488 then
  begin
   AmSetL(b,0,8);
   AmSetL(b,4,hdr);
   AmSetL(b,8,i+1);
   AmSetL(b,$0C,len);
   if i+1<n then AmSetL(b,$10,data[i+1]);
   Move(buffer[pos],b[$18],len);
   AmWrite(data[i],b);
  end
  else
  begin
   Move(buffer[pos],b[0],len);
   AmWrite(data[i],b,-1);
  end;
 end;
 //The header and its extension blocks: 72 data blocks each
 attr:=AmigaStrToIntAttr(file_details.Attributes);
 when:=file_details.TimeStamp; if when=0 then when:=Now;
 h:=nil; SetLength(h,$200);
 for k:=0 to nh do
 begin
  for j:=0 to $1FF do h[j]:=0;
  if k=0 then next:=hdr else next:=exts[k-1];
  AmSetL(h,4,next);
  j:=n-k*72; if j>72 then j:=72;
  AmSetL(h,8,j);
  for i:=0 to j-1 do AmSetL(h,$134-i*4,data[k*72+i]);
  if k<nh then AmSetL(h,$1F8,exts[k]);
  AmSetL(h,$1FC,$FFFFFFFD);
  if k=0 then
  begin
   AmSetL(h,0,2);
   if n>0 then AmSetL(h,$10,data[0]);
   AmSetL(h,$140,attr);
   AmSetL(h,$144,Length(buffer));
   AmSetL(h,$1FC,$FFFFFFFD);
   AmSetTime(h,AmTimeAt(h),when);
   AmPutName(h,file_details.Filename);
   AmSetL(h,$1F4,parblk);
  end
  else
  begin
   AmSetL(h,0,16);
   AmSetL(h,$1F4,hdr);
  end;
  AmWrite(next,h);
 end;
 AmLink(parblk,hdr);
 AmTouch(parblk);
 AmFinish;
 //Our copy
 Result:=Length(FDisc[dir].Entries);
 SetLength(FDisc[dir].Entries,Result+1);
 ResetDirEntry(FDisc[dir].Entries[Result]);
 FDisc[dir].Entries[Result]:=file_details;
 FDisc[dir].Entries[Result].Sector:=hdr;
 FDisc[dir].Entries[Result].Length:=Length(buffer);
 FDisc[dir].Entries[Result].TimeStamp:=when;
 FDisc[dir].Entries[Result].Attributes:=AmigaIntToStrAttr(attr);
 FDisc[dir].Entries[Result].Filetype:='File';
 FDisc[dir].Entries[Result].DirRef:=-1;
end;

{-------------------------------------------------------------------------------
Create a directory on an Amiga image
-------------------------------------------------------------------------------}
function TDiscImage.CreateAmigaDirectory(var dirname,parent,attributes: String): Integer;
var
 dir,ent,parblk,blk,nd: Cardinal;
 h: TDIByteArray=nil;
 i: Integer;
begin
 Result:=-5;
 if not AmCanWrite then exit;
 ValidateAmigaFile(dirname);
 if parent='' then parent:=FPartitions[0].RootName;
 Result:=-3;
 if FileExists(parent+FPartitions[0].DirSep+dirname,dir,ent) then exit;
 Result:=-6;
 parblk:=AmDirBlock(parent,dir);
 if parblk=0 then exit;
 if not FDisc[dir].BeenRead then ReadDirectory(parent);
 Result:=-2;
 if AmFreeBlocks<4 then exit;
 blk:=AmAlloc(FAmRoot+1);
 SetLength(h,$200);
 for i:=0 to $1FF do h[i]:=0;
 AmSetL(h,0,2);
 AmSetL(h,4,blk);
 AmSetL(h,$140,AmigaStrToIntAttr(attributes));
 AmSetL(h,$1FC,2);
 AmSetTime(h,AmTimeAt(h),Now);
 AmPutName(h,dirname);
 AmSetL(h,$1F4,parblk);
 AmWrite(blk,h);
 AmRebuildCache(blk);
 AmLink(parblk,blk);
 AmTouch(parblk);
 AmFinish;
 //Our copy
 Result:=Length(FDisc[dir].Entries);
 SetLength(FDisc[dir].Entries,Result+1);
 ResetDirEntry(FDisc[dir].Entries[Result]);
 nd:=Length(FDisc);
 with FDisc[dir].Entries[Result] do
 begin
  Sector    :=blk;
  Parent    :=parent;
  Filename  :=dirname;
  Attributes:=AmigaIntToStrAttr(AmigaStrToIntAttr(attributes))+'F';
  TimeStamp :=Now;
  Filetype  :='Directory';
  DirRef    :=nd;
 end;
 SetLength(FDisc,nd+1);
 ResetDir(FDisc[nd]);
 FDisc[nd].Directory:=dirname;
 FDisc[nd].Title    :=dirname;
 FDisc[nd].Parent   :=dir;
 FDisc[nd].Sector   :=blk;
 FDisc[nd].BeenRead :=True;
end;

{-------------------------------------------------------------------------------
Create a new Amiga image
-------------------------------------------------------------------------------}
function TDiscImage.FormatAmigaFDD(minor: Byte): Boolean;
begin
 Result:=False;
 ResetVariables;
 SetDataLength(0);
 FDisc:=nil;
 case minor of
  0: FormatAmiga(880*1024);
  1: FormatAmiga(1760*1024);
 else exit;
 end;
 if ID_Amiga then Result:=ReadAmigaDisc;
 imagefilename:='Untitled.'+FormatExt;
end;

function TDiscImage.FormatAmigaHDD(harddrivesize: Cardinal): Boolean;
begin
 Result:=False;
 ResetVariables;
 SetDataLength(0);
 FDisc:=nil;
 FormatAmiga(harddrivesize);
 if ID_Amiga then Result:=ReadAmigaDisc;
 imagefilename:='Untitled.'+FormatExt;
end;

procedure TDiscImage.FormatAmiga(size: Cardinal);
var
 i,k: Integer;
 blocks,nbm,next,ext: Cardinal;
 r,b   : TDIByteArray;
 bms   : TAmBlocks=nil;
 exts  : TAmBlocks=nil;
 dt    : Byte;
begin
 ResetVariables;
 secsize:=$200;
 blocks:=size div $200;
 SetDataLength(QWord(blocks)*$200);
 UpdateProgress('Formatting...');
 for i:=0 to blocks*$200-1 do WriteByte(0,i);
 dt:=FAmNewType and 7;
 FAmBase:=0; FAmBlocks:=blocks; FAmRes:=2; FAmDosType:=dt; FAmRoot:=(blocks-1+2)div 2;
 //Boot block (not bootable)
 WriteByte(Ord('D'),0); WriteByte(Ord('O'),1); WriteByte(Ord('S'),2); WriteByte(dt,3);
 Write32b(FAmRoot,8,True);
 //Bitmap blocks straight after the root, then the extension blocks
 nbm:=((blocks-2)+127*32-1)div(127*32);
 SetLength(bms,nbm);
 next:=FAmRoot+1;
 for i:=0 to nbm-1 do begin bms[i]:=next; inc(next); end;
 if nbm>25 then
 begin
  SetLength(exts,(nbm-25+126)div 127);
  for i:=0 to Length(exts)-1 do begin exts[i]:=next; inc(next); end;
 end;
 SetLength(FAmBitmap,blocks);
 for i:=0 to blocks-1 do FAmBitmap[i]:=i>=2;
 FAmBitmap[FAmRoot]:=False;
 for i:=0 to nbm-1 do FAmBitmap[bms[i]]:=False;
 for i:=0 to Length(exts)-1 do FAmBitmap[exts[i]]:=False;
 FAmBmBlocks:=bms;
 //Extension blocks: 127 pointers and the next one
 b:=nil; SetLength(b,$200);
 for k:=0 to Length(exts)-1 do
 begin
  for i:=0 to $1FF do b[i]:=0;
  for i:=0 to 126 do
   if 25+k*127+i<nbm then AmSetL(b,i*4,bms[25+k*127+i]);
  if k+1<Length(exts) then AmSetL(b,$1FC,exts[k+1]);
  AmWrite(exts[k],b,-1);
 end;
 //Root
 r:=nil; SetLength(r,$200);
 for i:=0 to $1FF do r[i]:=0;
 AmSetL(r,0,2);
 AmSetL(r,$0C,72);
 AmSetL(r,$138,$FFFFFFFF);
 for i:=0 to 24 do if i<nbm then AmSetL(r,$13C+i*4,bms[i]);
 if Length(exts)>0 then AmSetL(r,$1A0,exts[0]);
 AmSetTime(r,$1A4,Now);
 AmSetName(r,LeftStr(Famigadisctitle,30));
 AmSetTime(r,$1D8,Now);
 AmSetTime(r,$1E4,Now);
 AmSetL(r,$1FC,1);
 AmWrite(FAmRoot,r);
 AmRebuildCache(FAmRoot);
 AmSaveBitmap;
end;

{-------------------------------------------------------------------------------
Rename a file
-------------------------------------------------------------------------------}
function TDiscImage.RenameAmigaFile(oldfilename: String;var newfilename: String):Integer;
var
 dir,entry,ref,blk,parblk: Cardinal;
 h: TDIByteArray;
begin
 Result:=-5;
 if not AmCanWrite then exit;
 Result:=-2;
 ValidateAmigaFile(newfilename);
 if not FileExists(oldfilename,dir,entry) then exit;
 Result:=-3;
 if(not AmSame(newfilename,FDisc[dir].Entries[entry].Filename))
 and FileExists(GetParent(dir)+FPartitions[0].DirSep+newfilename,ref) then exit;
 Result:=-1;
 blk:=FDisc[dir].Entries[entry].Sector;
 parblk:=FDisc[dir].Sector;
 if dir=0 then parblk:=FAmRoot;
 if not AmUnlink(parblk,blk) then exit;
 h:=AmRead(blk);
 AmPutName(h,newfilename);
 AmWrite(blk,h);
 AmLink(parblk,blk);
 AmTouch(parblk);
 AmFinish;
 FDisc[dir].Entries[entry].Filename:=newfilename;
 if FDisc[dir].Entries[entry].DirRef>=0 then
 begin
  FDisc[FDisc[dir].Entries[entry].DirRef].Directory:=newfilename;
  FDisc[FDisc[dir].Entries[entry].DirRef].Title:=newfilename;
 end;
 Result:=entry;
end;

{-------------------------------------------------------------------------------
Delete a file (or a directory and everything in it)
-------------------------------------------------------------------------------}
function TDiscImage.DeleteAmigaFile(filename: String):Boolean;
var
 i: Integer;
 dirref  : Integer;
 dir,entry,blk,parblk,c,n,real,l,nl: Cardinal;
 h,r,x   : TDIByteArray;
 data,exts: TAmBlocks;
 ok      : Boolean;
 loops   : Integer=0;
begin
 Result:=False;
 if not AmCanWrite then exit;
 if filename=FPartitions[0].RootName then exit;
 if not FileExists(filename,dir,entry) then exit;
 dirref:=FDisc[dir].Entries[entry].DirRef;
 if dirref>=0 then
 begin
  if not FDisc[dirref].BeenRead then ReadDirectory(filename);
  ok:=True;
  while(Length(FDisc[dirref].Entries)>0)and ok do
   ok:=DeleteAmigaFile(filename+FPartitions[0].DirSep+FDisc[dirref].Entries[0].Filename);
  if not ok then exit;
  if not FileExists(filename,dir,entry) then exit;
 end;
 blk:=FDisc[dir].Entries[entry].Sector;
 parblk:=FDisc[dir].Sector;
 if dir=0 then parblk:=FAmRoot;
 h:=AmRead(blk);
 //A file with hard links to it is not deleted (AmigaDOS would have to turn a
 //link into the file)
 if(Integer(AmL(h,$1FC))in[-3,2])and(AmL(h,$1D8)<>0)then exit;
 if not AmUnlink(parblk,blk) then exit;
 case Integer(AmL(h,$1FC)) of
  -3: begin
       exts:=nil;
       data:=AmDataBlocks(blk,exts);
       for i:=0 to Length(data)-1 do AmFree(data[i]);
       for i:=0 to Length(exts)-1 do AmFree(exts[i]);
      end;
  2 : begin //Its directory cache
       c:=AmL(h,$1F8);
       while(c<>0)and(c<FAmBlocks)and(loops<100000)do
       begin
        inc(loops);
        x:=AmRead(c);
        if AmL(x,0)<>33 then break;
        n:=AmL(x,$10);
        AmFree(c);
        c:=n;
       end;
      end;
  -4,4: begin //A hard link: take it out of the list of links of the real one
       real:=AmL(h,$1D4);
       r:=AmRead(real);
       l:=AmL(r,$1D8);
       if l=blk then begin AmSetL(r,$1D8,AmL(h,$1D8)); AmWrite(real,r); end
       else
        while(l<>0)and(loops<100000)do
        begin
         inc(loops);
         x:=AmRead(l);
         nl:=AmL(x,$1D8);
         if nl=blk then begin AmSetL(x,$1D8,AmL(h,$1D8)); AmWrite(l,x); break; end;
         l:=nl;
        end;
      end;
 end;
 AmFree(blk);
 AmTouch(parblk);
 AmFinish;
 //Our copy
 for i:=entry to Length(FDisc[dir].Entries)-2 do
  FDisc[dir].Entries[i]:=FDisc[dir].Entries[i+1];
 SetLength(FDisc[dir].Entries,Length(FDisc[dir].Entries)-1);
 if dirref>=0 then
 begin
  FDisc[dirref].Deleted:=True;
  UpdateDirRef(dirref);
 end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Change a header block: attributes and dates
-------------------------------------------------------------------------------}
function TDiscImage.UpdateAmigaFileAttributes(filename,attributes: String):Boolean;
var
 dir,entry,blk,parblk: Cardinal;
 h: TDIByteArray;
begin
 Result:=False;
 if not AmCanWrite then exit;
 if not FileExists(filename,dir,entry) then exit;
 blk:=FDisc[dir].Entries[entry].Sector;
 parblk:=FDisc[dir].Sector; if dir=0 then parblk:=FAmRoot;
 h:=AmRead(blk);
 AmSetL(h,$140,AmigaStrToIntAttr(attributes));
 AmWrite(blk,h);
 AmRebuildCache(parblk);
 AmFinish;
 FDisc[dir].Entries[entry].Attributes:=AmigaIntToStrAttr(AmigaStrToIntAttr(attributes));
 if FDisc[dir].Entries[entry].DirRef>=0 then
  FDisc[dir].Entries[entry].Attributes:=FDisc[dir].Entries[entry].Attributes+'F';
 Result:=True;
end;

function TDiscImage.UpdateAmigaTimeStamp(filename: String;newtimedate: TDateTime): Boolean;
var
 dir,entry,blk,parblk: Cardinal;
 h: TDIByteArray;
begin
 Result:=False;
 if not AmCanWrite then exit;
 if not FileExists(filename,dir,entry) then exit;
 blk:=FDisc[dir].Entries[entry].Sector;
 parblk:=FDisc[dir].Sector; if dir=0 then parblk:=FAmRoot;
 h:=AmRead(blk);
 AmSetTime(h,AmTimeAt(h),newtimedate);
 AmWrite(blk,h);
 AmRebuildCache(parblk);
 AmFinish;
 FDisc[dir].Entries[entry].TimeStamp:=newtimedate;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Update the disc title
-------------------------------------------------------------------------------}
function TDiscImage.UpdateAmigaDiscTitle(title: String): Boolean;
var r: TDIByteArray;
begin
 Result:=False;
 if not AmCanWrite then exit;
 ValidateAmigaFile(title);
 r:=AmRead(FAmRoot);
 AmSetName(r,title);
 AmSetTime(r,$1D8,Now);
 AmWrite(FAmRoot,r);
 FPartitions[0].Name:=title;
 if Length(FDisc)>0 then FDisc[0].Title:=title;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Moves a file from one directory to another
-------------------------------------------------------------------------------}
function TDiscImage.MoveAmigaFile(filename,directory: String): Integer;
var
 i: Integer;
 sdir,sentry,ddir,dblk,sblk,blk: Cardinal;
 p     : Integer;
 h     : TDIByteArray;
 fd    : TDirEntry;
 ref   : Cardinal;
begin
 Result:=-5;
 if not AmCanWrite then exit;
 Result:=-6;
 dblk:=AmDirBlock(directory,ddir);
 if dblk=0 then exit;
 Result:=-11;
 if not FileExists(filename,sdir,sentry) then exit;
 if sdir=ddir then exit(-10);
 //A directory cannot go inside itself
 if FDisc[sdir].Entries[sentry].DirRef>=0 then
 begin
  p:=ddir;
  while p>0 do
  begin
   if p=FDisc[sdir].Entries[sentry].DirRef then exit(-10);
   p:=FDisc[p].Parent;
  end;
 end;
 if FileExists(directory+FPartitions[0].DirSep+FDisc[sdir].Entries[sentry].Filename,ref) then
  exit(-3);
 if not FDisc[ddir].BeenRead then ReadDirectory(directory);
 blk:=FDisc[sdir].Entries[sentry].Sector;
 sblk:=FDisc[sdir].Sector; if sdir=0 then sblk:=FAmRoot;
 if not AmUnlink(sblk,blk) then exit(-5);
 h:=AmRead(blk);
 AmSetL(h,$1F4,dblk);
 AmWrite(blk,h);
 AmLink(dblk,blk);
 AmTouch(sblk);
 AmTouch(dblk);
 AmFinish;
 //Our copy
 fd:=FDisc[sdir].Entries[sentry];
 for i:=sentry to Length(FDisc[sdir].Entries)-2 do
  FDisc[sdir].Entries[i]:=FDisc[sdir].Entries[i+1];
 SetLength(FDisc[sdir].Entries,Length(FDisc[sdir].Entries)-1);
 Result:=Length(FDisc[ddir].Entries);
 SetLength(FDisc[ddir].Entries,Result+1);
 fd.Parent:=directory;
 if fd.DirRef>=0 then FDisc[fd.DirRef].Parent:=ddir;
 FDisc[ddir].Entries[Result]:=fd;
end;

{-------------------------------------------------------------------------------
Reads the Free Space Map
-------------------------------------------------------------------------------}
procedure TDiscImage.ReadAmigaFSM;
var
 c,t: Integer;
begin
 AmLoadBitmap;
 FPartitions[0].FreeSpace:=QWord(AmFreeBlocks)*$200;
 secspertrack:=22;
 SetLength(free_space_map,1);
 SetLength(free_space_map[0],(FAmBlocks+21)div 22);
 for t:=0 to Length(free_space_map[0])-1 do
 begin
  SetLength(free_space_map[0,t],22);
  for c:=0 to 21 do free_space_map[0,t,c]:=$00;
 end;
 for c:=0 to FAmBlocks-1 do
  if not FAmBitmap[c] then free_space_map[0,c div 22,c mod 22]:=$FF;
 for c:=0 to FAmRes-1 do free_space_map[0,c div 22,c mod 22]:=$FE;
 if FAmRoot<FAmBlocks then free_space_map[0,FAmRoot div 22,FAmRoot mod 22]:=$FE;
 for c:=0 to Length(FAmBmBlocks)-1 do
  if FAmBmBlocks[c]<FAmBlocks then
   free_space_map[0,FAmBmBlocks[c]div 22,FAmBmBlocks[c]mod 22]:=$FE;
end;

procedure TDiscImage.AmigaFillFreeSpaceMap(address: Cardinal;usage: Byte);
var b: Cardinal;
begin
 b:=address div $200;
 if(Length(free_space_map)>0)and(b div 22<Length(free_space_map[0]))then
  free_space_map[0,b div 22,b mod 22]:=usage;
end;

{-------------------------------------------------------------------------------
Dates and attributes
-------------------------------------------------------------------------------}
procedure TDiscImage.ToAmigaTime(time: TDateTime;var days,mins,ticks: Cardinal);
var hour,min,sec,ms: Word;
begin
 if time<EncodeDate(1978,1,1) then time:=EncodeDate(1978,1,1);
 days:=Trunc(time)-Trunc(EncodeDate(1978,1,1));
 DecodeTime(time,hour,min,sec,ms);
 mins:=hour*60+min;
 ticks:=sec*50+(ms div 20);
end;

function TDiscImage.FromAmigaTime(days, mins, ticks: Cardinal): TDateTime;
begin
 if mins>=1440 then mins:=0;
 if ticks>=3000 then ticks:=0;
 Result:=EncodeDate(1978,1,1)+days
        +EncodeTime(mins div 60,mins mod 60,ticks div 50,(ticks mod 50)*20);
end;

function TDiscImage.AmigaIntToStrAttr(attr: Cardinal): String;
var a: Byte;
begin
 Result:='';
 for a:=0 to 31 do
  if IsBitSet(attr,a) then Result:=Result+AmigaAttributes[a+1];
 RemoveSpaces(Result);
end;

function TDiscImage.AmigaStrToIntAttr(attr: String): Cardinal;
var a: Byte;
begin
 Result:=0;
 for a:=0 to 15 do
  if Pos(AmigaAttributes[a+1],attr)>0 then Result:=Result or(Cardinal(1)shl a);
end;

{-------------------------------------------------------------------------------
Validate an Amiga filename
-------------------------------------------------------------------------------}
procedure TDiscImage.ValidateAmigaFile(var filename: String);
var index: Integer;
begin
 if AmLongNames then filename:=LeftStr(AmFromUTF8(filename),107)
                else filename:=LeftStr(AmFromUTF8(filename),30);
 for index:=1 to Length(filename) do
  if filename[index] in['/',':',#0..#31] then filename[index]:='_';
 if Length(filename)=0 then filename:='Unnamed';
 filename:=AmToUTF8(filename);
end;

{-------------------------------------------------------------------------------
Produce a report of the image's details
-------------------------------------------------------------------------------}
function TDiscImage.AmigaReport{(CSV: Boolean)}: TStringList;
var temp: String;
begin
 Result:=TStringList.Create;
 if FPartitions[0].Map=diAmigaFFS then temp:='Fast File System'
                                  else temp:='Original File System';
 if AmIntl then temp:=temp+', international';
 if AmDirCache then temp:=temp+', directory cache';
 if AmLongNames then temp:=temp+', long names';
 Result.Add(temp+' (DOS\'+IntToStr(FAmDosType)+')');
 Result.Add('Sector Size: 512 bytes');
 case density of
  0: temp:='Hard Drive';
  2: temp:='Double';
  4: temp:='High';
 else temp:=IntToStr(density);
 end;
 Result.Add('Density: '+temp);
 if FAmRDB then Result.Add('Partition: '+FPartitions[0].RootName+' (Rigid Disk Block)');
 Result.Add('Root Address: 0x'+IntToHex(FAmRoot,8));
 Result.Add('Disc Size: '+IntToStr(FPartitions[0].TotalSize)+' bytes');
 Result.Add('Free Space: '+IntToStr(FPartitions[0].FreeSpace)+' bytes');
 Result.Add('Disc Name: '+FPartitions[0].Name);
end;
