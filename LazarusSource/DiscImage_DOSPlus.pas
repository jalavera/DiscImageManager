//++++++++++++++++++ Acorn DOS Plus ++++++++++++++++++++++++++++++++++++++++++++

{-------------------------------------------------------------------------------
Identifies a DOS Plus disc and which type
-------------------------------------------------------------------------------}
{-------------------------------------------------------------------------------
MSX discs. MSX-DOS 1 works out the shape of a disc from the media byte at the
start of the FAT, and some discs have no BPB in their boot sector: then one is
put there (in memory; it is saved with the image), from the same table.
-------------------------------------------------------------------------------}
function MSXGeometry(media: Byte;var total,spc,root,spf,spt,heads: Word): Boolean;
begin
 Result:=True;
 case media of
  $F8: begin total:= 720; spc:=2; root:=112; spf:=2; spt:=9; heads:=1; end; //1DD, 9 sectors
  $F9: begin total:=1440; spc:=2; root:=112; spf:=3; spt:=9; heads:=2; end; //2DD, 9 sectors
  $FA: begin total:= 640; spc:=2; root:=112; spf:=1; spt:=8; heads:=1; end; //1DD, 8 sectors
  $FB: begin total:=1280; spc:=2; root:=112; spf:=2; spt:=8; heads:=2; end; //2DD, 8 sectors
 else Result:=False;
 end;
end;

procedure TDiscImage.MSXFixBPB;
var total,spc,root,spf,spt,nhd: Word; media: Byte;
begin
 if GetDataLength<$800 then exit;
 if Read16b($0B)=512 then exit; //Already has one
 media:=ReadByte($200);
 if(ReadByte($201)<>$FF)or(ReadByte($202)<>$FF)then exit;
 if not MSXGeometry(media,total,spc,root,spf,spt,nhd) then exit;
 if GetDataLength<total*512-9*512 then exit; //Allow a short last track
 if GetDataLength<total*512 then SetDataLength(total*512);
 if(ReadByte(0)<>$E9)and(ReadByte(0)<>$EB)then
 begin
  WriteByte($EB,0); WriteByte($FE,1); WriteByte($90,2);
 end;
 Write16b(512,$0B);
 WriteByte(spc,$0D);
 Write16b(1,$0E);
 WriteByte(2,$10);
 Write16b(root,$11);
 Write16b(total,$13);
 WriteByte(media,$15);
 Write16b(spf,$16);
 Write16b(spt,$18);
 Write16b(nhd,$1A);
 Write16b(0,$1C);
 FMSX:=True;
end;

{-------------------------------------------------------------------------------
Is this DOS disc an MSX one?
-------------------------------------------------------------------------------}
function TDiscImage.IsMSXDisc: Boolean;
begin
 Result:=False;
 if(GetMajorFormatNumber<>diDOSPlus)or(Length(FDOSPartList)>0)or(doshead<>0)then exit;
 if GetDataLength>2*1024*1024 then exit;
 Result:=((ReadByte(0)=$EB)and(ReadByte(1)=$FE))      //Jumps to itself: MSX
       or(ReadString(3,-3)='MSX')
       or((ReadByte($15)in[$F8,$FA,$FB])and(Read16b($1A)=1)  //Single sided 80 tracks
          and(Read16b($13)*512=GetDataLength));
end;

{-------------------------------------------------------------------------------
A new MSX disc: 0 = 720K (2DD), 1 = 360K (1DD)
-------------------------------------------------------------------------------}
function TDiscImage.FormatMSX(minor: Byte): Boolean;
var total,spc,root,spf,spt,nhd,i: Word; media: Byte; j: Cardinal; oem: String;
begin
 Result:=False;
 if minor=0 then media:=$F9 else media:=$F8;
 MSXGeometry(media,total,spc,root,spf,spt,nhd);
 ResetVariables;
 FDisc:=nil;
 FFormat:=diInvalidImg;
 SetDataLength(0);
 SetDataLength(total*512);
 for j:=0 to total*512-1 do WriteByte(0,j);
 //Boot sector: a jump to itself, the BPB, and code that does not boot
 WriteByte($EB,0); WriteByte($FE,1); WriteByte($90,2);
 oem:='MSX_DIM ';
 for i:=1 to 8 do WriteByte(Ord(oem[i]),2+i);
 Write16b(512,$0B);
 WriteByte(spc,$0D);
 Write16b(1,$0E);
 WriteByte(2,$10);
 Write16b(root,$11);
 Write16b(total,$13);
 WriteByte(media,$15);
 Write16b(spf,$16);
 Write16b(spt,$18);
 Write16b(nhd,$1A);
 WriteByte($D0,$1E); //RET NC
 WriteByte($C9,$1F); //RET: not a system disc, so on to BASIC
 //Both FATs
 for i:=0 to 1 do
 begin
  WriteByte(media,512*(1+i*spf));
  WriteByte($FF,512*(1+i*spf)+1);
  WriteByte($FF,512*(1+i*spf)+2);
 end;
 if IDImage then
 begin
  ReadImage;
  Result:=Length(FDisc)>0;
  imagefilename:='Untitled.'+FormatExt;
 end;
end;

function TDiscImage.ID_DOSPlus: Boolean;
var
 idbyte: Byte=0;
 index : Integer=0;
 found : Boolean=False;
begin
 Result:=False;
 if FFormat=diInvalidImg then
 begin
  ResetVariables;
  FMSX:=False;
  MSXFixBPB;
  //This will only identify a plain DOS Plus disc, not an ADFS Hybrid
  if Read16b($0001)=$FFFF then
  begin
   //Disc ID Byte
   idbyte:=ReadByte($0000);
   //Set the format based on this ID
   if idbyte>$FB then
   begin
    FFormat:=diDOSPlus<<4;
    //Sectors per track
    secspertrack:=9;
    if idbyte>$FD then secspertrack:=8;
    //Sector size
    secsize:=256;
    doshead:=0;
    //Set root address and root size
    FPartitions[0].RootAddress:=$800;
    FPartitions[0].RootSize:=$C0*$20;
    Fdosroot:=FPartitions[0].RootAddress;
    dosroot_size:=FPartitions[0].RootSize;
    //Set the disc size
    FPartitions[0].TotalSize:=GetDataLength;
    //And cluster size
    cluster_size:=$400;
    dosalloc:=1;
    DOSBlocks:=FPartitions[0].TotalSize div cluster_size;
    //FAT Size and type
    DOSFATSize:=1; //This is one less than the actual size
    NumFATs:=1;
    FATType:=diFAT12;
    //Where is the FAT?
    dosmap:=doshead;
    dosmap2:=doshead;
    //Attribute of the first entry of the root will indicate the volume name (bit 3)
    if ReadByte(FPartitions[0].RootAddress+$B)<>$8 then FFormat:=diInvalidImg;
   end;
  end;
  //Normal DOS disc (i.e. has a header)?
  if FFormat=diInvalidImg then //Only check if nothing found
  begin
   found:=IDDOSPartition($0000);
   if found then SetLength(FDOSPartList,0) //Not a partitioned disc
   else
   begin
    //Not there? Then look for DOS partitions in an MBR partition table, as
    //found on hard disc images (e.g. from PC emulators)
    ScanMBRPartitions;
    if Length(FDOSPartList)>0 then
    begin
     //Open the chosen partition
     if(FDOSPartChoice<0)or(FDOSPartChoice>=Length(FDOSPartList))then
      FDOSPartChoice:=0;
     found:=IDDOSPartition(FDOSPartList[FDOSPartChoice].Offset);
     //Not valid? Then use the first one that is
     if not found then
      for index:=0 to Length(FDOSPartList)-1 do
       if not found then
       begin
        found:=IDDOSPartition(FDOSPartList[index].Offset);
        if found then FDOSPartChoice:=index;
       end;
    end;
   end;
   if found then
   begin
    //ReadDOSHeader;
    FPartitions[0].TotalSize:=DOSBlocks*cluster_size;
    //Set the format
    FFormat:=diDOSPlus<<4;
    //And update it with the appropriate FAT
    if FATType=diFAT12 then inc(FFormat,1);
    if FATType=diFAT16 then inc(FFormat,2);
    if FATType=diFAT32 then inc(FFormat,3);
   end;
  end;
  Result:=GetMajorFormatNumber=diDOSPlus;
  FHasDirs:=Result;
  FMSX:=Result and(FMSX or IsMSXDisc);
 end;
end;

{-------------------------------------------------------------------------------
Find the DOS partitions in an MBR partition table, including the logical drives
inside an extended partition (hard disc images)
-------------------------------------------------------------------------------}
procedure TDiscImage.ScanMBRPartitions;
var
 index : Integer=0;
 ptype : Byte=0;
 start : Cardinal=0;
 size  : Cardinal=0;
 ext   : Cardinal=0;
 ebr   : Cardinal=0;
 nxt  : Cardinal=0;
 count : Integer=0;
const
 DOSTypes = [$01,$04,$06,$0B,$0C,$0E];//FAT12, FAT16 and FAT32 partitions
 ExtTypes = [$05,$0F,$85];            //Extended partitions
 procedure AddMBRPart(lba,secs: Cardinal;pt: Byte;logical: Boolean);
 begin
  //Ignore anything that is beyond the end of the image
  if QWord(lba)*$200>=GetDataLength then exit;
  SetLength(FDOSPartList,Length(FDOSPartList)+1);
  FDOSPartList[Length(FDOSPartList)-1].Offset :=lba*$200;
  FDOSPartList[Length(FDOSPartList)-1].Size   :=secs*$200;
  FDOSPartList[Length(FDOSPartList)-1].PType  :=pt;
  FDOSPartList[Length(FDOSPartList)-1].Logical:=logical;
 end;
begin
 SetLength(FDOSPartList,0);
 //Must have the boot signature
 if GetDataLength<$200 then exit;
 if(ReadByte($1FE)<>$55)or(ReadByte($1FF)<>$AA)then exit;
 //Primary partitions first
 for index:=0 to 3 do
 begin
  ptype:=ReadByte($1BE+index*$10+4);
  start:=Read32b($1BE+index*$10+8);
  size :=Read32b($1BE+index*$10+12);
  if(ptype in DOSTypes)and(start>0)then AddMBRPart(start,size,ptype,False);
  if(ptype in ExtTypes)and(start>0)and(ext=0)then ext:=start;
 end;
 //Then the logical drives, following the chain of extended boot records
 if ext>0 then
 begin
  ebr:=ext;
  count:=0;
  repeat
   inc(count);
   nxt:=0;
   if QWord(ebr)*$200+$200>GetDataLength then break;
   if(ReadByte(ebr*$200+$1FE)<>$55)or(ReadByte(ebr*$200+$1FF)<>$AA)then break;
   //First entry is the logical drive (relative to this EBR)
   ptype:=ReadByte(ebr*$200+$1BE+4);
   start:=Read32b(ebr*$200+$1BE+8);
   size :=Read32b(ebr*$200+$1BE+12);
   if(ptype in DOSTypes)and(start>0)then AddMBRPart(ebr+start,size,ptype,True);
   //Second entry points to the next EBR (relative to the extended partition)
   if ReadByte(ebr*$200+$1CE+4)in ExtTypes then
    nxt:=Read32b(ebr*$200+$1CE+8);
   if nxt>0 then ebr:=ext+nxt;
  until(nxt=0)or(count>=64);
 end;
end;

{-------------------------------------------------------------------------------
Remove every long filename in the image, leaving each entry with the short name
it already has (the one DOS sees). Returns True if anything was changed.
-------------------------------------------------------------------------------}
function TDiscImage.RemoveDOSLongFilenames: Boolean;
var
 d      : Integer=0;
 e      : Integer=0;
 r      : Integer=0;
 changed: array of Boolean=nil;
begin
 Result:=False;
 if GetMajorFormatNumber<>diDOSPlus then exit;
 //Make sure every directory has been read in
 d:=0;
 while d<Length(FDisc) do
 begin
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
   begin
    r:=FDisc[d].Entries[e].DirRef;
    if(r>=0)and(r<Length(FDisc))then
     if not FDisc[r].BeenRead then
      ReadDirectory(GetParent(d)+DirSep(0)+FDisc[d].Entries[e].Filename);
   end;
  inc(d);
 end;
 //Give every entry with a long filename its short name
 SetLength(changed,Length(FDisc));
 for d:=0 to Length(FDisc)-1 do
 begin
  changed[d]:=False;
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
    if(FDisc[d].Entries[e].ShortFilename<>'')
    and(FDisc[d].Entries[e].Filename<>FDisc[d].Entries[e].ShortFilename)then
    begin
     FDisc[d].Entries[e].Filename:=FDisc[d].Entries[e].ShortFilename;
     //A directory also needs its own record renaming
     r:=FDisc[d].Entries[e].DirRef;
     if(r>=0)and(r<Length(FDisc))then
     begin
      FDisc[r].Directory:=FDisc[d].Entries[e].ShortFilename;
      FDisc[r].Title    :=FDisc[d].Entries[e].ShortFilename;
     end;
     changed[d]:=True;
    end;
 end;
 //The paths may have changed, so update the parents
 for d:=0 to Length(FDisc)-1 do
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
    FDisc[d].Entries[e].Parent:=GetParent(d);
 //And write back the directories that have changed
 for d:=0 to Length(FDisc)-1 do
  if changed[d] then
  begin
   UpdateDOSDirectory(GetParent(d));
   Result:=True;
  end;
end;

{-------------------------------------------------------------------------------
A long filename without any path in it, or '' if it has characters that a
long filename can not have
-------------------------------------------------------------------------------}
function CleanDOSLongName(name: String): String;
var
 i: Integer=0;
begin
 //Only what is after the last \ or /
 i:=Length(name);
 while(i>0)and(name[i]<>'\')and(name[i]<>'/')do dec(i);
 if i>0 then name:=Copy(name,i+1);
 Result:=name;
 for i:=1 to Length(name) do
  if(name[i]<' ')or(name[i] in [':','*','?','"','<','>','|'])then exit('');
end;

{-------------------------------------------------------------------------------
Write back every directory, after long filenames with paths in them have been
found when reading the image. Returns True if anything was repaired.
-------------------------------------------------------------------------------}
function TDiscImage.RepairDOSNames: Boolean;
var
 d: Integer=0;
 e: Integer=0;
 r: Integer=0;
begin
 Result:=False;
 if GetMajorFormatNumber<>diDOSPlus then exit;
 //Make sure every directory has been read in (which may find more)
 d:=0;
 while d<Length(FDisc) do
 begin
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
   begin
    r:=FDisc[d].Entries[e].DirRef;
    if(r>=0)and(r<Length(FDisc))then
     if not FDisc[r].BeenRead then
      ReadDirectory(GetParent(d)+DirSep(0)+FDisc[d].Entries[e].Filename);
   end;
  inc(d);
 end;
 if not FDOSBadLFN then exit;
 //Names of directories may have changed, so update the parents
 for d:=0 to Length(FDisc)-1 do
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
   begin
    r:=FDisc[d].Entries[e].DirRef;
    if(r>=0)and(r<Length(FDisc))then
    begin
     FDisc[r].Directory:=FDisc[d].Entries[e].Filename;
     FDisc[r].Title    :=FDisc[d].Entries[e].Filename;
    end;
   end;
 for d:=0 to Length(FDisc)-1 do
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
    FDisc[d].Entries[e].Parent:=GetParent(d);
 //Write them all back
 for d:=0 to Length(FDisc)-1 do
  if not FDisc[d].Deleted then UpdateDOSDirectory(GetParent(d));
 FDOSBadLFN:=False;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Is this a file DOS needs to boot (or one with the System attribute)? These are
not moved when the root is sorted.
-------------------------------------------------------------------------------}
function TDiscImage.DOSBootFile(const A: TDirEntry): Boolean;
var
 n   : String='';
 nm  : String='';
 ext : String='';
 raw : String='';
 i   : Integer=0;
 from: Integer=0;
begin
 n:=UpperCase(A.ShortFilename);
 if n='' then n:=UpperCase(A.Filename);
 //The files the various DOSes need to start (and the compressed disc drivers)
 Result:=(n='IO.SYS')or(n='MSDOS.SYS')or(n='IBMBIO.COM')or(n='IBMDOS.COM')
       or(n='DRBIOS.SYS')or(n='DRBDOS.SYS')or(n='WINBOOT.SYS')
       or(n='DRVSPACE.BIN')or(n='DBLSPACE.BIN');
 if Result then exit;
 //Any other file the boot sector names (as 11 characters, e.g. 'IO      SYS')
 if(Length(FDOSBootSector)<512)or(n='')or(Pos('.',n)=1)then exit;
 i:=Pos('.',n);
 if i>0 then
 begin
  nm :=Copy(n,1,i-1);
  ext:=Copy(n,i+1);
 end
 else nm:=n;
 if(Length(nm)>8)or(Length(ext)>3)then exit;
 raw:=PadRight(nm,8)+PadRight(ext,3);
 //Only look after the BIOS Parameter Block (which has the volume label in it)
 if FATType=diFAT32 then from:=$5A else from:=$3E;
 Result:=Pos(raw,Copy(FDOSBootSector,from+1,512-from))>0;
end;

{-------------------------------------------------------------------------------
Is this entry in the root one that sorting will not move?
-------------------------------------------------------------------------------}
function TDiscImage.IsDOSSystemEntry(dir,entry: Integer): Boolean;
begin
 Result:=False;
 if GetMajorFormatNumber<>diDOSPlus then exit;
 if(dir<0)or(dir>=Length(FDisc))then exit;
 if(entry<0)or(entry>=Length(FDisc[dir].Entries))then exit;
 if FDisc[dir].Parent<>-1 then exit;
 Result:=DOSBootFile(FDisc[dir].Entries[entry]);
end;

{-------------------------------------------------------------------------------
Sort the entries of every directory (how: 0=name, 1=date, 2=size). Directories
come before files. In the root, the system files (IO.SYS, MSDOS.SYS, IBMBIO.COM,
IBMDOS.COM, and anything with the System attribute) are kept first, in the
order they were, so that bootable discs still boot. The volume label stays
where it was. Only the directory entries move: no file data, nor the FAT, are
touched. Returns True if anything was changed.
-------------------------------------------------------------------------------}
function TDiscImage.SortDOSDirectories(how: Byte;descending: Boolean): Boolean;
var
 d      : Integer=0;
 e      : Integer=0;
 r      : Integer=0;
 j      : Integer=0;
 tmp    : TDirEntry;
 isroot : Boolean=False;
 changed: array of Boolean=nil;
 function Pinned(const A: TDirEntry): Boolean;
 begin
  Result:=(isroot)and(DOSBootFile(A));
 end;
 //Should A go before B?
 function Before(const A,B: TDirEntry): Boolean;
 var
  c     : Integer=0;
  pa,pb,
  da,db : Boolean;
 begin
  pa:=Pinned(A);
  pb:=Pinned(B);
  if pa<>pb then exit(pa);
  if pa then exit(False); //System files keep their order
  da:=A.DirRef>=0;
  db:=B.DirRef>=0;
  if da<>db then exit(da); //Directories first
  c:=0;
  case how of
   1: if A.TimeStamp<B.TimeStamp then c:=-1
      else if A.TimeStamp>B.TimeStamp then c:=1;
   3: if A.CreateTime<B.CreateTime then c:=-1
      else if A.CreateTime>B.CreateTime then c:=1;
   2: if not da then
       if A.Length<B.Length then c:=-1
       else if A.Length>B.Length then c:=1;
  end;
  if c=0 then c:=CompareText(A.Filename,B.Filename);
  if descending then c:=-c;
  Result:=c<0;
 end;
begin
 Result:=False;
 if GetMajorFormatNumber<>diDOSPlus then exit;
 //Make sure every directory has been read in
 d:=0;
 while d<Length(FDisc) do
 begin
  if Length(FDisc[d].Entries)>0 then
   for e:=0 to Length(FDisc[d].Entries)-1 do
   begin
    r:=FDisc[d].Entries[e].DirRef;
    if(r>=0)and(r<Length(FDisc))then
     if not FDisc[r].BeenRead then
      ReadDirectory(GetParent(d)+DirSep(0)+FDisc[d].Entries[e].Filename);
   end;
  inc(d);
 end;
 //Sort each one (a stable insertion sort, so equal entries keep their order)
 SetLength(changed,Length(FDisc));
 for d:=0 to Length(FDisc)-1 do
 begin
  changed[d]:=False;
  if FDisc[d].Deleted then continue;
  isroot:=FDisc[d].Parent=-1;
  if Length(FDisc[d].Entries)>1 then
   for e:=1 to Length(FDisc[d].Entries)-1 do
   begin
    tmp:=FDisc[d].Entries[e];
    j:=e-1;
    while(j>=0)and(Before(tmp,FDisc[d].Entries[j]))do
    begin
     FDisc[d].Entries[j+1]:=FDisc[d].Entries[j];
     dec(j);
    end;
    if j+1<>e then
    begin
     FDisc[d].Entries[j+1]:=tmp;
     changed[d]:=True;
    end;
   end;
 end;
 //Write back the directories that have changed
 for d:=0 to Length(FDisc)-1 do
  if changed[d] then
  begin
   UpdateDOSDirectory(GetParent(d));
   Result:=True;
  end;
end;

{-------------------------------------------------------------------------------
Number of DOS partitions found in the MBR (0 if the image is not partitioned)
-------------------------------------------------------------------------------}
function TDiscImage.DOSPartitionCount: Integer;
begin
 Result:=Length(FDOSPartList);
end;

{-------------------------------------------------------------------------------
Description of one of the DOS partitions found in the MBR
-------------------------------------------------------------------------------}
function TDiscImage.DOSPartitionDescription(index: Integer): String;
var
 primary: Integer=0;
 logical: Integer=0;
 i      : Integer=0;
 fat    : String='';
begin
 Result:='';
 if(index<0)or(index>=Length(FDOSPartList))then exit;
 //AmigaDOS partition (Rigid Disk Block)
 if FDOSPartList[index].Amiga then
 begin
  case FDOSPartList[index].PType of
   0: fat:='OFS';
   1: fat:='FFS';
   2: fat:='OFS international';
   3: fat:='FFS international';
   4: fat:='OFS directory cache';
   5: fat:='FFS directory cache';
   6: fat:='OFS long names';
   7: fat:='FFS long names';
  end;
  Result:=FDOSPartList[index].Name+': - AmigaDOS '+fat+', '
         +FormatFloat('0.0',FDOSPartList[index].Size/(1024*1024))+' MB';
  exit;
 end;
 //Count the primaries and logicals up to this one
 for i:=0 to index do
  if FDOSPartList[i].Logical then inc(logical) else inc(primary);
 if FDOSPartList[index].Logical then
  Result:='Logical drive '+IntToStr(logical)
 else
  Result:='Primary partition '+IntToStr(primary);
 case FDOSPartList[index].PType of
  $01               : fat:='FAT12';
  $04,$06,$0E       : fat:='FAT16';
  $0B,$0C           : fat:='FAT32';
 end;
 Result:=Result+' - '+fat+', '
        +FormatFloat('0.0',FDOSPartList[index].Size/(1024*1024))+' MB';
end;

{-------------------------------------------------------------------------------
Open a different DOS partition from the MBR, without reloading the image (any
changes made to the other partitions are kept)
-------------------------------------------------------------------------------}
function TDiscImage.SelectDOSPartition(index: Integer): Boolean;
var
 oldname: String='';
begin
 Result:=False;
 if(index<0)or(index>=Length(FDOSPartList))then exit;
 FDOSPartChoice:=index;
 //Re-ID-ing resets the image filename, so keep a copy
 oldname:=imagefilename;
 //Re-ID the image (this will now pick the chosen partition) and read it
 if IDImage then
 begin
  ReadImage;
  Result:=FDOSPartChoice=index;
 end;
 imagefilename:=oldname;
end;

{-------------------------------------------------------------------------------
Read the image again from the data in memory (keeping any changes), so that
everything shows as it is actually stored
-------------------------------------------------------------------------------}
function TDiscImage.ReloadFromData: Boolean;
var
 oldname: String='';
begin
 Result:=False;
 if Length(Fdata)=0 then exit;
 //Re-ID-ing resets the image filename, so keep a copy
 oldname:=imagefilename;
 if IDImage then
 begin
  ReadImage;
  Result:=True;
 end;
 imagefilename:=oldname;
end;

{-------------------------------------------------------------------------------
ID a DOS Partition, with header
-------------------------------------------------------------------------------}
function TDiscImage.IDDOSPartition(ctr: Cardinal): Boolean;
var
 ds : Word=0;
 rs : Word=0;
 md : Byte=0;
begin
 Result:=False;
 //Is there E9 or EB stored here
 if(ReadByte(ctr)=$E9)or(ReadByte(ctr)=$EB)then
 begin
  //Read in the block size
  ds:=Read16b(ctr+$B);
  //And the reserved sectors size
  rs:=Read16b(ctr+$E);
  //Media Descriptor Byte - should be repeated at the start of the FAT
  md:=ReadByte(ctr+$15);
  //Are they within range?
  if ds*rs<GetDataLength then
   //Is there a FAT partition at the location pointed to by above?
   //(the second entry, normally $FFF, is not always set: only the media
   //byte and the $FF after it are checked)
   if(ReadByte(ctr+(ds*rs)+1)=$FF)and(ReadByte(ctr+(ds*rs))=md)then
   begin
    //DOS Header location
    doshead:=ctr;
    Result:=ReadDOSHeader;
    //Mark as DOS Partition present, if the checks return OK
    FDOSPresent:=Result;
    if not Result then doshead:=0; //Reset the header location on failure
   end;
 end;
end;

{-------------------------------------------------------------------------------
Reads a DOS Plus partition
-------------------------------------------------------------------------------}
procedure TDiscImage.ReadDOSPartition;
var
 i      : Integer=0;
 d      : Integer=0;
 e      : Integer=0;
 lenctr : Cardinal=0;
 part   : Byte=0;
begin
 //Is this an ADFS disc with DOS Plus partition?
 if((GetMajorFormatNumber=diAcornADFS)and(FDOSPresent))
 or(GetMajorFormatNumber=diDOSPlus)then //Or a straight DOS Plus?
 begin
  if GetMajorFormatNumber=diDOSPlus then FPartitions[0].DirSep:='\';
  //ADFS Hybrid?
  if GetMajorFormatNumber=diAcornADFS then
  begin
   part:=1;
   //Set up the second partition
   SetLength(FPartitions,2);
   ResetPartition(FPartitions[1]);
   FPartitions[1].Format:=diDOSPlus<<4+1;//FAT12
   if FFormat AND $F<>$F then //Not for hard disc partitions
   begin
    doshead   :=FPartitions[0].TotalSize;
    //Set the DOS root parameters
    dosmap:=doshead;
    dosmap2:=doshead;
    dosroot_size:=$70*$20;
    //And cluster size
    cluster_size:=$100;
    dosalloc:=8;
    //FAT Size and type
    DOSFATSize:=1; //This is one less than the actual size
    NumFATs:=1;    //Number of FATs present
    FATType:=diFAT12;//FAT type
    FPartitions[1].TotalSize:=GetDataLength-FPartitions[0].TotalSize; //Partition size
    DOSBlocks:=FPartitions[1].TotalSize div cluster_size; //Number of blocks on disc
    Fdosroot:=doshead+((NumFATs*DOSFATSize)+1)*cluster_size; //Where the root is
   end;
   if FFormat AND $F=$F then //Hard disc partition - will have a DOS Header
   begin
    //doshead:=disc_size[0]; //Where the DOS header is
    //ReadDOSHeader; //Read the DOS Header
    FPartitions[1].TotalSize:=DOSBlocks*cluster_size;//Disc size in bytes
   end;
   i:=1;
  end;
  //Update the progress indicator
  UpdateProgress('Reading DOS Plus partition');
  //Read the volume title
  FPartitions[i].Name:='';
  //Volume name in the header for DOS Version 29
  if DOSVersion=$29 then
   if FATType=diFAT32 then FPartitions[i].Name:=ReadString(doshead+$47,-11)
   else FPartitions[i].Name:=ReadString(doshead+$2B,-11);
  //Remove the spaces
  RemoveSpaces(FPartitions[i].Name);
  //Add a new entry
  d:=Length(FDisc);
  SetLength(FDisc,d+1);
  //Start the chain by reading the root
  if FFormat=diAcornADFS<<4+$F then dosrootname:='C:' else dosrootname:='A:';
  FPartitions[d].RootName:=dosrootname;
  //Read the root
  FDisc[d]:=ReadDOSDirectory(dosrootname,Fdosroot,lenctr);
  FPartitions[d].RootRef:=d;
  //Now go through the root's entries and read them in
  repeat
   if Length(FDisc[d].Entries)>0 then
    for e:=0 to Length(FDisc[d].Entries)-1 do
     if FDisc[d].Entries[e].Filename<>'' then //Needs to have an actual name
      //If it is a directory, read that in
      if Pos('D',FDisc[d].Entries[e].Attributes)>0 then
      begin
       //Making room for it
       SetLength(FDisc,Length(FDisc)+1);
       //And now read it in
       if FScanSubDirs then
        FDisc[Length(FDisc)-1]:=ReadDOSDirectory(GetParent(d)
                                                +DirSep(part)
                                                +FDisc[d].Entries[e].Filename,
                                                FDisc[d].Entries[e].Sector,
                                                lenctr);
       FDisc[Length(FDisc)-1].Parent:=d;
       //Set the length of the directory
       FDisc[d].Entries[e].Length:=lenctr;
       //Reference to it
       FDisc[d].Entries[e].DirRef:=Length(FDisc)-1;
      end;
   inc(d);
  until d>=Length(FDisc);
  ReadDOSFSM;
  //Keep the boot sector, to see which files it loads
  FDOSBootSector:='';
  for i:=0 to 511 do FDOSBootSector:=FDOSBootSector+Chr(ReadByte(doshead+i));
 end;
end;

{-------------------------------------------------------------------------------
Reads a DOS Header. doshead must be set prior to calling this
-------------------------------------------------------------------------------}
function TDiscImage.ReadDOSHeader: Boolean;
var
 RootFrags      : TFragmentArray=nil;
 index          : Integer=0;
 RootDirSectors : Cardinal=0;
 DataSec        : Cardinal=0;
 ClusterCount   : Cardinal=0;
begin
 Result:=False;                                                     
 cluster_size:=Read16b(doshead+$B);      //Block/sector/cluster size
 if (cluster_size<>$0200)
 and(cluster_size<>$0400)
 and(cluster_size<>$0800)
 and(cluster_size<>$1000)then exit;      //Must be one of these values
 dosalloc    :=ReadByte(doshead+$D);     //Allocation unit in blocks
 if (dosalloc<>  1)
 and(dosalloc<>  2)
 and(dosalloc<>  4)
 and(dosalloc<>  8)
 and(dosalloc<> 16)
 and(dosalloc<> 32)
 and(dosalloc<> 64)
 and(dosalloc<>128)then exit; //Must be one of these values
 if dosalloc*cluster_size>32*1024 then exit; //Cannot be greater than 32K
 DOSResSecs  :=Read16b(doshead+$E);     //Reserved sectors
 if DOSResSecs=0 then exit; //Cannot be zero
 NumFATs     :=ReadByte(doshead+$10);    //Number of FATs
 if NumFATs=0 then exit; //Can't have zero FATs
 dosroot_size:=Read16b(doshead+$11)*$20; //Size of the root
 DOSBlocks   :=Read16b(doshead+$13);     //Total number of blocks
 if DOSBlocks=0 then DOSBlocks:=Read32b(doshead+$20);//if >65535 blocks
 if DOSBlocks=0 then exit; //Still zero? then fail
 DOSFATSize  :=Read16b(doshead+$16);     //FAT size in blocks
 if DOSFATSize=0 then DOSFATSize:=Read32b(doshead+$24);//FAT size in blocks
 if DOSFATSize=0 then exit; //Still zero? then fail
 //Determine the FAT type, as per Microsoft spec
 RootDirSectors:=(dosroot_size+(cluster_size-1))div cluster_size;
 DataSec:=DOSBlocks-(DOSResSecs+(NumFATs*DOSFATSize)+RootDirSectors);
 ClusterCount:=Floor(DataSec/dosalloc);
 if ClusterCount<4085 then FATType:=diFAT12
 else if ClusterCount<65525 then FATType:=diFAT16
 else FATType:=diFAT32;
 //Sanity checks now we know the FAT
 if(dosroot_size=0)and(FATType<>diFAT32)then exit; //Can't be zero, unless FAT32
 if(dosroot_size<>0)and(FATType=diFAT32)then exit; //But, must be zero if FAT32
 if FATType<>diFAT32 then
  if dosroot_size mod cluster_size<>0 then exit;//Must be a multiple
 if FATType=diFAT32 then
 begin
  if(Read16b(doshead+$13)<>0)          //This must be zero for FAT32
  or(Read32b(doshead+$20)=0)then exit; //This must be non-zero for FAT32
  if(Read16b(doshead+$16)<>0)          //This must be zero for FAT32
  or(Read32b(doshead+$24)=0)then exit; //This must be non-zero for FAT32
 end;
 //Read in the specific parts, dependant on FATType
 if(FATType=diFAT12)or(FATType=diFAT16)then
  DOSVersion  :=ReadByte(doshead+$26);    //DOS Version - $28 or $29 (or 0)
 if FATType=diFAT32 then
 begin
  doshead2    :=Read16b(doshead+$32)*cluster_size;//Location of the second DOS header
  DOSVersion  :=ReadByte(doshead+$42);    //DOS Version - $28 or $29 (or 0)
 end;
 //For version less than $29, the volume name will be in the root
 if DOSVersion<$29 then FDOSVolInRoot:=True; //But $29 can be both root and header
 //Where the FAT(s) is(are)
 dosmap:=doshead+(DOSResSecs*cluster_size);
 if NumFATs>1 then dosmap2:=dosmap+DOSFATSize*cluster_size else dosmap2:=dosmap;
 //Where the root is
 if(FATType=diFAT12)or(FATType=diFAT16)then
  Fdosroot:=doshead+((NumFATs*DOSFATSize)+DOSResSecs)*cluster_size;
 if FATType=diFAT32 then
 begin
  //Root is pointed to by location $2C (cluster number)
  Fdosroot:=Read32b(doshead+$2C);
  //Root size should then be worked out from the number of clusters used.
  RootFrags:=GetClusterChain(Fdosroot);
  dosroot_size:=00;
  if Length(RootFrags)>0 then
   for index:=0 to Length(RootFrags)-1 do
    inc(dosroot_size,RootFrags[index].Length);
 end;
 //Got this far? Then it must be a success
 Result:=True;
end;

{-------------------------------------------------------------------------------
Reads a DOS Plus Directory
-------------------------------------------------------------------------------}
function TDiscImage.ReadDOSDirectory(dirname: String;addr: Cardinal;
                                             var len: Cardinal): TDir;
var
 index  : Integer=0;
 entry  : Integer=0;
 side   : Integer=0;
 attr   : Byte=0;
 status : Byte=0;
 LFNInd : Byte=0;
 LFNEnd : Byte=0;
 C      : Char=' ';
 ext    : String='';
 volname: String='';
 buffer : TDIByteArray=nil;
 created: Boolean=False;
begin
 Result.Directory:='';
 //Setup the container
 ResetDir(Result);
 //Don't need the parent or self referrals
 if(RightStr(dirname,1)='.')or(RightStr(dirname,2)='..')then exit;
 //ADFS hybrid?
 if GetMajorFormatNumber=diAcornADFS then side:=1 else side:=0;
 //Directory name
 index:=Pos(DirSep(side),dirname);
 while Pos(DirSep(side),dirname,index+1)>index do
  index:=Pos(DirSep(side),dirname,index+1);
 if index>0 then
  Result.Directory:=Copy(dirname,index+1)
 else
  Result.Directory:=dirname;
 Result.Sector:=addr;
 //And set the partition flag to true
 Result.DOSPartition:=True;
 Result.Partition:=side;
 //Update the progress indicator
 UpdateProgress('Reading '+dirname);
 //First, read the data into a buffer
 if(dirname=dosrootname)and((FATType=diFAT12)or(FATType=diFAT16))then
 begin //This is the root, so the address will be a physical address
  SetLength(buffer,dosroot_size);
  ReadDiscData(addr,dosroot_size,side,0,buffer);
 end
 else //Otherwise it is the starting cluster
  buffer:=ReadDOSObject(addr);
 //Set the directory length
 len:=Length(buffer);
 //Start at the beginning
 index:=0;
 entry:=0;
 created:=False;
 //Get the status byte (first byte of the filename)
 status:=ReadByte(index*32,buffer);
 //Stop at the end of the list, or at the end of the directory if it is full
 //(a full directory has no terminating entry)
 while(status<>0)and(index*32<Length(buffer))do
 begin
  //Read the attribute byte
  attr:=ReadByte($B+index*32,buffer);
  //Is it the volume name?
 if(status<>$E5)and(attr<>$0F)and(attr AND$8=$8)then
 begin
  volname:=ReadString(index*32,-11,buffer);
  RemoveSpaces(volname);
   FDOSVolInRoot:=True;//Volume name is in the root flag
   //Remember where it is, so it can be written back in the same place
   if dirname=dosrootname then FDOSVolEntry:=index;
   //Has it already been set?
   if FPartitions[Length(FPartitions)-1].Name='' then
    FPartitions[Length(FPartitions)-1].Name:=volname;//If no, then set it
  end;
  //Long filename will have attr as $F.
  if(status<>$E5)and(status<>$00)and(attr=$F)then
  begin
   //Long entries always precede the short entry, and in reverse order
   if not created then SetLength(Result.Entries,Length(Result.Entries)+1);
   entry:=Length(Result.Entries)-1;
   if not created then ResetDirEntry(Result.Entries[entry]);
   //So we need a flag to indicate whether we have created the entry for it
   created:=True;
   //Extract each part of the filename
   LFNInd:=1;
   LFNEnd:=10;
   volname:='';
   //Part 1 is characters  1, 3, 5, 7, 9
   //Part 2 is characters 14,16,18,20,22,24
   //Part 3 is characters 28,30
   while LFNInd<31 do
   begin
    while LFNInd<LFNEnd do
    begin
     //$0000 terminates the filename and $FFFF pads the rest of the entry,
     //so neither of them is part of the name
     if(Read16b(LFNInd+index*32,buffer)<>$FFFF)
     and(Read16b(LFNInd+index*32,buffer)<>$0000)then
      volname:=volname+Chr(Read16b(LFNInd+index*32,buffer)); //Read the character in
     inc(LFNInd,2);
    end;
    //Next part
    if LFNEnd=25 then begin LFNEnd:=31;LFNInd:=28;end;
    if LFNEnd=10 then begin LFNEnd:=25;LFNInd:=14;end;
   end;
   //Add to the entry
   Result.Entries[entry].Filename:=volname+Result.Entries[entry].Filename;
  end;
  //Continue if valid filename, and not volume name
  if(status<>$E5)and(status<>$00)and(attr AND$8=0)then
  begin
   //Add a new entry
   if not created then SetLength(Result.Entries,Length(Result.Entries)+1);
   entry:=Length(Result.Entries)-1;
   //Reset it to defaults
   if not created then ResetDirEntry(Result.Entries[entry]);
   //Read in the details
   volname:=ReadString($00+index*32,-8,buffer); //Filename
   //Replace 0x05 with 0xE5
   if volname<>'' then
    if Ord(volname[1])=$05 then
     volname[1]:=Chr($E5);
   //Remove the trailing spaces
   RemoveSpaces(volname);
   //Read in the extension
   ext:=ReadString($08+index*32,-3,buffer); //Extension
   RemoveSpaces(ext);
   //And assign to the record
   Result.Entries[entry].ShortFilename:=BuildDOSFilename(volname,ext);
   //A long filename can not have a path (or ':' '*' '?' etc) in it. If it does,
   //it was written wrongly, so use the short name instead (RepairDOSNames
   //then writes the directory back without it)
   if Result.Entries[entry].Filename<>'' then
    if CleanDOSLongName(Result.Entries[entry].Filename)<>Result.Entries[entry].Filename then
    begin
     Result.Entries[entry].Filename:='';
     FDOSBadLFN:=True;
    end;
   //If we don't already have a long filename, then use the short one
   if Result.Entries[entry].Filename='' then
    Result.Entries[entry].Filename:=Result.Entries[entry].ShortFilename;
   //Read the rest of the attributes
   Result.Entries[entry].Timestamp:=ConvertDOSTimeDate(Read16b($16+index*32,buffer),
                                                       Read16b($18+index*32,buffer));//Time/date
   //Date created (only written by later versions of DOS - zero otherwise)
   if Read16b($10+index*32,buffer)<>0 then
    Result.Entries[entry].CreateTime:=ConvertDOSTimeDate(Read16b($0E+index*32,buffer),
                                                         Read16b($10+index*32,buffer));
   Result.Entries[entry].Attributes:=ConvertDOSAttributes(attr);//Attributes
   Result.Entries[entry].Sector   :=Read16b($1A+index*32,buffer); //Starting cluster
   Result.Entries[entry].Length   :=Read32b($1C+index*32,buffer); //Filelength
   Result.Entries[entry].DirRef   :=-1; //Directory Reference
   Result.Entries[entry].Parent   :=dirname; //Parent
   Result.Entries[entry].ShortFileType:=ext;
   Result.Entries[entry].FileType:=DOSExtToFileType(ext);
   Result.Entries[entry].Side    :=side;
   //If the filename is '.' or '..' then remove it
   if(Result.Entries[entry].Filename='.')
   or(Result.Entries[entry].Filename='..')then
    SetLength(Result.Entries,Length(Result.Entries)-1);
   //Reset the flag as we have finished with this entry
   created:=False;
  end;
  //Move onto the next entry
  inc(index);
  status:=ReadByte(index*32,buffer);
 end;
 Result.BeenRead:=True;
end;

{-------------------------------------------------------------------------------
Convert a file extension to a filetype string
-------------------------------------------------------------------------------}
function TDiscImage.DOSExtToFileType(ext: String): String;
var
 index : Integer=0;
begin
 index:=Low(DOSFileTypes);
 while(ext<>UpperCase(LeftStr(DOSFileTypes[index],3)))
   and(index<=High(DOSFileTypes))do inc(index);
 if ext=UpperCase(LeftStr(DOSFileTypes[index],3)) then
  Result:=Copy(DOSFileTypes[index],4)
 else
  Result:='';
end;

{-------------------------------------------------------------------------------
Convert time and date words to a time date value
-------------------------------------------------------------------------------}
function TDiscImage.ConvertDOSTimeDate(time,date: Word): TDateTime;
var
 year    : Word=0;
 month   : Byte=0;
 day     : Byte=0;
 hour    : Byte=0;
 minute  : Byte=0;
 second  : Byte=0;
begin
 //Decode into the separate components
 year  :=1980+(date>>9);
 month :=(date AND$1E0)>>5;
 day   :=date AND$1F;
 hour  :=(time>>$B)mod 24;
 minute:=((time AND$7E0)>>5)mod 60;
 second:=((time AND$1F)*2)mod 60;
 //Range check
 if(month=0)or(month>12)then month :=1;
 if(day=0)or(day>DaysInAMonth(year,month))then day:=1; //e.g. 29th Feb 2095
 //Encode
 if not TryEncodeDateTime(year,month,day,hour,minute,second,0,Result) then
  Result:=0;
end;

{-------------------------------------------------------------------------------
Convert time and date stamp to a time DOS word value
-------------------------------------------------------------------------------}
function TDiscImage.DOSTime(time: TDateTime): Word;
var
 year    : Word=0;
 month   : Word=0;
 day     : Word=0;
 hour    : Word=0;
 minute  : Word=0;
 second  : Word=0;
 ms      : Word=0;
begin
 DecodeDateTime(time,year,month,day,hour,minute,second,ms);
 Result:=(hour<<$B)OR(minute<<5)OR(second div 2);
end;

{-------------------------------------------------------------------------------
Convert time and date stamp to a date DOS word value
-------------------------------------------------------------------------------}
function TDiscImage.DOSDate(date: TDateTime): Word;
var
 year    : Word=0;
 month   : Word=0;
 day     : Word=0;
 hour    : Word=0;
 minute  : Word=0;
 second  : Word=0;
 ms      : Word=0;
begin
 DecodeDateTime(date,year,month,day,hour,minute,second,ms);
 Result:=((year-1980)<<9)OR(month<<5)OR day;
end;

{-------------------------------------------------------------------------------
Convert attribute byte to a string
-------------------------------------------------------------------------------}
function TDiscImage.ConvertDOSAttributes(attr: Byte): String;
begin
 Result:='';
 if attr AND $01=$01 then Result:=Result+'R'; //Read only
 if attr AND $02=$02 then Result:=Result+'H'; //Hidden
 if attr AND $04=$04 then Result:=Result+'S'; //System
 if attr AND $08=$08 then Result:=Result+'V'; //Volume label
 if attr AND $10=$10 then Result:=Result+'D'; //Directory
 if attr AND $20=$20 then Result:=Result+'A'; //Archive
end;

{-------------------------------------------------------------------------------
Convert attribute string to a byte
-------------------------------------------------------------------------------}
function TDiscImage.ConvertDOSAttributes(attr: String): Byte;
begin
 Result:=0;
 attr:=UpperCase(attr);
 if Pos('R',attr)>0 then Result:=Result OR $01; //Read only
 if Pos('H',attr)>0 then Result:=Result OR $02; //Hidden
 if Pos('S',attr)>0 then Result:=Result OR $04; //System
 if Pos('V',attr)>0 then Result:=Result OR $08; //Volume label
 if Pos('D',attr)>0 then Result:=Result OR $10; //Directory
 if Pos('A',attr)>0 then Result:=Result OR $20; //Archive
end;

{-------------------------------------------------------------------------------
Convert a cluster number to a disc offset
-------------------------------------------------------------------------------}
function TDiscImage.DOSClusterToOffset(cluster: Cardinal): Cardinal;
begin
 Result:=0;
 if(FATType=diFAT12)or(FATType=diFAT16)then
  Result:=((cluster-2)*cluster_size*dosalloc)+Fdosroot+dosroot_size;
 if FATType=diFAT32 then
  Result:=((cluster-2)*cluster_size*dosalloc)+dosmap2+DOSFATSize*dosalloc*cluster_size;
end;

{-------------------------------------------------------------------------------
Get the entry from the FAT for a given cluster number
-------------------------------------------------------------------------------}
function TDiscImage.GetClusterEntry(cluster: Cardinal): Cardinal;
var
 FAToffset: Cardinal=0;
begin
 Result:=$FFFFFFF7; //Bad cluster, by default
 if FATType=diFAT12 then
 begin
  //Get the offset into the FAT
  FAToffset:=(cluster*3)div 2;
  //Get the next cluster number
  if (cluster*3)mod 2=0 then
   Result:=Read16b(FAToffset+dosmap)AND$FFF
  else
   Result:=Read16b(FAToffset+dosmap)>>4;
 end;
 if FATType=diFAT16 then
 begin
  //Get the offset into the FAT
  FAToffset:=cluster*2;
  //Get the next cluster number
  Result:=Read16b(FAToffset+dosmap);
 end;
 if FATType=diFAT32 then
 begin
  //Get the offset into the FAT
  FAToffset:=cluster*4;
  //Get the next cluster number
  Result:=Read32b(FAToffset+dosmap);
 end;
end;

{-------------------------------------------------------------------------------
Set the entry from the FAT for a given cluster number
-------------------------------------------------------------------------------}
procedure TDiscImage.SetClusterEntry(cluster,entry: Cardinal);
var
 FAToffset : Cardinal=0;
 FATentry  : Cardinal=0;
begin
 if FATType=diFAT12 then
 begin
  //Make sure the entry is 12 bits
  entry:=entry AND $FFF;
  //Get the offset into the FAT
  FAToffset:=(cluster*3)div 2;
  //Get the current entry
  FATentry:=Read16b(FAToffset+dosmap);
  //Adjust to add our entry
  if (cluster*3)mod 2=0 then
   FATentry:=(FATentry AND$F000)OR entry
  else
   FATentry:=(FATentry AND$000F)OR(entry<<4);
  //Write it back
  Write16b(FATentry,FAToffset+dosmap);
  if dosmap<>dosmap2 then Write16b(FATentry,FAToffset+dosmap2);
 end;
 if FATType=diFAT16 then
 begin
  //Make sure the entry is 16 bits
  entry:=entry AND $FFFF;
  //Get the offset into the FAT
  FAToffset:=cluster*2;
  //Write the entry
  Write16b(entry,FAToffset+dosmap);
  if dosmap<>dosmap2 then Write16b(entry,FAToffset+dosmap2);
 end;
 if FATType=diFAT32 then
 begin
  //Make sure the entry is 32 bits
  entry:=entry AND $FFFFFFFF;
  //Get the offset into the FAT
  FAToffset:=cluster*4;
  //Get the next cluster number
  Write32b(entry,FAToffset+dosmap);
  if numFATs>1 then Write32b(entry,FAToffset+dosmap2);
 end;
end;

{-------------------------------------------------------------------------------
Determines if the given cluster number is valid
-------------------------------------------------------------------------------}
function TDiscImage.IsClusterValid(cluster: Cardinal): Boolean;
begin
 Result:=cluster>1;
 if FATType=diFAT12 then Result:=(Result)AND(cluster<     $FF0);
 if FATType=diFAT16 then Result:=(Result)AND(cluster<    $FFF0);
 if FATType=diFAT32 then Result:=(Result)AND(cluster<$FFFFFFF0);
end;

{-------------------------------------------------------------------------------
Get the cluster chain as an array of fragments
-------------------------------------------------------------------------------}
function TDiscImage.GetClusterChain(cluster:Cardinal;len:Cardinal=0):TFragmentArray;
var
 nolengiven: Boolean=False;
 lenctr    : Cardinal=0;
begin
 Result:=nil;
 SetLength(Result,0);
 if len=0 then nolengiven:=True else nolengiven:=False;
 //Go through the FAT, start at the starting cluster, and build the fragment array
 if IsClusterValid(cluster)then //Add the first sector, if valid
 begin
  SetLength(Result,1);
  Result[0].Offset:=cluster;
  if(cluster_size*dosalloc<len)or(nolengiven)then
   Result[0].Length:=cluster_size*dosalloc
  else
   Result[0].Length:=len;
 end;
 //If no length given, set the length counter to a dummy value, other than zero
 if nolengiven then lenctr:=1
 else lenctr:=len-Result[0].Length; //Otherwise set it to the total length
 while(IsClusterValid(cluster))and(lenctr>0)do //Continue while valid
 begin
  //Get the next entry
  cluster:=GetClusterEntry(cluster);
  //If valid, add a fragment
  if IsClusterValid(cluster) then
  begin
   SetLength(Result,Length(Result)+1);
   Result[Length(Result)-1].Offset:=cluster;
   if(cluster_size*dosalloc<lenctr)or(nolengiven)then
    Result[Length(Result)-1].Length:=cluster_size*dosalloc
   else
    Result[Length(Result)-1].Length:=lenctr;
   if not nolengiven then dec(lenctr,Result[Length(Result)-1].Length);
  end;
 end;
end;

{-------------------------------------------------------------------------------
Set the cluster chain given in the array of fragments
-------------------------------------------------------------------------------}
procedure TDiscImage.SetClusterChain(fragments: TFragmentArray);
var
 index: Integer=0;
begin
 if Length(fragments)>0 then
 begin
  //Update all but the last entry
  if Length(fragments)>1 then
   for index:=0 to Length(fragments)-2 do
   begin
    SetClusterEntry(fragments[index].Offset,fragments[index+1].Offset);
   end;
  //Now we can put the end of cluster chain marker in the last position
  SetClusterEntry(fragments[Length(fragments)-1].Offset,$FFFFFFFF);
 end;
end;

{-------------------------------------------------------------------------------
Extracts a file, filename contains complete path
-------------------------------------------------------------------------------}
function TDiscImage.ExtractDOSFile(filename: String;
                                             var buffer: TDIByteArray): Boolean;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
begin
 Result:=False;
 //if filename[Length(dosrootname)+1]='.' then filename[Length(dosrootname)+1]:='\';
 if FileExists(filename,dir,entry) then //Does the file actually exist?
 begin
  //Reset the buffer
  SetLength(buffer,0);
  //Read the file data
  buffer:=ReadDOSObject(FDisc[dir].Entries[entry].Sector,
                        FDisc[dir].Entries[entry].Length);
  //Return a result, +ve or -ve (a zero length file is fine, with no data)
  Result:=(Length(buffer)>0)or(FDisc[dir].Entries[entry].Length=0);
 end;
end;

{-------------------------------------------------------------------------------
Extracts an object, given starting cluster
-------------------------------------------------------------------------------}
function TDiscImage.ReadDOSObject(cluster:Cardinal;len:Cardinal=0):TDIByteArray;
var
 frag      : Cardinal=0;
 index     : Cardinal=0;
 ptr       : Cardinal=0;
 fragments : TFragmentArray=nil;
begin
 Result:=nil;
 //Reset the buffer
 SetLength(Result,0);
 //Read the chain of clusters into a fragment array
 fragments:=GetClusterChain(cluster,len);
 //Any fragments?
 if Length(fragments)>0 then
 begin
  //Go through each fragment
  for frag:=0 to Length(fragments)-1 do
  begin
   //Make a note of the current position in the buffer
   ptr:=Length(Result);
   //Then extend it
   SetLength(Result,Length(Result)+fragments[frag].Length);
   //Copy the data for this cluster across
   if fragments[frag].Length>0 then //Ensure that there is data there
    for index:=0 to fragments[frag].Length-1 do
     Result[ptr+index]:=ReadByte(DOSClusterToOffset(fragments[frag].Offset)+index);
  end;
 end;
end;

{-------------------------------------------------------------------------------
Reads the free space map for a DOS Plus image
-------------------------------------------------------------------------------}
procedure TDiscImage.ReadDOSFSM;
var
 fragments: TFragmentArray=nil;
 part     : Byte=0;
 tracks   : Cardinal=0;
 entry    : Cardinal=0;
 index    : Cardinal=0;
 t        : Cardinal=0;
 s        : Cardinal=0;
const spt = 9;
begin
 //Get all the used sectors
 fragments:=DOSGetFreeSectors(True);
 //Initialise the variables
 if GetMajorFormatNumber=diDOSPlus then
 begin
  SetLength(free_space_map,1);
  part:=0;
 end;
 if GetMajorFormatNumber=diAcornADFS then //Hybrids - DOS will take up the second 'side'
 begin
  SetLength(free_space_map,2);
  part:=1;
 end;
 //Initialise the free space
 FPartitions[part].FreeSpace:=FPartitions[part].TotalSize;
 //Set up the array
 tracks:=Ceil((FPartitions[part].TotalSize div cluster_size)/spt);
 SetLength(free_space_map[part],tracks);
 for entry:=0 to Length(free_space_map[part])-1 do //Sectors per track
 begin
  SetLength(free_space_map[part,entry],spt);
  for index:=0 to spt-1 do free_space_map[part,entry,index]:=$00;
 end;
 //If there are any used spaces, add them to the FSM
 if Length(fragments)>0 then
  for index:=0 to Length(fragments)-1 do
  begin
   for entry:=0 to (fragments[index].Length div cluster_size)-1 do
   begin
    //Get the track and sector
    t:=(((fragments[index].Offset-doshead)div cluster_size)+entry)div spt;
    s:=(((fragments[index].Offset-doshead)div cluster_size)+entry)mod spt;
    if t<Length(free_space_map[part]) then //Make sure it is within range
     if s<Length(free_space_map[part,t]) then
     begin
      free_space_map[part,t,s]:=$FF-fragments[index].Zone;
      dec(FPartitions[part].FreeSpace,cluster_size); //Decrease the free space
     end;
   end;
  end;
end;

{-------------------------------------------------------------------------------
Get an array of all the free sectors (or used, if set to True)
-------------------------------------------------------------------------------}
function TDiscImage.DOSGetFreeSectors(used: Boolean=False): TFragmentArray;
var
 LFATSize : Cardinal=0;
 cluster  : Cardinal=0;
 entry    : Cardinal=0;
 index    : Cardinal=0;
begin
 Result:=nil;
 //Actual FAT Size
 LFATSize:=DOSBlocks div dosalloc;
 if FATType=diFAT12 then LFATSize:=((LFATSize*3)+1)div 2;//12 bits per cluster
 if FATType=diFAT16 then LFATSize:=(LFATSize+1)*2;       //16 bits per cluster
 //Add the system areas, if used is requested
 if used then
 begin
  SetLength(Result,Length(Result)+1);
  Result[Length(Result)-1].Offset:=doshead;
  Result[Length(Result)-1].Length:=(Fdosroot+dosroot_size)-doshead;
  Result[Length(Result)-1].Zone  :=$01; //Marker for system area
 end;
 //Add the rest of the FAT
 for cluster:=2 to DOSBlocks div dosalloc do
 begin
  entry:=GetClusterEntry(cluster); //Get the entry for this cluster number
  //Add a used fragment
  if(used)and(entry<>0)then
  begin
   SetLength(Result,Length(Result)+1);
   Result[Length(Result)-1].Offset:=DOSClusterToOffset(cluster);
   Result[Length(Result)-1].Length:=cluster_size*dosalloc;
   Result[Length(Result)-1].Zone  :=$00;
  end;
  //Add a free fragment
  if(not used)and(entry=0)then
  begin
   SetLength(Result,Length(Result)+1);
   Result[Length(Result)-1].Offset:=DOSClusterToOffset(cluster);
   Result[Length(Result)-1].Length:=cluster_size*dosalloc;
   Result[Length(Result)-1].Zone  :=$00;
  end;
 end;
 //Now compact the array by joining adjacent sectors
 if Length(Result)>1 then
 begin
  index:=Length(Result);
  while index>0 do
  begin
   dec(index);
   //Is the one below it adjacent?
   if Length(Result)>2 then
    if(Result[index].Offset=Result[index-1].Offset+Result[index-1].Length)
    and(Result[index].Zone=Result[index-1].Zone)then
    begin
     //Then join them
     inc(Result[index-1].Length,Result[index].Length);
     //Move the ones above down
     if index<Length(Result)-1 then
      for entry:=index to Length(Result)-2 do
       Result[entry]:=Result[entry+1];
     //And let the last one drop off
     SetLength(Result,Length(Result)-1);
    end;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Rename a DOS file
-------------------------------------------------------------------------------}
function TDiscImage.RenameDOSFile(oldname:String;var newname: String): Integer;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
 ptr   : Cardinal=0;
 ext   : String='';
 side  : Byte=0;
begin
 //ADFS hybrid?
 if GetMajorFormatNumber=diAcornADFS then side:=1 else side:=0;
 Result:=-2; //Original file does not exist
 //Validate the filename
 newname:=ValidateDOSFilename(newname);
 if FileExists(oldname,dir,entry) then
 begin
  Result:=-3; //New filename already exists
  //Check that the proposed new name does not exist
  if(not FileExists(GetParent(dir)+DirSep(side)+newname,ptr))
  // or the user is just changing case
  or(LowerCase(GetParent(dir)+DirSep(side)+newname)=LowerCase(oldname))then
  begin
   Result:=-1; //Unknown error
   //Change the name (it has been validated to 8.3, so is also the short name)
   FDisc[dir].Entries[entry].Filename:=newname;
   FDisc[dir].Entries[entry].ShortFilename:=newname;
   //And extension
   if Pos('.',newname)>0 then
   begin
    ext:=newname;
    while Pos('.',ext)>0 do ext:=Copy(ext,Pos('.',ext)+1);
   end
    else ext:='';
   FDisc[dir].Entries[entry].ShortFiletype:=ext;
   FDisc[dir].Entries[entry].FileType:=DOSExtToFileType(ext);
   //Update the directory
   UpdateDOSDirectory(GetParent(dir));
   //Return the entry
   Result:=entry;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Validate a DOS filename
-------------------------------------------------------------------------------}
function TDiscImage.ValidateDOSFilename(filename: String;long: Boolean=False): String;
var
 fn     : String='';
 fn2    : String='';
 ext    : String='';
 ext2   : String='';
 index  : Integer=0;
const
 illegal = ' "*+,./:;<=>?[\]|';//As per MS FAT32 Specification
 longillegal = ' "*./:<>?\|';  //As per MS FAT32 Specification
begin
 if FFormat=diDOSPlus then long:=False;//Override this for Master 512
 if FDOSUseSFN        then long:=False;//Use Short FileNames is set
 fn:=filename;
 Result:='';
 //Extract the extension
 if Pos('.',fn)>0 then
 begin
  ext:=fn;
  while Pos('.',ext)>0 do ext:=Copy(ext,Pos('.',ext)+1);
 end
  else ext:='';
 //Remove the extension from the filename
 if ext<>'' then fn:=LeftStr(fn,Length(fn)-(Length(ext)+1));
 //Validate the length (or, rather, truncate them)
 if long then //Long filename
 begin
  fn:=LeftStr(fn,255);
  ext:=LeftStr(ext,255);
  if Length(BuildDOSFilename(fn,ext))>255 then fn:=LeftStr(fn,254-Length(ext));
 end
 else
 begin
  fn:=LeftStr(fn,8);
  ext:=LeftStr(ext,3);
 end;
 //Remove any trailing spaces
 RemoveSpaces(fn);
 RemoveSpaces(ext);
 //Now we can validate both
 fn2:='';
 if Length(fn)>0 then
  for index:=1 to Length(fn) do
  begin
   if(Pos(fn[index],illegal)=0)and(not long)then fn2:=fn2+fn[index];
   if(Pos(fn[index],longillegal)=0)and(long)then fn2:=fn2+fn[index];
  end;
 //Convert to uppercase
 if not long then fn2:=UpperCase(fn2);
 //And the extension
 ext2:='';
 if Length(ext)>0 then
  for index:=1 to Length(ext) do
  begin
   if(Pos(ext[index],illegal)=0)and(not long)then ext2:=ext2+ext[index];
   if(Pos(ext[index],longillegal)=0)and(long)then ext2:=ext2+ext[index];
  end;
 if not long then ext2:=UpperCase(ext2);
 //Return a validated filename
 Result:=BuildDOSFilename(fn2,ext2);
end;

{-------------------------------------------------------------------------------
Update the contents of a directory
-------------------------------------------------------------------------------}
procedure TDiscImage.UpdateDOSDirectory(dirname: String);
var
 dir       : Cardinal=0;
 entry     : Cardinal=0;
 addr      : Cardinal=0;
 ptr       : Cardinal=0;
 dirlenst  : Cardinal=0;
 dirlen    : Cardinal=0;
 index     : Integer=0;
 partindex : Integer=0;
 chrindex  : Integer=0;
 numentries: Integer=0;
 isroot    : Boolean=False;
 temp      : String='';
 SFN       : String='';
 buffer    : TDIByteArray=nil;
 side      : Byte=0;
 chsum     : Byte=0;
 fragments : TFragmentArray=nil;
 parts     : array of String=nil;
 writevol  : Boolean=False;
 volname   : String='';
const
 chrpos: array[1..13] of Byte=($01,$03,$05,$07,$09,$0E,$10,$12,$14,$16,$18,$1C,$1E);
 procedure WriteVolumeEntry;
 var
  i: Integer=0;
 begin
  //Clear the entry
  for i:=0 to $1F do WriteByte($00,i+ptr*$20,buffer);
  //Write the volume name
  WriteString(volname,ptr*$20,11,32,buffer);
  //And the attribute for it
  WriteByte($08,$B+ptr*$20,buffer);
  //Update the date/time stamps
  Write16b(DOSTime(Now),$16+ptr*$20,buffer);
  Write16b(DOSDate(Now),$18+ptr*$20,buffer);
  //Next entry
  inc(ptr);
  writevol:=False;
 end;
 procedure AdjustDirLength(entries: Integer);
 begin
  inc(numentries,entries);
  //Work out what it should be
  dirlen:=numentries*$20; //An extra one for the terminator
  dirlen:=((dirlen+(cluster_size*dosalloc))div(cluster_size*dosalloc))
         *(cluster_size*dosalloc);
  //Then adjust the length, if required
  if Length(buffer)<>dirlen then SetLength(buffer,dirlen);
 end;
begin
 if(FileExists(dirname,dir,entry))or(dirname=dosrootname)then
 begin
  isroot:=False;
  numentries:=1; //The terminator entry
  //Get the directory reference and the address of the directory data
  if dirname=dosrootname then //Root?
  begin
   dir:=0;
   //Get the directory reference of the root
   if Length(FDisc)>0 then
    for index:=0 to Length(FDisc)-1 do
     if FDisc[index].Directory=dosrootname then dir:=index;
   addr:=Fdosroot;
   isroot:=True;
  end
  else //Not root
  begin
   if dir<Length(FDisc) then
    if entry<Length(FDisc[dir].Entries) then
    begin
     addr:=FDisc[dir].Entries[entry].Sector;
     dir:=FDisc[dir].Entries[entry].DirRef;
    end
    else //Must be the root (as 'A:' or 'C:')
    begin
     addr:=Fdosroot;
     isroot:=True;
     dir:=0;
    end;
  end;
  ptr:=0;
  //Write the volume title
  if(isroot)and(FATType<>diFAT32)then
  begin
   //Get the volume name...but for which partition?
   if(dir>0)and(Length(FPartitions)>1)then
    side:=1  //ADFS/DOS Hybrid
   else
    side:=0; //DOS only partition
   temp:=FPartitions[side].Name;
   //Read the directory into a temporary buffer
   SetLength(buffer,dosroot_size);
   ReadDiscData(addr,dosroot_size,side,0,buffer);
   //If the volume name is not blank, and is stored here, write it back in
   //the same position it was read from. Bootable discs need IO.SYS and
   //MSDOS.SYS (or IBMBIO.COM and IBMDOS.COM) to be the first two entries in
   //the root, so it must not be moved to the top.
   volname:=temp;
   writevol:=(volname<>'')and(FDOSVolInRoot);
  end
  else buffer:=ReadDOSObject(addr);
  //Extend or contract the buffer, if necessary
  if(not isroot)or(FATType=diFAT32)then
  begin
   //Make a note of the starting length (before any long filename entries)
   dirlenst:=Length(buffer);
   AdjustDirLength(Length(FDisc[dir].Entries));
   //Skip the first two entries, unless it is root
   if not isroot then ptr:=2;//First two entries are '.' and '..'
  end;
  //We'll only continue if there are any entries
  if Length(FDisc[dir].Entries)>0 then
  begin
   //Go through each entry in the array
   for index:=0 to Length(FDisc[dir].Entries)-1 do
   begin
    //Write the volume name here, if this is where it was
    if(writevol)and(FDOSVolEntry>=0)and(ptr>=FDOSVolEntry)then WriteVolumeEntry;
    //Short Filename - keep the one it already has, so that entries that have
    //not been changed are written back as they were, unless another entry in
    //this directory has the same one
    temp:=FDisc[dir].Entries[index].ShortFilename;
    if temp<>'' then
     for partindex:=0 to Length(FDisc[dir].Entries)-1 do
      if(partindex<>index)
      and(UpperCase(FDisc[dir].Entries[partindex].ShortFilename)=UpperCase(temp))then
       temp:='';
    if temp='' then
     temp:=DOSShortFilename(dirname,
                            FDisc[dir].Entries[index].Filename,
                            FDisc[dir].Entries[index].ShortFilename);
    //Remove the extension
    if Pos('.',temp)>1 then temp:=LeftStr(temp,Pos('.',temp)-1);
    //Change the first character, if 0xE5
    if Ord(temp[1])=$E5 then temp[1]:=Chr($05);
    //Compute the checksum
    chsum:=0;
    //Make sure that the string to compute the sum is 11 characters long
    SFN:=PadRight(temp,8)+PadRight(FDisc[dir].Entries[index].ShortFileType,3);
    //This is as per Microsoft spec, in the FAT32 specification White Paper
    for partindex:=1 to 11 do
     if chsum AND 1=1 then
      chsum:=$80+(chsum>>1)+Ord(SFN[partindex])
     else
      chsum:=(chsum>>1)+Ord(SFN[partindex]);
    //Long filename
    //(with 'no long filenames' set, new and renamed entries are given their
    //short name, so only long names that are already on the disc are kept)
    if FDisc[dir].Entries[index].Filename<>FDisc[dir].Entries[index].ShortFilename then
    begin
     //Set up the array for the various parts of the filename
     SetLength(parts,Ceil(Length(FDisc[dir].Entries[index].Filename)/13));
     //Now split the filename into parts of 13 characters or less
     for partindex:=0 to Length(parts)-1 do
      parts[partindex]:=Copy(FDisc[dir].Entries[index].Filename,
                             (partindex*13)+1,13);
     //Extend the directory size to accomodate the extra entries
     if(not isroot)or(FATType=diFAT32)then AdjustDirLength(Length(parts));
     //Now add an entry for each one
     for partindex:=Length(parts)-1 downto 0 do
     begin
      //Status byte - in this case a counter
      if partindex=Length(parts)-1 then
       WriteByte($41+partindex,$00+ptr*$20,buffer) //bit 6 is the end of chain marker
      else
       WriteByte(partindex+1,$00+ptr*$20,buffer);
      //Attribute - to indicate an LFN
      WriteByte($0F,$0B+ptr*$20,buffer);
      //Write the characters
      for chrindex:=1 to 13 do
      begin
       if Length(parts[partindex])>=chrindex then //Each character
        Write16b(Ord(parts[partindex][chrindex]),chrpos[chrindex]+ptr*$20,buffer);
       if Length(parts[partindex])+1=chrindex then //Zero terminator
        Write16b($0000,chrpos[chrindex]+ptr*$20,buffer);
       if Length(parts[partindex])+1<chrindex then //FFFF as no more characters
        Write16b($FFFF,chrpos[chrindex]+ptr*$20,buffer);
      end;
      //zeros at 1A/1B
      Write16b($0000,$1A+ptr*$20,buffer);
      //Checksum at 0D
      WriteByte(chsum,$0D+ptr*$20,buffer);
      //Next entry
      inc(ptr);
     end;
    end;
    //Write the short filename
    WriteString(temp,ptr*$20,8,32,buffer);
    //Extension
    WriteString(FDisc[dir].Entries[index].ShortFileType,$08+ptr*$20,3,32,buffer);
    //Attributes
    WriteByte(ConvertDOSAttributes(FDisc[dir].Entries[index].Attributes),
                                   $0B+ptr*$20,buffer);
    //Date created (left as zero if it is not known, as DOS 3 has it)
    WriteByte(0,$0C+ptr*$20,buffer);
    WriteByte(0,$0D+ptr*$20,buffer);
    if FDisc[dir].Entries[index].CreateTime>0 then
    begin
     Write16b(DOSTime(FDisc[dir].Entries[index].CreateTime),$0E+ptr*$20,buffer);
     Write16b(DOSDate(FDisc[dir].Entries[index].CreateTime),$10+ptr*$20,buffer);
    end
    else
    begin
     Write16b(0,$0E+ptr*$20,buffer);
     Write16b(0,$10+ptr*$20,buffer);
    end;
    Write16b(0,$12+ptr*$20,buffer); //Last access date
    //Update time and date
    Write16b(DOSTime(FDisc[dir].Entries[index].Timestamp),$16+ptr*$20,buffer);
    Write16b(DOSDate(FDisc[dir].Entries[index].Timestamp),$18+ptr*$20,buffer);
    //Starting cluster
    Write16b(FDisc[dir].Entries[index].Sector,$1A+ptr*$20,buffer);
    //File length
    if FDisc[dir].Entries[index].DirRef<>-1 then
     Write32b(0,$1C+ptr*$20,buffer) //Directory - length is zero
    else
     Write32b(FDisc[dir].Entries[index].Length,$1C+ptr*$20,buffer);
    //Next entry in the directory
    inc(ptr);
   end;
  end;
  //Volume name not written yet? Then it goes at the end
  if writevol then WriteVolumeEntry;
  //Clear the end of the list (and mark the end of list with a zero)
  for index:=ptr*$20 to Length(buffer)-1 do
   WriteByte($00,index,buffer);
  //Write the buffer back, extending where required
  if(not isroot)or(FATType=diFAT32)then
  begin
   //Get the current cluster chain
   fragments:=GetClusterChain(addr);
   if dirlenst<>Length(buffer) then //Size has changed
   begin
    //Extending? Add some clusters
    if dirlenst<Length(buffer) then
     AllocateDOSClusters(Length(buffer),fragments);
    //Contracting? Remove some clusters
    if dirlenst>Length(buffer) then
     DeAllocateDOSClusters(Length(buffer),fragments);
   end;
   //Write the data
   WriteDOSObject(buffer,fragments);
  end;
  //Write the root - this does not get extended
  if(isroot)and(FATType<>diFAT32)then WriteDiscData(addr,side,buffer,Length(buffer));
  //Refresh the free space map
  ReadDOSFSM;
 end;
end;

{-------------------------------------------------------------------------------
Allocate fragments and append to the given cluster chain
-------------------------------------------------------------------------------}
procedure TDiscImage.AllocateDOSClusters(len: Cardinal;
                                                 var fragments: TFragmentArray);
var
 lenctr   : Integer=0;
 index    : Integer=0;
 found    : Boolean=False;
 original : TFragmentArray=nil;
begin
 //Set up the length counter
 lenctr:=len;
 //Ready to copy the original fragment array
 SetLength(original,Length(fragments));
 //Remove the current clusters, if any, from the length
 if Length(fragments)>0 then
  for index:=0 to Length(fragments)-1 do
  begin
   //We'll remove it in cluster sizes, as the increase could fit in the final cluster
   dec(lenctr,cluster_size*dosalloc);
   //Copy the fragment across
   original[index]:=fragments[index];
  end;
 //Go through each cluster
 index:=1;
 //If still have some data left to allocate, then allocate some clusters
 while lenctr>0 do
 begin
  found:=False;
  while(index<=DOSBlocks div dosalloc)and(not found)do
  begin
   //Next cluster
   inc(index);
   //Is the cluster free?
   if GetClusterEntry(index)=$00 then
   begin
    //Add a new fragment to the array
    SetLength(fragments,Length(fragments)+1);
    fragments[Length(fragments)-1].Offset:=index;
    fragments[Length(fragments)-1].Length:=cluster_size*dosalloc;
    //Reduce the length counter
    dec(lenctr,fragments[Length(fragments)-1].Length);
    //And mark our found flag to true
    found:=True;
   end;
  end;
  //If nothing was found then we need to stop the search and revert the array
  if not found then
  begin
   //Set the length counter to zero to stop the search
   lenctr:=0;
   //Reduce the given array to the orignal length
   SetLength(fragments,Length(original));
  end;
 end;
 //Update the FSM, if need be
 if Length(fragments)>Length(original) then SetClusterChain(fragments);
end;

{-------------------------------------------------------------------------------
DeAllocate fragments and remove from the given cluster chain
-------------------------------------------------------------------------------}
procedure TDiscImage.DeAllocateDOSClusters(len: Cardinal;
                                                 var fragments: TFragmentArray);
var
 lenctr : Integer=0;
 index  : Integer=0;
begin
 //Get a length counter of the existing fragments
 if Length(fragments)>0 then
  for index:=0 to Length(fragments)-1 do
   inc(lenctr,cluster_size*dosalloc);//In cluster sizes
 //Continue if the specified length is shorter
 if len<lenctr then
 begin
  //Blank off all the cluster entries for the entire original chain
  for index:=0 to Length(fragments)-1 do
   SetClusterEntry(fragments[index].Offset,$00);
  //Remove the redundant fragments off the end of the array
  while(lenctr>len)and(Length(fragments)>0)do
  begin
   //Reduce the length counter
   dec(lenctr,cluster_size*dosalloc);
   //Remove the last entry in the array
   if Length(fragments)>0 then
    SetLength(fragments,Length(fragments)-1);
  end;
  //Reset the chain
  SetClusterChain(fragments);
 end;
end;

{-------------------------------------------------------------------------------
Write a DOS object
-------------------------------------------------------------------------------}
function TDiscImage.WriteDOSObject(buffer: TDIByteArray;
                                             fragments:TFragmentArray):Boolean;
var
 lenctr : Integer=0;
 frag   : Integer=0;
 index  : Integer=0;
begin
 Result:=False;
 //Any fragments?
 if Length(fragments)>0 then
 begin
  lenctr:=0;
  //Go through each cluster
  for frag:=0 to Length(fragments)-1 do
  begin
   //Copy the data for this cluster across
   if fragments[frag].Length>0 then
    for index:=0 to fragments[frag].Length-1 do
     if lenctr+index<Length(buffer) then
      WriteByte(buffer[lenctr+index],
                DOSClusterToOffset(fragments[frag].Offset)+index);
   //Add the length to our pointer
   inc(lenctr,fragments[frag].Length);
  end;
  //Set a positive result
  Result:=True;
 end;
end;

{-------------------------------------------------------------------------------
Write a DOS file
-------------------------------------------------------------------------------}
function TDiscImage.WriteDOSFile(var file_details: TDirEntry;
                                            var buffer: TDIByteArray):Integer;
var
 dir       : Cardinal=0;
 entry     : Cardinal=0;
 pdir      : Cardinal=0;
 partition : Cardinal=0;
 index     : Integer=0;
 fragments : TFragmentArray=nil;
 space     : Boolean=False;
begin
 //ADFS hybrid?
 if GetMajorFormatNumber=diAcornADFS then partition:=1 else partition:=0;
 SetLength(fragments,0);
 //A name never has a path in it
 file_details.Filename:=CleanDOSLongName(file_details.Filename);
 if file_details.Filename='' then
 begin
  file_details.Filename:=CleanDOSLongName(file_details.ShortFilename);
  if file_details.Filename='' then file_details.Filename:='NEWFILE';
  file_details.ShortFilename:='';
 end;
 //Start with a negative result
 Result:=-3;//File already exists
 //Fill out the rest of the attributes
 if file_details.ShortFilename='' then //If a long filename, then get a short version
  file_details.ShortFilename:=DOSShortFilename(file_details.Parent,file_details.Filename);
 //If the long is the same as the short, ensure the case matches
 if(UpperCase(file_details.Filename)=file_details.ShortFilename)or(FDOSUseSFN)then
  file_details.Filename:=file_details.ShortFilename;
 //Move the extension to the short filetype
 if file_details.ShortFileType='' then
  if Pos('.',file_details.ShortFilename)>0 then
  begin
   index:=Length(file_details.ShortFilename);
   while file_details.ShortFilename[index]<>'.' do dec(index);
   file_details.ShortFileType:=Copy(file_details.ShortFilename,index+1);
  end;
 //Validate the proposed filename (ADFS rules the same as AFS)
 if(file_details.Filename<>dosrootname)
 and((GetMajorFormatNumber=diAcornADFS)or(FFormat=diDOSPlus))then //ADFS partition or DOS Plus
  file_details.Filename:=ValidateDOSFilename(file_details.Filename);
 //First make sure it doesn't exist already
 if not FileExists(file_details.Parent+DirSep(partition)+file_details.Filename,pdir,entry)then
  //Get the directory where we are adding it to, and make sure it exists
  if FileExists(file_details.Parent,pdir,entry) then
  begin
   Result:=-2; //Image full
   file_details.Sector:=0;
   //Where we are inserting this into
   if file_details.Parent=dosrootname then
   begin
    dir:=0;
    //Get the directory reference of the root
    if Length(FDisc)>0 then
     for index:=0 to Length(FDisc)-1 do
      if FDisc[index].Directory=dosrootname then dir:=index;
    partition:=FDisc[dir].Partition;
   end;
   //Somewhere else
   if file_details.Parent<>dosrootname then
   begin
    dir:=FDisc[pdir].Entries[entry].DirRef;
    partition:=FDisc[pdir].Partition;
   end;
   //Set the length
   file_details.Length:=Length(buffer);
   //Will if fit on the disc?
   if(FPartitions[partition].FreeSpace>file_details.Length)
   or(file_details.Length=0)then
   begin
    Result:=-7; //Map (directory) full
    //Is there enough space in the directory?
    space:=True;
    if file_details.Parent=dosrootname then
     space:=Length(FDisc[dir].Entries)<dosroot_size div$20;
    if space then
    begin
     Result:=-5;//Unknown error
     //A zero length file has no clusters, just a directory entry
     if(file_details.Length=0)and(Pos('D',file_details.Attributes)=0)then
     begin
      file_details.Sector:=0;
      file_details.DirRef:=-1;
      if file_details.TimeStamp=0 then file_details.TimeStamp:=Now;
      if file_details.CreateTime=0 then file_details.CreateTime:=Now;
      Result:=InsertDOSEntry(dir,file_details);
      ReadDOSFSM;
      exit;
     end;
     //Allocate some space
     AllocateDOSClusters(file_details.Length,fragments);
     //Did it allocate anything?
     if Length(fragments)>0 then
     begin
      file_details.Sector:=fragments[0].Offset;
      //Is the file actually a directory?
      if Pos('D',file_details.Attributes)>0 then
      begin
       //Increase the number of directories by one
       SetLength(FDisc,Length(FDisc)+1);
       //Then assign DirRef
       file_details.DirRef:=Length(FDisc)-1;
       //Assign the directory properties
       FDisc[Length(FDisc)-1].Directory:=file_details.Filename;
       FDisc[Length(FDisc)-1].Title    :=file_details.Filename;
       FDisc[Length(FDisc)-1].Parent   :=dir;
       FDisc[Length(FDisc)-1].Sector   :=file_details.Sector;
       SetLength(FDisc[Length(FDisc)-1].Entries,0);
       //It is new, so there is nothing more to read in (otherwise it would be
       //read again later, losing track of anything created inside it)
       FDisc[Length(FDisc)-1].BeenRead    :=True;
       FDisc[Length(FDisc)-1].DOSPartition:=True;
       FDisc[Length(FDisc)-1].Partition   :=FDisc[dir].Partition;
       FDisc[Length(FDisc)-1].Length      :=Length(buffer);
       //Update the 'self' location, if not the root
       if file_details.Filename<>dosrootname then
        Write16b(file_details.Sector,$1A,buffer);
      end
      else //Mark as not a directory
       file_details.DirRef:=-1;
      //Set the date, unless it already has one (e.g. copied from another image)
      if file_details.TimeStamp=0 then file_details.TimeStamp:=Now;
      if file_details.CreateTime=0 then file_details.CreateTime:=Now;
      //Write the data to the image
      if WriteDOSObject(buffer,fragments) then
      begin
       //Insert it into the directory
       Result:=InsertDOSEntry(dir,file_details);
       //And refresh the free space map
       ReadDOSFSM;
      end;
     end;
    end;
   end;
  end;
end;

{-------------------------------------------------------------------------------
Insert a file into a directory
-------------------------------------------------------------------------------}
function TDiscImage.InsertDOSEntry(dir: Cardinal;direntry: TDirEntry): Integer;
begin
 Result:=Length(FDisc[dir].Entries);
 SetLength(FDisc[dir].Entries,Result+1);
 FDisc[dir].Entries[Result]:=direntry;
 //Update the parent
 UpdateDOSDirectory(direntry.Parent);
end;

{-------------------------------------------------------------------------------
Create a DOS directory
-------------------------------------------------------------------------------}
function TDiscImage.CreateDOSDirectory(dirname,parent,attributes: String): Integer;
var
 buffer : TDIByteArray=nil;
 ptr    : Cardinal=0;
 dir    : Cardinal=0;
 entry  : Cardinal=0;
 ok     : Boolean=False;
 NewFile: TDirEntry=();
 side   : Byte=0;
begin
 ResetDirEntry(NewFile);
 //A name never has a path in it
 if CleanDOSLongName(dirname)<>'' then dirname:=CleanDOSLongName(dirname);
 //ADFS hybrid?
 if GetMajorFormatNumber=diAcornADFS then side:=1 else side:=0;
 Result:=-3; //Directory already exists
 //Make sure that the directory does not already exists
 if dirname=dosrootname then ok:=True
 else ok:=not FileExists(parent+DirSep(side)+dirname,dir,entry);
 if ok then
 begin
  Result:=-5; //Unknown error
  //Not root
  if dirname<>dosrootname then
  begin
   //Set up the area for the directory structure
   SetLength(buffer,cluster_size*dosalloc);
   //Get the pointers for the parent
   FileExists(parent,dir,entry);
   //Self
   WriteString('.',$00,11,32,buffer); //Name
   WriteByte($10,$0B,buffer);         //Attribute
   Write16b(DOSTime(Now),$16,buffer); //Time
   Write16b(DOSDate(Now),$18,buffer); //Date
   Write16b($00,$1A,buffer);          //Starting cluster (to be filled later)
   Write16b($00,$1C,buffer);          //Length
   //Parent
   WriteString('..',$20,11,32,buffer);//Name
   WriteByte($10,$2B,buffer);         //Attribute
   Write16b(DOSTime(Now),$36,buffer); //Time
   Write16b(DOSDate(Now),$38,buffer); //Date
   if parent=dosrootname then
    Write16b(00,$3A,buffer)           //Starting cluster of root
   else
    Write16b(FDisc[dir].Entries[entry].Sector,$3A,buffer);//Starting cluster
   Write16b($00,$1C,buffer);          //Length
   //Not writing the root, so just treat as a file
   ResetDirEntry(NewFile);
   NewFile.Parent:=parent;
   NewFile.Filename:=dirname;
   if Pos('D',attributes)=0 then attributes:='D'+attributes;
   NewFile.Attributes:=attributes;
   Result:=WriteDOSFile(NewFile,buffer);
  end
  else //Root
  begin
   for ptr:=0 to dosroot_size-1 do
    WriteByte(0,Fdosroot+ptr);
   //Volume name
   WriteString(Fdisctitle,$00+Fdosroot,11,32);
   WriteByte($08,$0B+Fdosroot);//Attribute for volume title
   Result:=0;
  end;
  //Refresh the free space map
  ReadDOSFSM;
 end;
end;

{-------------------------------------------------------------------------------
Delete a DOS file
-------------------------------------------------------------------------------}
function TDiscImage.DeleteDOSFile(filename: String): Boolean;
var
 dir      : Cardinal=0;
 entry    : Cardinal=0;
 index    : Integer=0;
 success  : Boolean=False;
 clusters : TFragmentArray=nil;
 side     : Byte=0;
begin
 //ADFS hybrid?
 if GetMajorFormatNumber=diAcornADFS then side:=1 else side:=0;
 Result:=False;
 //Make sure the file exists, and is not the root
 if filename<>dosrootname then
  if FileExists(filename,dir,entry) then
  begin
   success:=True;
   index:=-1;
   //Is this a directory being deleted?
   if FDisc[dir].Entries[entry].DirRef>=0 then
   begin
    index:=FDisc[dir].Entries[entry].DirRef;
    FDisc[index].Deleted:=True;
    //Make sure it has been read in
    if not FDisc[index].BeenRead then ReadDirectory(filename);
    //Recursively delete the contents
    while(Length(FDisc[index].Entries)>0)and(success)do
    begin
     success:=DeleteDOSFile(filename+DirSep(side)+FDisc[index].Entries[0].Filename);
     //Removing a sub directory moves the others about, so find this one again
     if success then
      if FileExists(filename,dir,entry) then
       index:=FDisc[dir].Entries[entry].DirRef
      else success:=False;
    end;
   end;
   //Remove the entry from the directory
   if success then
   begin
    //Update the FSM
    clusters:=GetClusterChain(FDisc[dir].Entries[entry].Sector);
    DeAllocateDOSClusters(0,clusters);
    //Remove the entry
    RemoveDOSEntry(dir,entry);
    //Remove the directory from the internal array, then update all the
    //directory references (otherwise they point at the wrong directories)
    if index>=0 then
    begin
     RemoveDirectory(index);
     UpdateDirRef(index);
    end;
   end;
   //Return a result
   Result:=success;
  end;
end;

{-------------------------------------------------------------------------------
Remove an entry from a directory
-------------------------------------------------------------------------------}
procedure TDiscImage.RemoveDOSEntry(dir, entry: Cardinal);
var
 index: Integer=0;
begin
 //Remove the entry from the local copy
 if entry<Length(FDisc[dir].Entries)-1 then
  for index:=entry to Length(FDisc[dir].Entries)-2 do
   FDisc[dir].Entries[index]:=FDisc[dir].Entries[index+1];
 SetLength(FDisc[dir].Entries,Length(FDisc[dir].Entries)-1);
 //Update the directory
 UpdateDOSDirectory(GetParent(dir));
end;

{-------------------------------------------------------------------------------
Update a DOS object's attributes
-------------------------------------------------------------------------------}
function TDiscImage.UpdateDOSAttributes(filename,attributes: String): Boolean;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
begin
 Result:=False;
 //Make sure that the file exists
 if FileExists(filename,dir,entry) then
 begin
  if FDisc[dir].Entries[entry].DirRef<>-1 then attributes:=attributes+'D'
  else attributes:=ReplaceStr(attributes,'D','');
  //Update the local copy
  FDisc[dir].Entries[entry].Attributes:=attributes;
  //And update the image directory
  UpdateDOSDirectory(GetParent(dir));
  //And return a positive result
  Result:=True;
 end;
end;

{-------------------------------------------------------------------------------
Update a DOS image's title
-------------------------------------------------------------------------------}
function TDiscImage.UpdateDOSDiscTitle(title: String): Boolean;
var
 side : Byte=0;
 ptr  : Byte=0;
begin
 //Need to workout which partition
 if Length(FPartitions)>1 then
  side:=1  //ADFS/DOS Hybrid
 else
  side:=0; //DOS only partition
 //Update the local copy, truncating to the maximum length (DOS volume labels
 //are in capitals)
 FPartitions[side].Name:=UpperCase(LeftStr(title,11));
 //A label is also kept as an entry in the root (which is what DOS's VOL and
 //DIR show), so add one if there was none
 if(not FDOSVolInRoot)and(FPartitions[side].Name<>'')then
 begin
  FDOSVolInRoot:=True;
  FDOSVolEntry:=-1; //At the end of the root
 end;
 //Update the root
 if FDOSVolInRoot then UpdateDOSDirectory(dosrootname);
 //Is there a volume title in the header?
 if DOSVersion=$29 then
 begin
  if FATType<>diFAT32 then ptr:=$2B else ptr:=$47;
  WriteString(FPartitions[side].Name,doshead+ptr,11,32);
  //Update the copy (FAT32)
  if FATType=diFAT32 then WriteString(FPartitions[side].Name,doshead2+ptr,11,32);
 end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Change the dates and times modified and created of an entry (a negative value
leaves that one as it is)
-------------------------------------------------------------------------------}
function TDiscImage.SetDOSEntryTimes(dir,entry: Integer;modified,created: TDateTime): Boolean;
begin
 Result:=False;
 if GetMajorFormatNumber<>diDOSPlus then exit;
 if(dir<0)or(dir>=Length(FDisc))then exit;
 if(entry<0)or(entry>=Length(FDisc[dir].Entries))then exit;
 if modified>=0 then FDisc[dir].Entries[entry].TimeStamp :=modified;
 if created >=0 then FDisc[dir].Entries[entry].CreateTime:=created;
 UpdateDOSDirectory(GetParent(dir));
 Result:=True;
end;

{-------------------------------------------------------------------------------
Update a DOS object's timestamp
-------------------------------------------------------------------------------}
function TDiscImage.UpdateDOSTimeStamp(filename:String;newtimedate:TDateTime):Boolean;
var
 dir   : Cardinal=0;
 entry : Cardinal=0;
begin
 Result:=False;
 //Does the file exists
 if FileExists(filename,dir,entry) then
 begin
  //Set the local copy
  FDisc[dir].Entries[entry].Timestamp:=newtimedate;
  //Update the root
  UpdateDOSDirectory(GetParent(dir));
  //Return a positive result
  Result:=True;
 end;
end;

{-------------------------------------------------------------------------------
Add a DOS partition to an ADFS image
-------------------------------------------------------------------------------}
function TDiscImage.AddDOSPartition(size: Cardinal): Boolean;
var
 fsst       : Cardinal=0;
 fsed       : Cardinal=0;
 fsptr      : Byte=0;
 index      : Integer=0;
 oldfilename: String='';
begin
 Result:=False;
 if size<9*secsize then exit; //Minimum size is 9 sectors
 //Only for adding DOS partition to 8 bit ADFS
 if (GetMajorFormatNumber=diAcornADFS)
 and(FPartitions[0].Map=diADFSOldMap)
 and(FPartitions[0].DirType=diADFSOldDir)then
 begin
  if FPartitions[0].TotalSize=$A0000 then size:=$9F000; //640K 'L' has 4K of ADFS
  fsed:=GetADFSMaxLength(False);
  //Is there enough free space?
  if fsed>=size then
  begin
   //Work out the start
   fsst:=GetDataLength-size;
   //Adjust the ADFS free space map
   fsptr:=GetADFSMaxLength(True);
   Write24b(Read24b($100+fsptr)-(size div secsize),$100+fsptr); //Just adjust the length
   //Adjust the disc size for 640K
   if FPartitions[0].TotalSize=$A0000 then WriteByte($A0,$FC);
   //Update our disc sizes
   FPartitions[0].TotalSize:=fsst;
   SetLength(FPartitions,2);
   ResetPartition(FPartitions[1]);
   FPartitions[1].Format   :=diDOSPlus<<4+1;//FAT12
   FPartitions[1].TotalSize:=size;
   doshead   :=FPartitions[0].TotalSize;
   //Set the DOS root parameters
   dosmap:=doshead;
   dosmap2:=doshead;
   dosroot_size:=$70*$20;
   //And cluster size
   cluster_size:=$100;
   dosalloc:=8;
   //FAT Size and type
   DOSFATSize:=1; //This is one less than the actual size
   NumFATs:=1;    //Number of FATs present
   FATType:=diFAT12;//FAT type
   DOSBlocks:=FPartitions[1].TotalSize div cluster_size; //Number of blocks on disc
   Fdosroot:=doshead+((NumFATs*DOSFATSize)+1)*cluster_size; //Where the root is
   //Clear the partition of any left over data
   for index:=doshead to GetDataLength-1 do WriteByte(0,index);
   //Create the partition
   WriteDOSHeader(doshead,size,diMaster512,False);
   //Sort out the FSM
   ConsolidateADFSFreeSpaceMap;
   //Now we re-ID and re-read the data
   oldfilename:=imagefilename;
   IDImage;
   ReadImage;
   imagefilename:=oldfilename;
   //Set a positive result
   Result:=True;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Create a new DOS Plus or DOS image
-------------------------------------------------------------------------------}
function TDiscImage.FormatDOS(size: QWord;fat: Byte): Boolean;
var
 index: Cardinal=0;
const
 KB = 1024;
 MB = 1024*1024;
 GB = 1024*1024*1024;
begin
 //Default return value
 Result:=False;
 FDisc:=nil;
 //Ensure that we don't create an illegal shape
 //Min sizes - these are Microsoft specs
 if                     size<  180*KB then size:=  180*KB; //  180KB
 if(fat=diFAT16)    and(size< 2075*KB)then size:= 2075*KB; // 2075KB ( ~2MB)
 if(fat=diFAT32)    and(size<33300*KB)then size:=33300*KB; //33300KB (~33MB)
 //Max sizes - these are maximium, theoretical, sizes
 if(fat=diMaster512)and(size> 1015*MB)then size:= 1015*MB; // 1015MB ( ~1GB)
 if(fat=diFAT12)    and(size>   31*MB)then size:=   31*MB; //   31MB
 //Max theoretical size of FAT12 is 507MB, but with a sector size of 512,
 //31MB is more feasible
 if(fat=diFAT16)    and(size> 8157*MB)then size:= 8157*MB; // 8157MB ( ~8GB)
 if(fat=diFAT32)    and(size> 2048*GB)then size:= 2048*GB; //    2TB
 //Max theoretical size of FAT32 is actually 32640GB, but MS spec is 2TB
 //Reset everything
 ResetVariables;
 SetDataLength(0);
 //Reset the format (it'll get set later when we ID and Read the new image)
 FFormat:=diInvalidImg;
 FPartitions[0].TotalSize:=size;
 SetDataLength(size);
 //Empty the area
 UpdateProgress('Formatting...');
 for index:=0 to size-1 do WriteByte(0,index);
 //Master 512 DOS Plus or Standard DOS?
 if(size<>800*KB)and(size<>640*KB)then //Standard DOS
  WriteDOSHeader(0,size,fat,True)
 else
 begin //Master 512
  //BBC Master DOS Plus images do not have a DOS header, which makes them easier.
  if size=640*KB then //Master 512 hybrid image
  begin
   //Create the ADFS image (ADFS 'L')
   FormatADFSFloppy(2);
   Result:=Length(FDisc)>0;
   //Create the 636K DOS partition
   for index:=0 to $1FA do WriteByte(0,index);//Most of the ADFS header needs blanked
   Write24b($000AA0,$FC);  //Signature for 640K DOS Plus
   Write24b($FFFFFF,$1000);//FAT signature
   WriteByte(0,$1FE);//Blank off the free space count
   //Update the checksums
   WriteByte(ByteCheckSum($0000,$100,False),$0FF);//Checksum sector 0
   WriteByte(ByteCheckSum($0100,$100,False),$1FF);//Checksum sector 1
  end;
  if size=800*KB then //Master 512 800K image
  begin
   //Very simplistic this format.
   WriteByte($FD,0); //Media descriptor byte
   WriteByte($FF,1); //Start of FAT
   WriteByte($FF,2);
   WriteByte($8,$80B); //Indicates volume name in the root
  end;
 end;
 //ID the image to set up all the variables
 if IDImage then
 begin
  //And read it in
  ReadImage;
  //Returning a result
  Result:=Length(FDisc)>0;
  //Set the filename
  imagefilename:='Untitled.'+FormatExt;
 end;
end;

{-------------------------------------------------------------------------------
Write an empty FAT12 or FAT16 volume (boot sector, FATs and root) of totsec
sectors at offset. Standard floppy sizes get the values DOS formats them with.
Returns False if that FAT type can not be used for that size.
-------------------------------------------------------------------------------}
function TDiscImage.WriteFATVolume(offset: QWord;totsec: Cardinal;fat: Byte;
                                   hidden: Cardinal;spt,nheads: Word): Boolean;
var
 spc     : Cardinal=1;
 rootents: Cardinal=512;
 rootsecs: Cardinal=0;
 fatsz   : Cardinal=1;
 nfs     : Cardinal=0;
 data    : Int64=0;
 clus    : Int64=0;
 need    : Int64=0;
 media   : Byte=$F8;
 i       : Integer=0;
 fixed   : Boolean=False;
 found   : Boolean=False;
const
 bootCode : array[0..40] of Byte = ($FA,$31,$C0,$8E,$D0,$BC,$00,$7C,$FB,$8E,
                                    $D8,$E8,$00,$00,$5E,$83,$C6,$19,$BB,$07,
                                    $00,$FC,$AC,$84,$C0,$74,$06,$B4,$0E,$CD,
                                    $10,$EB,$F5,$30,$E4,$CD,$16,$CD,$19,$0D,
                                    $0A);
 procedure Layout;
 var
  j: Integer=0;
 begin
  rootsecs:=(rootents*32+511)div 512;
  fatsz:=1;
  for j:=0 to 15 do
  begin
   data:=Int64(totsec)-1-2*fatsz-rootsecs;
   if data<=0 then exit;
   clus:=data div spc;
   if fat=diFAT12 then need:=((clus+2)*3+1)div 2 else need:=(clus+2)*2;
   nfs:=(need+511)div 512;
   if nfs=fatsz then break;
   fatsz:=nfs;
  end;
 end;
begin
 Result:=False;
 if(fat<>diFAT12)and(fat<>diFAT16)then exit;
 if spt=0 then spt:=63;
 if nheads=0 then nheads:=16;
 //Standard floppy discs (not in a partition)
 if(fat=diFAT12)and(hidden=0)then
 begin
  fixed:=True;
  case totsec of
    320: begin spc:=2; rootents:=112; media:=$FF; spt:= 8; nheads:=2; end; //160K x2
    360: begin spc:=1; rootents:= 64; media:=$FC; spt:= 9; nheads:=1; end; //180K
    640: begin spc:=2; rootents:=112; media:=$FF; spt:= 8; nheads:=2; end; //320K
    720: begin spc:=2; rootents:=112; media:=$FD; spt:= 9; nheads:=2; end; //360K
   1440: begin spc:=2; rootents:=112; media:=$F9; spt:= 9; nheads:=2; end; //720K
   2400: begin spc:=1; rootents:=224; media:=$F9; spt:=15; nheads:=2; end; //1.2M
   2880: begin spc:=1; rootents:=224; media:=$F0; spt:=18; nheads:=2; end; //1.44M
   5760: begin spc:=2; rootents:=240; media:=$F0; spt:=36; nheads:=2; end; //2.88M
  else fixed:=False;
  end;
 end;
 if fixed then
 begin
  Layout;
  found:=data>0;
 end
 else
 begin
  //Find the smallest cluster size that the FAT can address
  spc:=1;
  while(spc<=64)and(not found)do
  begin
   Layout;
   if data>0 then
   begin
    if(fat=diFAT12)and(clus<=4084)then found:=True;
    if(fat=diFAT16)and(clus<=65524)then found:=clus>=4085;
    //FAT16 needs at least 4085 clusters, so a smaller cluster will not help
    if(fat=diFAT16)and(clus<4085)then break;
   end;
   if not found then spc:=spc*2;
  end;
 end;
 if not found then exit;
 //Clear the system area
 for i:=0 to (1+2*fatsz+rootsecs)*512-1 do WriteByte(0,offset+i);
 //Jump, OEM name and BIOS Parameter Block
 WriteByte($EB,offset+$00);
 WriteByte($3C,offset+$01);
 WriteByte($90,offset+$02);
 WriteString('DiImgMgr',offset+$03,8,32);
 Write16b(512,offset+$0B);
 WriteByte(spc,offset+$0D);
 Write16b(1,offset+$0E);           //Reserved sectors
 WriteByte(2,offset+$10);          //Number of FATs
 Write16b(rootents,offset+$11);
 if totsec<=$FFFF then Write16b(totsec,offset+$13)
 else Write32b(totsec,offset+$20);
 WriteByte(media,offset+$15);
 Write16b(fatsz,offset+$16);
 Write16b(spt,offset+$18);
 Write16b(nheads,offset+$1A);
 Write32b(hidden,offset+$1C);
 if hidden>0 then WriteByte($80,offset+$24); //Drive number
 WriteByte($29,offset+$26);                  //Extended boot signature
 Write32b(VolumeSerialNumber,offset+$27);
 WriteString('NO NAME',offset+$2B,11,32);
 if fat=diFAT12 then WriteString('FAT12',offset+$36,8,32)
 else WriteString('FAT16',offset+$36,8,32);
 //Boot code: says it is not a system disc
 for i:=0 to Length(bootCode)-1 do WriteByte(bootCode[i],offset+$3E+i);
 WriteString('Non-system disk'#$0D#$0A'Press any key to reboot'#$0D#$0A,
             offset+$3E+Length(bootCode),0,0);
 Write16b($AA55,offset+$1FE);
 //Start of each FAT
 for i:=0 to 1 do
 begin
  WriteByte(media,offset+512+QWord(i)*fatsz*512);
  WriteByte($FF  ,offset+512+QWord(i)*fatsz*512+1);
  WriteByte($FF  ,offset+512+QWord(i)*fatsz*512+2);
  if fat=diFAT16 then WriteByte($FF,offset+512+QWord(i)*fatsz*512+3);
 end;
 Result:=True;
end;

{-------------------------------------------------------------------------------
Make this image a new, empty, DOS volume of a different size and/or FAT type
from the one in Src (which is not changed). For a partitioned hard disc image,
the partition table and the rest of the disc are kept, and only the open
(primary) partition changes. The boot code of Src is kept (so a bootable disc
still boots) when neither is FAT32. The files then need copying across.
msg has the reason when it fails, or a warning when it works.
-------------------------------------------------------------------------------}
function TDiscImage.CreateDOSVolumeFrom(Src: TDiscImage;newsize: QWord;
                               newfat: Byte;out msg: String): Boolean;
var
 pstart  : QWord=0;
 srclen  : QWord=0;
 newlen  : QWord=0;
 ob      : QWord=0;
 nb      : QWord=0;
 i       : Integer=0;
 slot    : Integer=-1;
 part    : Integer=-1;
 st      : QWord=0;
 ln      : QWord=0;
 totsec  : Cardinal=0;
 hidden  : Cardinal=0;
 spt     : Word=0;
 nheads   : Word=0;
 cyl     : Cardinal=0;
 lbaend  : Cardinal=0;
 c,h,s   : Cardinal;
 srcfat  : Byte=0;
 ptype   : Byte=0;
 oldext  : Boolean=False;
 code    : Integer=0;
begin
 Result:=False;
 msg:='';
 if Src.GetMajorFormatNumber<>diDOSPlus then
 begin
  msg:='This is not a DOS image';
  exit;
 end;
 {$IFDEF CPU64}
 if Src.Streamed then
 begin
  msg:='This image is too big to be changed';
  exit;
 end;
 {$ENDIF}
 srcfat:=Src.FATType;
 if(newfat=diFAT32)and(newsize<33300*1024)then
 begin
  msg:='FAT32 needs at least 33 MB';
  exit;
 end;
 if(srcfat<>diFAT12)and(srcfat<>diFAT16)and(srcfat<>diFAT32)then
 begin
  msg:='This type of DOS image can not be changed';
  exit;
 end;
 newsize:=(newsize div 512)*512;
 totsec:=newsize div 512;
 srclen:=Src.GetDataLength;
 ob:=Src.doshead;
 spt  :=Src.Read16b(ob+$18);
 nheads:=Src.Read16b(ob+$1A);
 //A partition in a hard disc image?
 if Length(Src.FDOSPartList)>0 then
 begin
  part:=Src.FDOSPartChoice;
  if(part<0)or(part>=Length(Src.FDOSPartList))then part:=0;
  if Src.FDOSPartList[part].Logical then
  begin
   msg:='Only primary partitions can be changed';
   exit;
  end;
  pstart:=Src.FDOSPartList[part].Offset;
  for i:=0 to 3 do
   if QWord(Src.Read32b($1BE+i*$10+8))*512=pstart then slot:=i;
  if slot<0 then
  begin
   msg:='The partition was not found in the partition table';
   exit;
  end;
  //It can not grow into the partition after it
  for i:=0 to 3 do
   if(i<>slot)and(Src.ReadByte($1BE+i*$10+4)<>0)then
   begin
    st:=QWord(Src.Read32b($1BE+i*$10+8))*512;
    ln:=QWord(Src.Read32b($1BE+i*$10+12))*512;
    if(st>=pstart)and(st<pstart+newsize)and(ln>0)then
    begin
     msg:='There is another partition after this one, so it can not be made that big';
     exit;
    end;
   end;
  hidden:=pstart div 512;
  newlen:=pstart+newsize;
  //The disc image grows to a whole number of cylinders, if it has to grow
  if(newlen>srclen)and(spt>0)and(nheads>0)then
  begin
   cyl:=(newlen+QWord(spt)*nheads*512-1)div(QWord(spt)*nheads*512);
   newlen:=QWord(cyl)*spt*nheads*512;
  end;
  if newlen<srclen then newlen:=srclen;
 end
 else newlen:=newsize;
 //Start afresh
 ResetVariables;
 SetLength(FDOSPartList,0);
 //Start with a copy of the original (keeping the partition table and the
 //other partitions), then clear the volume
 SetDataLength(newlen);
 for i:=0 to Length(Fdata)-1 do
  if QWord(i)<srclen then Fdata[i]:=Src.RAWData[i] else Fdata[i]:=0;
 ln:=0;
 while ln<newsize do
 begin
  Fdata[pstart+ln]:=0;
  inc(ln);
 end;
 //The new volume
 if newfat=diFAT32 then
 begin
  WriteDOSHeader(pstart,newsize,diFAT32,True);
  Write32b(hidden,pstart+$1C);
  if(spt>0)and(nheads>0)then
  begin
   Write16b(spt,pstart+$18);
   Write16b(nheads,pstart+$1A);
  end;
 end
 else
  if not WriteFATVolume(pstart,totsec,newfat,hidden,spt,nheads) then
  begin
   if newfat=diFAT12 then
    msg:='FAT12 can not be used for that size (it has to be smaller)'
   else
    msg:='FAT16 can not be used for that size (it has to be between about 2 MB and 2 GB)';
   exit;
  end;
 nb:=pstart;
 //Keep the boot code of the original, so it still boots
 if(srcfat<>diFAT32)and(newfat<>diFAT32)then
 begin
  oldext:=Src.ReadByte(ob+$26)=$29;
  if oldext then code:=$3E else code:=$1E;
  if(not oldext)and(totsec>$FFFF)then
   msg:='The disc will not start: its boot code is for DOS 3, which can not use a volume over 32 MB'
  else
  begin
   for i:=0 to $0A do WriteByte(Src.ReadByte(ob+i),nb+i);
   for i:=code to $1FD do WriteByte(Src.ReadByte(ob+i),nb+i);
  end;
 end
 else
  if srcfat<>newfat then
   msg:='The disc will not start (changing to or from FAT32 needs new boot code: use SYS from DOS)';
 //Update the partition table
 if slot>=0 then
 begin
  case newfat of
   diFAT12: ptype:=$01;
   diFAT16: if totsec<=$FFFF then ptype:=$04 else ptype:=$06;
   diFAT32: ptype:=$0B;
  end;
  WriteByte(ptype,$1BE+slot*$10+4);
  Write32b(totsec,$1BE+slot*$10+12);
  if(spt>0)and(nheads>0)then
  begin
   lbaend:=hidden+totsec-1;
   c:=lbaend div(Cardinal(spt)*nheads);
   h:=(lbaend div spt)mod nheads;
   s:=(lbaend mod spt)+1;
   if c>1023 then
   begin
    c:=1023;
    h:=nheads-1;
    s:=spt;
   end;
   WriteByte(h,$1BE+slot*$10+5);
   WriteByte((s and $3F)or((c shr 2)and $C0),$1BE+slot*$10+6);
   WriteByte(c and $FF,$1BE+slot*$10+7);
  end;
  if(totsec>$FFFF)and(msg='')then
   msg:='DOS 3 can only use partitions up to 32 MB';
 end;
 //Read it in
 FDOSPartChoice:=part;
 if FDOSPartChoice<0 then FDOSPartChoice:=0;
 FFilename:=Src.Filename;
 if IDImage then
 begin
  ReadImage;
  Result:=(Length(FDisc)>0)and(GetMajorFormatNumber=diDOSPlus);
 end;
 imagefilename:=FFilename;
 if not Result then msg:='The new volume could not be read';
end;

{-------------------------------------------------------------------------------
Write a DOS Header
-------------------------------------------------------------------------------}
procedure TDiscImage.WriteDOSHeader(offset, size: QWord;fat: Byte;bootable: Boolean);
var
 buffer: TDIByteArray=nil;
begin
 SetLength(buffer,0);
 WriteDOSHeader(offset,size,fat,bootable,buffer);
end;
procedure TDiscImage.WriteDOSHeader(offset, size: QWord;fat: Byte;
                                    bootable: Boolean;var buffer: TDIByteArray);
var
 maxCluster    : Cardinal=0;
 totBlocks     : Cardinal=0;
 FATloc        : Cardinal=0;
 FATsize       : Cardinal=0;
 Lrootsize     : Cardinal=0;//This will get decided later
 bcloc         : Cardinal=0;
 RootDirSectors: Cardinal=0;
 TmpVal1       : Cardinal=0;
 TmpVal2       : Cardinal=0;
 BPB_SecPerTrk : Word=0;
 BPB_NumHeads  : Word=0;
 sectorSize    : Word=$200; //Sector size. $200 is most DOS
 LnumFATs      : Byte=2;    //Number of FATs. Most DOS is 2
 allocSize     : Byte=0;
 reserved      : Byte=1;    //Reserved sectors
 mdb           : Byte=$F0;  //Media descriptor byte
 index         : Integer=0;
 master512     : Boolean=False; //BBC Master 512 image?
const
  //Boot code - this is actual code which'll get run on boot
  bootCode : array[0..40] of Byte = ($FA,$31,$C0,$8E,$D0,$BC,$00,$7C,$FB,$8E,
                                     $D8,$E8,$00,$00,$5E,$83,$C6,$19,$BB,$07,
                                     $00,$FC,$AC,$84,$C0,$74,$06,$B4,$0E,$CD,
                                     $10,$EB,$F5,$30,$E4,$CD,$16,$CD,$19,$0D,
                                     $0A);
begin
 UpdateProgress('Intialising...');
 if fat=diFAT32 then reserved:=$20;
 maxCluster:=1;
 //Maximum number of clusters
 if fat=diFAT12 then maxCluster:=$FF6;      //FAT12
 if fat=diFAT16 then maxCluster:=$FFF6;     //FAT16
 if fat=diFAT32 then maxCluster:=$10000000; //FAT32
 if fat=diMaster512 then                    //BBC Master 512 DOS Plus (FAT12)
 begin //These have different values to standard DOS
  maxCluster:=$FF6;
  sectorSize:=$200;
  Lrootsize :=$70;
  LnumFATs  :=1;
  mdb       :=$FF;
  reserved  :=8;
  bootable  :=False;
  master512 :=True;
 end;
 //Not a valid FAT type, so exit
 if maxCluster=1 then exit; //Error 
 //Clear the area
 for index:=0 to (sectorSize*reserved)-1 do WriteByte(0,offset+index,buffer);
 //Total Blocks
 totBlocks:=size div sectorSize;
 //JMP Instruction for Boot sector
 if master512 then
 begin
  WriteByte($FF,offset+$00,buffer);// $EB
  WriteByte($FF,offset+$01,buffer);// $FE
  WriteByte($FF,offset+$02,buffer);// $91
 end
 else
 begin
  WriteByte($EB,offset+$00,buffer);
  WriteByte($3C,offset+$01,buffer);
  WriteByte($90,offset+$02,buffer);
 end;
 //OEM Name
 WriteString('DiImgMgr',offset+$03,8,32,buffer);
 //Block Size
 Write16b(sectorSize,offset+$0B,buffer);
 //Cluster size
 if not master512 then
 begin
  if fat<>diFAT32 then
  begin
   allocSize:=(totBlocks div maxCluster)+1;
   //Must be 1,2,4,8,16,32,64 or 128, so find the next highest value, if not
   TmpVal1:=0;
   while(1<<TmpVal1<allocSize)and(TmpVal1<7)do inc(TmpVal1);
   allocSize:=1<<TmpVal1;
  end
  else
  begin
   allocSize:=$01; //34MB to 260MB
   if size>$010400000 then allocSize:=$08; //261MB to 8GB
   if size>$200000000 then allocSize:=$10; //8GB to 16GB
   if size>$400000000 then allocSize:=$20; //16GB to 32GB
   if size>$800000000 then allocSize:=$40; //32GB to 2TB
  end;
 end
 else
  allocSize:=4;
 WriteByte(allocSize,offset+$0D,buffer);
 //Reserved sectors
 Write16b(reserved,offset+$0E,buffer);
 //Number of FATs
 WriteByte(LnumFATs,offset+$10,buffer);
 //Size of root : maximum number of entries
 if fat=diFAT12 then Lrootsize:=$00E0; //Root size FAT12
 if fat=diFAT16 then Lrootsize:=$0200; //Root size FAT16
 if fat=diFAT32 then Lrootsize:=$0000; //Root size FAT32
 Write16b(Lrootsize,offset+$11,buffer);
 //Total number of blocks
 if totBlocks<=$FFFF then //If it'll fit in the original BIOS block
  Write16b(totBlocks,offset+$13,buffer)
 else //Otherwise it'll need to go in the extended block - only for FAT16 & FAT32
  if(fat=diFAT16)or(fat=diFAT32)then Write32b(totBlocks,offset+$20,buffer);
 //Media descriptor byte
 WriteByte(mdb,offset+$15,buffer);
 //FAT Size
 if not master512 then
 begin
  //Calculation from Microsoft White Paper:
  //Microsoft Extensible Firmware Initiative FAT32 File System Specification
  //Version 1.03, 20001206. Page 21.
  RootDirSectors:=((Lrootsize*32)+(sectorSize-1))DIV sectorSize;
  TmpVal1:=size-(reserved+RootDirSectors);
  TmpVal2:=(256*allocSize)+LnumFATs; //Use 258 here to be closer to Apple spec
  if fat=diFAT32 then TmpVal2:=TmpVal2 div 2;
  FATsize:=(TmpVal1+(TmpVal2-1))div TmpVal2;
  FATsize:=FATsize div sectorSize;
 end
 else
  FATsize:=1;
 if fat<>diFAT32 then Write16b(FATsize,offset+$16,buffer)
 else Write32b(FATsize,offset+$24,buffer);
 //Extended BIOS block
 if not master512 then //The rest of this is not applicable to Master 512 images
 begin
  BPB_SecPerTrk:=$0020;
  BPB_NumHeads :=$0010;
  if fat=diFAT12 then
  begin
   BPB_SecPerTrk:=$0012; //>1.2MB
   if size<=1200*1024 then BPB_SecPerTrk:=$000F; // >720K and <=1.2MB
   if size<= 720*1024 then BPB_SecPerTrk:=$0009; // <=720K
   BPB_NumHeads:=$0002;
  end;
  //Sectors per track
  Write16b(BPB_SecPerTrk,offset+$18,buffer);
  //Number of heads
  Write16b(BPB_NumHeads, offset+$1A,buffer);
  if fat<>diFAT32 then //FAT12 and 16
  begin
   //Extended Boot Signature
   WriteByte($29,offset+$26,buffer);
   //Volume Serial Number
   Write32b(VolumeSerialNumber,offset+$27,buffer);
   //Volume Label
   WriteString('NO NAME',offset+$2B,11,32,buffer);
   //File System Type
   if fat=diFAT12 then WriteString('FAT12',offset+$36,8,32,buffer);
   if fat=diFAT16 then WriteString('FAT16',offset+$36,8,32,buffer);
   bcloc:=$3E;
  end;
  if fat=diFAT32 then //FAT32
  begin
   //Root directory cluster $2C 4bytes = $0002
   Write32b(2,offset+$2C,buffer);
   //Location of FS info sector $30 2bytes = $0001
   Write16b(1,offset+$30,buffer);
   //Location of backup sector $32 2bytes = $0006
   Write16b(6,offset+$32,buffer);
   //Extended Boot Signature
   WriteByte($29,offset+$42,buffer);
   //Volume Serial Number
   Write32b(VolumeSerialNumber,offset+$43,buffer);
   //Volume Label
   WriteString('NO NAME',offset+$47,11,32,buffer);
   //File System Type
   WriteString('FAT32',offset+$52,8,32,buffer);
   bcloc:=$5A;
   //Write the FS Info block at $200
   Write32b($41615252,offset+$200,buffer); //Signature
   Write32b($61417272,offset+$3E4,buffer); //Signature
   TmpVal1:=totBlocks-(FATSize*LnumFATs)-reserved-1;
   Write32b(TmpVal1,offset+$3E8,buffer); //Free count
   Write32b(3,offset+$3EC,buffer); //Next free cluster
   Write32b($AA550000,offset+$3FC,buffer);
  end;
  //Boot code
  if bootable then
  begin
   //Write the boot code
   for index:=0 to Length(bootCode)-1 do
    WriteByte(bootCode[index],offset+bcloc+index,buffer);
   //And the text
   WriteString('Non-system disk'#$0D#$0A'Press any key to reboot'#$0D#$0A,
               offset+bcloc+Length(bootCode),0,0,buffer);
  end;
  //Boot block signature - indicates it is bootable
  Write16b($AA55,offset+$1FE,buffer);
  //Create the backup for FAT32
  if fat=diFAT32 then
   for index:=0 to $BFF do
    WriteByte(ReadByte(offset+index,buffer),offset+index+$C00,buffer);
  //Write the FAT(s)
  for index:=0 to LnumFATs-1 do
  begin
   //Calculate this FAT's location
   FATloc:=(reserved*sectorSize)+(FATsize*sectorSize*index);
   //Media descriptor byte, repeated on each FAT
   WriteByte(mdb,offset+FATloc,buffer);
   //Then the 0xFFFF which follows
   if fat<>diFAT32 then
    Write16b($FFFF,offset+FATloc+1,buffer)
   else
   begin
    Write24b($0FFFFF,offset+FATloc+1,buffer);
    Write32b($0FFFFFFF,offset+FATloc+4,buffer);
    Write32b($0FFFFFFF,offset+FATloc+8,buffer);
   end;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Move a file/directory
-------------------------------------------------------------------------------}
function TDiscImage.MoveDOSFile(filename,directory: String): Integer;
var
 buffer   : TDIByteArray=nil;
 direntry : TDirEntry=();
 sdir     : Cardinal=0;
 sentry   : Cardinal=0;
 ddir     : Cardinal=0;
 dentry   : Cardinal=0;
 ptr      : Cardinal=0;
begin
 ResetDirEntry(direntry);
 Result:=-11;//Source file not found
 //Does the file exist?
 if FileExists(filename,sdir,sentry) then
 begin
  Result:=-6;//Destination directory not found
  //Take a copy
  direntry:=FDisc[sdir].Entries[sentry];
  //Does the destination directory exist?
  if(FileExists(directory,ddir,dentry))or(directory=dosrootname)then
  begin
   //Make sure it has been read in
   if directory<>dosrootname then
    if not FDisc[FDisc[ddir].Entries[dentry].DirRef].BeenRead then
     ReadDirectory(directory);
   Result:=-10;//Can't move to the same directory
   //Destination directory reference (ddir is where the destination's own
   //entry is, so take its DirRef before setting it)
   if directory<>dosrootname then ddir:=FDisc[ddir].Entries[dentry].DirRef
   else ddir:=0;//Root
   if ddir<>sdir then //Can't move into the same directory
   begin
    Result:=-3; //File already exists in destination directory
    //Alter for the new parent
    direntry.Parent:=directory;
    //Does the filename already exist in the new location?
    if not FileExists(directory+FPartitions[0].DirSep+direntry.Filename,ptr) then
    begin
     //Insert into the new directory
     Result:=InsertDOSEntry(ddir,direntry);
     //Now remove from the original directory
     RemoveDOSEntry(sdir,sentry);
     //A directory needs to know about its new parent
     if(direntry.DirRef>=0)and(direntry.DirRef<Length(FDisc))then
     begin
      FDisc[direntry.DirRef].Parent:=ddir;
      //Its '..' entry needs to point to the new parent (0 for the root)
      buffer:=ReadDOSObject(direntry.Sector);
      if Length(buffer)>=64 then
      begin
       if ddir=0 then Write16b(0,$20+$1A,buffer)
       else Write16b(FDisc[ddir].Sector,$20+$1A,buffer);
       WriteDOSObject(buffer,GetClusterChain(direntry.Sector));
      end;
      //And everything in it has a new path
      for ptr:=0 to Length(FDisc)-1 do
       if Length(FDisc[ptr].Entries)>0 then
        for sentry:=0 to Length(FDisc[ptr].Entries)-1 do
         FDisc[ptr].Entries[sentry].Parent:=GetParent(ptr);
     end;
    end;
   end;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Generate a DOS short name from a long name
-------------------------------------------------------------------------------}
function TDiscImage.DOSShortFilename(path,LFN: String;SFN :String=''): String;
var
 ext     : String='';
 n       : String='';
 index   : Cardinal=0;
 dir     : Cardinal=0;
 entry   : Cardinal=0;
const
 illegal = ' +,;=[]';
begin
 Result:='';
 //Validate the path exists, and check for DOS FAT12, 16 or 32
 if(FileExists(path,dir,entry))and(GetMajorFormatNumber=diDOSPlus)then
 begin
  //DOS Plus - then just return the shortened, validated, filename
  if GetMinorFormatNumber=0 then
  begin
   Result:=ValidateDOSFilename(LFN);
   exit;
  end;
  //If this includes the path, then remove the path
  while Pos(FPartitions[0].DirSep,LFN)>0 do
   LFN:=Copy(LFN,Pos(FPartitions[0].DirSep,LFN)+1);
  //Strip any leading periods (e.g. '.fseventsd') before looking for the
  //extension, as Windows does - otherwise the whole name becomes the extension
  while(Length(LFN)>0)and(LFN[1]='.')do LFN:=Copy(LFN,2);
  //Now validate the filename
  LFN:=ValidateDOSFilename(LFN,True);
  //Any extension?
  ext:='';
  if Pos('.',LFN)>0 then
  begin
   //Find the '.'
   index:=Length(LFN);
   while(LFN[index]<>'.')and(index>2)do dec(index);
   //Then extract it
   ext:=Copy(LFN,index+1);
   if index>1 then LFN:=Copy(LFN,1,index-1) else LFN:='';
   //Make sure the extension is not more than 3 characters, and is uppercase
   ext:=UpperCase(LeftStr(ext,3));
  end;
  //Copy to the output and remove any illegal characters
  if Length(LFN)>0 then
   for index:=1 to Length(LFN) do
    if Pos(LFN[index],illegal)=0 then
     Result:=Result+UpperCase(LFN[index]);
  //Strip any leading periods
  while(Length(Result)>0)and(Result[1]='.')do Result:=Copy(Result,2);
  //Still have a filename which is too long?
  if Length(Result)>8 then
  begin
   //Now we need to shorten it and add a '~n' to the end, that is unique
   //'n' can be 1 to 999999
   n:='1';
   LFN:=BuildDOSFilename(LeftStr(Result,7-Length(n))+'~'+n,ext);
   while(FileExists(path+FPartitions[0].DirSep+LFN,dir,entry,True))
     and(StrToInt(n)<1000000)and(LFN<>SFN)do
   begin
    n:=IntToStr(StrToInt(n)+1);
    LFN:=BuildDOSFilename(LeftStr(Result,7-Length(n))+'~'+n,ext);
   end;
   //Is 'n' within range?
   if StrToInt(n)<1000000 then Result:=LeftStr(Result,7-Length(n))+'~'+n;
  end;
  Result:=BuildDOSFilename(Result,ext);
 end;
end;

{-------------------------------------------------------------------------------
Put a filename and extension together
-------------------------------------------------------------------------------}
function TDiscImage.BuildDOSFilename(f,e: String): String;
begin
 Result:=f;
 if Length(e)>0 then Result:=Result+'.'+e;
end;

{-------------------------------------------------------------------------------
Produce a report of the image's details
-------------------------------------------------------------------------------}
function TDiscImage.DOSReport(CSV: Boolean): TStringList;
var
 side: Integer=0;
begin
 Result:=TStringList.Create;
 side:=0;
 if GetMajorFormatNumber=diAcornADFS then
 begin
  if not CSV then Result.Add('');
  Result.Add('DOS Plus partition');
  if not CSV then Result.Add('------------------');
  side:=1;
 end;
 Result.Add('Sector Size: '+IntToStr(secsize)+' bytes');
 Result.Add('Sectors per Track: '+IntToStr(secspertrack));
 Result.Add('Root Address: 0x'+IntToHex(Fdosroot,8));
 Result.Add('Root Size: '+IntToStr(dosroot_size)+' bytes');
 Result.Add('Disc Size: '+IntToStr(FPartitions[side].TotalSize)+' bytes');
 Result.Add('Free Space: '+IntToStr(FPartitions[side].FreeSpace)+' bytes');
 Result.Add('Boot Map Location: 0x'+IntToHex(doshead,8));
 Result.Add('FAT Location: 0x'+IntToHex(dosmap,8));
 Result.Add('FAT Size: '+IntToStr(DOSFATSize*secsize)+' bytes');
 Result.Add('Number of FATs: '+IntToStr(NumFATs));
 Result.Add('Cluster Size: '+IntToStr(cluster_size)+' bytes');
 Result.Add('Allocation Unit: '+IntToStr(dosalloc)+' blocks');
 Result.Add('Number of Blocks: '+IntToStr(DOSblocks));
 Result.Add('Reserved Sectors: '+IntToStr(DOSResSecs));
 Result.Add('Disc Name: '+FPartitions[side].Name);
end;
