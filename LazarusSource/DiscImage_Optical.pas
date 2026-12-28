//++++++++++++++++++ CD, DVD and Blu-ray images (ISO, BIN/CUE) +++++++++++++++++

{
The images are not loaded into memory: their sectors are read from the file
when they are needed (OpticalCore), so images of any size can be opened. The
files are a tree of nodes (OpticalFS), which is shown as the directories of
DIM; changes are made to the tree, and the image is written when it is saved
(OpticalBuild): a new image, or a new session added to it.
}

const
 //Capacity of the media of a new image (sectors)
 OptMedia: array[0..7] of Int64=(360000,360000,2295104,4173824,
                                 12219392,24438784,48878592,62500864);

{-------------------------------------------------------------------------------
Is it a CD/DVD/Blu-ray image?
-------------------------------------------------------------------------------}
function TDiscImage.IsOptical: Boolean;
begin
 Result:=FOptVol<>nil;
end;

procedure TDiscImage.OptClose;
begin
 if FOptVol<>nil then FreeAndNil(FOptVol);
 if FOptImg<>nil then FreeAndNil(FOptImg);
 SetLength(FOptDirs,0);
 SetLength(FOptNodes,0);
 FOptModified:=False;
end;

{-------------------------------------------------------------------------------
Open an image as an optical disc. False if it is not one (or if it is an ISO
of RISC OS or AmigaDOS, which the ISO reader of DIM shows with their own
attributes).
-------------------------------------------------------------------------------}
function TDiscImage.OptOpen(AFile: String): Boolean;
var
 ext: String;
 b: TODBytes;
 i: Integer;
 lba: Int64;
 s: String;
begin
 Result:=False;
 OptClose;
 ext:=LowerCase(ExtractFileExt(AFile));
 if(ext<>'.iso')and(ext<>'.cue')and(ext<>'.bin')and(ext<>'.img')and(ext<>'.udf')then exit;
 FOptImg:=TODImage.Create;
 if not FOptImg.Open(AFile) then begin OptClose; exit; end;
 //Is there a file system (or audio)?
 b:=nil; SetLength(b,2048*4);
 lba:=0;
 if FOptImg.FirstDataTrack(0)>=0 then lba:=FOptImg.Tracks[FOptImg.FirstDataTrack(FOptImg.LastSession)].Start;
 if FOptImg.FirstDataTrack(FOptImg.LastSession)<0 then
  if FOptImg.FirstDataTrack(0)>=0 then lba:=FOptImg.Tracks[FOptImg.FirstDataTrack(0)].Start;
 s:='';
 for i:=16 to 19 do
 begin
  FOptImg.ReadData(lba+i,b[0],1);
  s:=s+Chr(b[1])+Chr(b[2])+Chr(b[3])+Chr(b[4])+Chr(b[5]);
 end;
 if(Pos('CD001',s)=0)and(Pos('BEA01',s)=0)and(Pos('NSR0',s)=0)
 and not((FOptImg.CueName<>'')and(FOptImg.FirstDataTrack(0)<0))then
 begin
  OptClose;
  exit;
 end;
 //RISC OS and AmigaDOS ISOs: their own reader
 if(ext='.iso')and(Pos('CD001',s)>0)and(Pos('NSR0',s)=0)then
 begin
  FOptImg.ReadData(lba+16,b[0],1);
  lba:=b[158] or(b[159] shl 8)or(b[160] shl 16)or(Int64(b[161]) shl 24);
  FOptImg.ReadData(lba,b[0],1);
  SetLength(s,2048);
  Move(b[0],s[1],2048);
  if(Pos('ARCHIMEDES',s)>0)or(Pos('AS'#$0A#1,s)>0)then begin OptClose; exit; end;
 end;
 FOptVol:=TODVolume.Create(FOptImg);
 OptLabels;
 if not FOptVol.Read then begin OptClose; exit; end;
 if FOptImg.IsRaw then FFormat:=diISO<<4+1 else FFormat:=diISO<<4;
 FOptKind:=-1;
 FOptByteLBA:=-1;
 OptOptions:=OptDefaultOptions;
 OptRefresh;
 Result:=True;
end;

//Names of the folders of what is hidden (they are in the language of DIM)
procedure TDiscImage.OptLabels;
begin
 if FOptVol=nil then exit;
 FOptVol.Labels[0]:=OptLabelSessions;
 FOptVol.Labels[1]:=OptLabelDeleted;
 FOptVol.Labels[2]:=OptLabelUnalloc;
 FOptVol.Labels[3]:=OptLabelAudio;
 FOptVol.Labels[4]:=OptLabelSession;
end;

{-------------------------------------------------------------------------------
A new, empty image (minor: the media, see OptMedia)
-------------------------------------------------------------------------------}
function TDiscImage.FormatOptical(minor: Byte): Boolean;
begin
 OptClose;
 ResetVariables;
 FOptImg:=TODImage.Create;
 FOptVol:=TODVolume.Create(FOptImg);
 OptLabels;
 FOptKind:=Min(minor,High(OptMedia));
 if FOptKind=1 then FFormat:=diISO<<4+1 else FFormat:=diISO<<4;
 FOptVol.VolumeID:='NEW_DISC';
 OptOptions:=OptDefaultOptions;
 FOptModified:=True;
 OptRefresh;
 Result:=True;
end;

//What a new image (or a rebuilt one) has, by default
function TDiscImage.OptDefaultOptions: TODBuildOptions;
var cap: Int64;
begin
 Result:=ODDefaultOptions;
 if FOptVol=nil then exit;
 Result.VolumeID:=FOptVol.VolumeID;
 if Result.VolumeID='' then Result.VolumeID:='CDROM';
 Result.SystemID:=FOptVol.SystemID;
 Result.PublisherID:=FOptVol.PublisherID;
 Result.PreparerID:=FOptVol.PreparerID;
 Result.Raw:=GetMinorFormatNumber=1;
 if FOptVol.HasISO or FOptVol.HasJoliet or(FOptVol.UDFRev<>0)then
 begin
  //What the source had
  Result.ISO:=FOptVol.HasISO;
  Result.Joliet:=FOptVol.HasJoliet;
  Result.RockRidge:=FOptVol.HasRR;
  Result.UDFRev:=FOptVol.UDFRev;
  if Result.UDFRev=$0150 then Result.UDFRev:=$0201; //(VAT: written as a normal partition)
 end
 else
 begin
  //By the size of the media: CD ISO 9660, DVD with UDF 1.02, Blu-ray with UDF 2.50
  cap:=OptCapacity div 2048;
  Result.ISO:=True; Result.Joliet:=True; Result.RockRidge:=True;
  if cap>400000 then Result.UDFRev:=$0102;
  if cap>5000000 then Result.UDFRev:=$0250;
 end;
end;

//Capacity of the media (bytes)
function TDiscImage.OptCapacity: Int64;
var s: Int64; i: Integer;
begin
 if(FOptKind>=0)and(FOptKind<=High(OptMedia))then exit(OptMedia[FOptKind]*2048);
 s:=0;
 if FOptImg<>nil then s:=FOptImg.SectorCount;
 Result:=OptMedia[High(OptMedia)]*2048;
 for i:=0 to High(OptMedia) do
  if s<=OptMedia[i] then exit(OptMedia[i]*2048);
end;

//Bytes the files take
function TDiscImage.OptUsed(n: TODNode): Int64;
var i: Integer;
begin
 Result:=2048;
 for i:=0 to n.Count-1 do
  if n.Child(i).State=nsNormal then
  begin
   if n.Child(i).Kind=nkDir then inc(Result,OptUsed(n.Child(i)))
   else if n.Child(i).Kind=nkAudio then inc(Result,n.Child(i).Size)
   else inc(Result,((n.Child(i).Size+2047)div 2048)*2048);
   inc(Result,256); //Its records
  end;
end;

{-------------------------------------------------------------------------------
The tree of nodes, as the directories of DIM
-------------------------------------------------------------------------------}
procedure TDiscImage.OptRefresh;
var
 nsec,cell,t,s: Int64;
 c: LongInt; //(sector numbers fit: for loops need 32 bit counters on 32 bit builds)
 i: Integer;
 function AddDir(node: TODNode;name: String;parent: Integer): Integer;
 var k,d: Integer; ch: TODNode; e: TDirEntry; sp: TODNode;
  procedure AddEntry(n: TODNode);
  var x,x2: Integer;
  begin
   ResetDirEntry(e);
   e.Filename:=n.Name;
   e.Parent:=OptPath(d);
   e.Length:=Min(n.Size,Int64($FFFFFFFF));
   e.LongLength:=n.Size;
   e.TimeStamp:=n.MTime;
   e.Attributes:='   ';
   if n.Hidden then e.Attributes[1]:='H';
   if n.Kind=nkDir then e.Attributes[2]:='D';
   e.Sector:=Max(0,Min(n.FirstLBA,Int64($FFFFFFFF)));
   e.DirRef:=-1;
   e.ShortFileType:=LowerCase(Copy(ExtractFileExt(n.Name),2,MaxInt));
   case n.State of
    nsSession: e.Filetype:=OptLabelSession;
    nsDeleted,nsOrphan: e.Filetype:=OptLabelDeletedOne;
    nsUnalloc: e.Filetype:=OptLabelUnallocOne;
    nsBoot   : e.Filetype:='El Torito';
   end;
   if n.Kind=nkAudio then e.Filetype:=OptLabelAudioOne;
   if n.Kind=nkLink then e.Filetype:='-> '+n.LinkTo;
   if n.Damaged>0 then e.Filetype:=Format(OptLabelDamaged,[n.Damaged]);
   x:=Length(FDisc[d].Entries);
   SetLength(FDisc[d].Entries,x+1);
   SetLength(FOptNodes[d],x+1);
   FDisc[d].Entries[x]:=e;
   FOptNodes[d][x]:=n;
   if n.Kind=nkDir then
   begin
    //(FDisc grows meanwhile: the result first, then where it goes)
    x2:=AddDir(n,n.Name,d);
    FDisc[d].Entries[x].DirRef:=x2;
   end;
  end;
 begin
  d:=Length(FDisc);
  SetLength(FDisc,d+1);
  SetLength(FOptDirs,d+1);
  SetLength(FOptNodes,d+1);
  ResetDir(FDisc[d]);
  FDisc[d].Directory:=name;
  FDisc[d].Parent:=parent;
  FDisc[d].BeenRead:=True;
  FDisc[d].Partition:=0;
  FOptDirs[d]:=node;
  SetLength(FOptNodes[d],0);
  node.Sort;
  for k:=0 to node.Count-1 do AddEntry(node.Child(k));
  //The folders of what is hidden, at the end of the root
  if parent<0 then
   for k:=0 to 2 do
   begin
    case k of
     0: sp:=FOptVol.Sessions;
     1: sp:=FOptVol.Deleted;
     2: sp:=FOptVol.Unalloc;
    end;
    if(sp<>nil)and(sp.Count>0)then AddEntry(sp);
   end;
  Result:=d;
 end;
begin
 if FOptVol=nil then exit;
 SetLength(FDisc,0);
 SetLength(FOptDirs,0);
 SetLength(FOptNodes,0);
 SetLength(FPartitions,1);
 FPartitions[0].RootName:='D:';
 FPartitions[0].DirSep:='/';
 FPartitions[0].Name:=FOptVol.VolumeID;
 FPartitions[0].TotalSize:=OptCapacity;
 FPartitions[0].FreeSpace:=Max(0,OptCapacity-OptUsed(FOptVol.Root)-64*1024);
 FPartitions[0].RootAddress:=0;
 secsize:=2048;
 FHasDirs:=True;
 FISOFormat:=diISO; //Not RISC OS or Amiga attributes
 AddDir(FOptVol.Root,'D:',-1);
 //The map of what is used (a cell is many nsec on big discs)
 nsec:=0;
 if FOptImg<>nil then nsec:=FOptImg.SectorCount;
 SetLength(free_space_map,0);
 if nsec>0 then
 begin
  cell:=Max(Int64(1),(nsec+4096*32-1)div(4096*32));
  SetLength(free_space_map,1);
  t:=(nsec div cell+31)div 32;
  SetLength(free_space_map[0],t);
  for c:=0 to t-1 do
  begin
   SetLength(free_space_map[0,c],32);
   for i:=0 to 31 do
   begin
    s:=(c*32+i)*cell;
    if s>=nsec then free_space_map[0,c,i]:=diFSMBlank
    else if FOptVol.IsUsed(s) then free_space_map[0,c,i]:=diFSMUsed
    else free_space_map[0,c,i]:=diFSMBlank;
   end;
  end;
 end;
end;

//Full path of a directory
function TDiscImage.OptPath(dir: Integer): String;
begin
 Result:=FDisc[dir].Directory;
 while FDisc[dir].Parent>=0 do
 begin
  dir:=FDisc[dir].Parent;
  Result:=FDisc[dir].Directory+'/'+Result;
 end;
end;

function TDiscImage.OptNode(dir,entry: Integer): TODNode;
begin
 Result:=nil;
 if(dir<0)or(dir>High(FOptNodes))then exit;
 if entry<0 then exit(FOptDirs[dir]);
 if entry<=High(FOptNodes[dir]) then Result:=FOptNodes[dir][entry];
end;

//The node of a path (D:/dir/file)
function TDiscImage.OptFind(filename: String): TODNode;
var d,e: Integer;
begin
 Result:=nil;
 if(filename='D:')or(filename='D:/')or(filename='')then Result:=FOptVol.Root
 else if FileExists(filename,d,e) then Result:=OptNode(d,e)
 else
  for d:=0 to High(FDisc) do
   if OptPath(d)=filename then exit(FOptDirs[d]);
end;

//Is it in a folder of what is hidden (they cannot be changed)?
function TDiscImage.OptReadOnly(n: TODNode): Boolean;
begin
 Result:=(n=nil)or(n.State<>nsNormal)
       or(n=FOptVol.Sessions)or(n=FOptVol.Deleted)or(n=FOptVol.Unalloc);
end;

{-------------------------------------------------------------------------------
Files
-------------------------------------------------------------------------------}
function TDiscImage.OptExtract(filename: String;var buffer: TDIByteArray;entry: Integer): Boolean;
var n: TODNode;
begin
 Result:=False;
 n:=OptFind(filename);
 if(n=nil)or(n.Kind=nkDir)then exit;
 if n.Size>$7FFFFFFF then exit; //Too big for memory: OptExtractToFile
 SetLength(buffer,n.Size);
 if n.Size=0 then exit(True);
 Result:=FOptVol.ReadNode(n,0,n.Size,buffer[0])=n.Size;
end;

//Extract to a file of the computer, a piece at a time (files of any size)
function TDiscImage.OptExtractToFile(dir,entry: Integer;dest: String): Boolean;
var
 n: TODNode;
 F: TFileStream;
 b: TDIByteArray;
 pos: Int64;
 got: Integer;
begin
 Result:=False;
 n:=OptNode(dir,entry);
 if(n=nil)or(n.Kind=nkDir)then exit;
 try
  F:=TFileStream.Create(dest,fmCreate or fmShareDenyNone);
 except
  exit;
 end;
 try
  b:=nil; SetLength(b,4*1024*1024);
  pos:=0;
  Result:=True;
  while pos<n.Size do
  begin
   got:=FOptVol.ReadNode(n,pos,Length(b),b[0]);
   if got<=0 then begin Result:=False; break; end;
   F.Write(b[0],got);
   inc(pos,got);
   UpdateProgress(Format('%d%%',[Round(pos*100/Max(1,n.Size))]));
  end;
 finally
  F.Free;
 end;
end;

//Which directory node a file goes in
function TDiscImage.OptParentNode(parent: String): TODNode;
begin
 Result:=OptFind(parent);
 if(Result<>nil)and(Result.Kind<>nkDir)then Result:=nil;
end;

//A new node in a directory (an existing one with the same name is replaced)
function TDiscImage.OptNewNode(parent: TODNode;name: String;kind: TODNodeKind): TODNode;
var old: TODNode;
begin
 old:=parent.Find(name);
 if(old<>nil)and(old.Name=name)then
 begin
  parent.Children.Remove(old);
  old.Free;
 end;
 Result:=TODNode.Create(name,kind,parent);
 Result.MTime:=Now;
 FOptModified:=True;
end;

function TDiscImage.OptWrite(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
var
 p,n: TODNode;
 ofs,len: Int64;
 tmp: String;
 F: TFileStream;
begin
 Result:=-5;
 p:=OptParentNode(file_details.Parent);
 if p=nil then exit;
 if OptReadOnly(p) and(p<>FOptVol.Root)then exit;
 //A WAV in the folder of audio tracks (or on a disc of audio only): a new track
 if((p=FOptVol.Audio)or((FOptVol.Audio=nil)and(GetMinorFormatNumber=1)
    and(FOptImg.FirstDataTrack(0)<0)and(p=FOptVol.Root)))
 and(LowerCase(ExtractFileExt(file_details.Filename))='.wav')then
 begin
  tmp:=GetTempFileName('','dim');
  F:=TFileStream.Create(tmp,fmCreate);
  F.Write(buffer[0],Length(buffer));
  F.Free;
  if not ODWavData(tmp,ofs,len) then begin DeleteFile(tmp); exit(-6); end;
  n:=OptNewNode(p,file_details.Filename,nkAudio);
  n.HostFile:=tmp; n.HostOfs:=ofs; n.Size:=len+44;
 end
 else
 begin
  n:=OptNewNode(p,file_details.Filename,nkFile);
  n.Mem:=Copy(buffer);
  n.HasMem:=True;
  n.Size:=Length(buffer);
 end;
 if file_details.TimeStamp>0 then n.MTime:=file_details.TimeStamp;
 OptRefresh;
 Result:=OptIndexOf(n);
end;

//Size of a file of the computer (SizeOfFile is only in 64 bit builds)
function OptHostSize(f: String): Int64;
var sr: TSearchRec;
begin
 Result:=0;
 if FindFirst(f,faAnyFile,sr)=0 then
 begin
  Result:=sr.Size;
  FindClose(sr);
 end;
end;

//Add a file of the computer without reading it into memory
function TDiscImage.OptAddHostFile(var file_details: TDirEntry;hostfile: String): Integer;
var
 p,n: TODNode;
 ofs,len: Int64;
begin
 Result:=-5;
 p:=OptParentNode(file_details.Parent);
 if(p=nil)or(OptReadOnly(p)and(p<>FOptVol.Root))then exit;
 if((p=FOptVol.Audio)or((FOptVol.Audio=nil)and(GetMinorFormatNumber=1)
    and(FOptImg.FirstDataTrack(0)<0)and(p=FOptVol.Root)))
 and(LowerCase(ExtractFileExt(hostfile))='.wav')then
 begin
  if not ODWavData(hostfile,ofs,len) then exit(-6);
  n:=OptNewNode(p,file_details.Filename,nkAudio);
  n.HostFile:=hostfile; n.HostOfs:=ofs; n.Size:=len+44;
 end
 else
 begin
  n:=OptNewNode(p,file_details.Filename,nkFile);
  n.HostFile:=hostfile;
  n.Size:=OptHostSize(hostfile);
 end;
 n.MTime:=FileDateToDateTime(FileAge(hostfile));
 OptRefresh;
 Result:=OptIndexOf(n);
end;

//Entry number of a node in its directory
function TDiscImage.OptIndexOf(n: TODNode): Integer;
var d,e: Integer;
begin
 Result:=0;
 for d:=0 to High(FOptNodes) do
  for e:=0 to High(FOptNodes[d]) do
   if FOptNodes[d][e]=n then exit(e);
end;

function TDiscImage.OptCreateDirectory(var filename,parent,attributes: String): Integer;
var p,n: TODNode; d: Integer;
begin
 Result:=-1;
 p:=OptParentNode(parent);
 if(p=nil)or(OptReadOnly(p)and(p<>FOptVol.Root))then exit;
 if p.Find(filename)<>nil then exit(-6);
 n:=OptNewNode(p,filename,nkDir);
 OptRefresh;
 for d:=0 to High(FOptDirs) do if FOptDirs[d]=n then exit(d);
end;

function TDiscImage.OptRename(oldfilename: String;var newfilename: String): Integer;
var n,o: TODNode;
begin
 Result:=-1;
 n:=OptFind(oldfilename);
 if OptReadOnly(n) then exit;
 o:=n.Parent.Find(newfilename);
 if(o<>nil)and(o<>n)and(o.Name=newfilename)then exit(-3);
 n.Name:=newfilename;
 FOptModified:=True;
 OptRefresh;
 Result:=OptIndexOf(n);
end;

function TDiscImage.OptDelete(filename: String): Boolean;
var n: TODNode;
begin
 Result:=False;
 n:=OptFind(filename);
 if(n=nil)or(n=FOptVol.Root)then exit;
 //What is hidden can be put away too (it stays on the disc)
 if n=FOptVol.Sessions then FOptVol.Sessions:=nil
 else if n=FOptVol.Deleted then FOptVol.Deleted:=nil
 else if n=FOptVol.Unalloc then FOptVol.Unalloc:=nil
 else if n=FOptVol.Audio then FOptVol.Audio:=nil;
 if n.Parent<>nil then n.Parent.Children.Remove(n);
 n.Free;
 FOptModified:=True;
 OptRefresh;
 Result:=True;
end;

function TDiscImage.OptAttributes(filename,attributes: String): Boolean;
var n: TODNode;
begin
 Result:=False;
 n:=OptFind(filename);
 if OptReadOnly(n) then exit;
 n.Hidden:=Pos('H',attributes)>0;
 FOptModified:=True;
 OptRefresh;
 Result:=True;
end;

function TDiscImage.OptTitle(NewTitle: String): Boolean;
begin
 FOptVol.VolumeID:=NewTitle;
 OptOptions.VolumeID:=NewTitle;
 FOptModified:=True;
 OptRefresh;
 Result:=True;
end;

function TDiscImage.OptReadByte(offset: Int64): Byte;
begin
 Result:=0;
 if(FOptImg=nil)or(offset<0)then exit;
 if(offset div 2048<>FOptByteLBA)or(Length(FOptByteBuf)=0)then
 begin
  SetLength(FOptByteBuf,2048);
  FOptByteLBA:=offset div 2048;
  FOptImg.ReadData(FOptByteLBA,FOptByteBuf[0],1);
 end;
 Result:=FOptByteBuf[offset mod 2048];
end;

{-------------------------------------------------------------------------------
Look for what is hidden: earlier sessions, deleted files, data of no file
-------------------------------------------------------------------------------}
function TDiscImage.OptDeepScan(progress: TNotifyEvent): Integer;
begin
 Result:=0;
 if FOptVol=nil then exit;
 Result:=FOptVol.DeepScan(progress);
 OptRefresh;
end;

{-------------------------------------------------------------------------------
Write the image: OptOptions says how
-------------------------------------------------------------------------------}
function TDiscImage.OptSave(AFile: String;progress: TODProgress;var error: String): Boolean;
var
 o: TODBuildOptions;
 aud: TFPList;
 ext: String;
 i: Integer;
begin
 Result:=False;
 if FOptVol=nil then exit;
 o:=OptOptions;
 ext:=LowerCase(ExtractFileExt(AFile));
 o.Raw:=(ext='.cue')or(ext='.bin');
 aud:=TFPList.Create;
 try
  if o.Raw then
  begin
   //Audio tracks: in their folder, or the whole disc
   if FOptVol.Audio<>nil then aud.Assign(FOptVol.Audio.Children)
   else
    for i:=0 to FOptVol.Root.Count-1 do
     if FOptVol.Root.Child(i).Kind=nkAudio then aud.Add(FOptVol.Root.Child(i));
  end;
  Result:=ODBuild(FOptVol,aud,o,AFile,progress,error);
 finally
  aud.Free;
 end;
 if Result then
 begin
  //Open what has been written
  if o.Raw then AFile:=ChangeFileExt(AFile,'.cue');
  Result:=OptOpen(AFile);
  if Result then imagefilename:=AFile;
 end;
end;
