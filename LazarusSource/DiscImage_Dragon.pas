//++++++++++++++++++ Dragon 32/64: DragonDOS discs ++++++++++++++++++++++++++++++
{
 DragonDOS: 256 byte sectors, 18 a track on each side, numbered (LSN) by track
 and then side. Track 20 (side 0) has the bitmap (sectors 1 and 2: a set bit
 for each free sector, lowest bit first, 1440 sectors each) and 160 directory
 entries of 25 bytes (sectors 3 to 18); track 16 (side 0) is a copy of it.
 Sector 1, bytes $FC-$FF: tracks, sectors a track (18, or 36 double sided)
 and the complement of each.

 Directory entry: flags (bit 7 deleted, 5 continued: byte 24 is the next
 entry, 3 end of the directory, 1 protected, 0 a continuation entry),
 then a name (8) and extension (3) with four extents, or seven extents in a
 continuation entry; an extent is a 2 byte LSN (high byte first) and a count.
 Byte 24 of the last entry: bytes used in the last sector (0 = 256).

 Images: raw sectors (.dsk), or VDK (a 'dk' header, then the same).
}

const
 DgEntries  = 160;
 DgEntSize  = 25;

function TDiscImage.DgLSNAddr(lsn: Cardinal): Cardinal;
begin
 Result:=FDgBase+lsn*256;
end;

function TDiscImage.DgDirLSN: Cardinal;
begin
 Result:=20*FDgSPT;
end;

//Where an entry is (in the directory track, track 20)
function TDiscImage.DgEntAddr(n: Integer): Cardinal;
begin
 Result:=DgLSNAddr(DgDirLSN+2+n div 10)+(n mod 10)*DgEntSize;
end;

{-------------------------------------------------------------------------------
Identify a DragonDOS disc
-------------------------------------------------------------------------------}
function TDiscImage.ID_Dragon: Boolean;
var
 base,len : Cardinal;
 spt,trk  : Byte;
 function TryAt(b: Cardinal;s: Byte): Boolean;
 var a: Cardinal;
 begin
  Result:=False;
  a:=b+20*s*256;
  if a+256>GetDataLength then exit;
  trk:=ReadByte(a+$FC);
  if(ReadByte(a+$FD)<>s)or(ReadByte(a+$FE)<>(trk xor $FF))
  or(ReadByte(a+$FF)<>(s xor $FF))then exit;
  if(trk<=20)or(trk>80)then exit;
  if QWord(trk)*s*256>QWord(GetDataLength-b)+18*256*2 then exit; //Allow a short last track
  FDgTracks:=trk;
  FDgSPT:=s;
  Result:=True;
 end;
begin
 Result:=False;
 if FFormat<>diInvalidImg then exit;
 if GetDataLength<21*18*256 then exit;
 ResetVariables;
 base:=0;
 FDgVDK:=False;
 //VDK: 'dk' and the size of the header
 if(ReadByte(0)=Ord('d'))and(ReadByte(1)=Ord('k'))then
 begin
  base:=Read16b(2);
  if(base<12)or(base>1024)then exit;
  FDgVDK:=True;
 end
 else
  //JVC: a header of size mod 256 bytes
  base:=GetDataLength mod 256;
 if not(TryAt(base,18)or TryAt(base,36))then exit;
 FDgBase:=base;
 len:=GetDataLength;
 if len<FDgBase+FDgTracks*FDgSPT*256 then
  SetDataLength(FDgBase+FDgTracks*FDgSPT*256); //A short image is made whole
 secsize:=256;
 secspertrack:=18;
 if FDgSPT=36 then heads:=2 else heads:=1;
 FFormat:=diDragon<<4;
 if(FDgTracks>40)then inc(FFormat,2);
 if heads=2 then inc(FFormat,1);
 FPartitions[0].RootName:='1'; //Drive 1
 FPartitions[0].DirSep:=':';
 FPartitions[0].TotalSize:=FDgTracks*FDgSPT*256;
 Result:=True;
end;

{-------------------------------------------------------------------------------
The entries of a file: the first one, then the continuations
-------------------------------------------------------------------------------}
function TDiscImage.DgChain(first: Integer): TDgInts;
var n,loops: Integer; f: Byte;
begin
 Result:=nil;
 n:=first; loops:=0;
 while(n>=0)and(n<DgEntries)and(loops<DgEntries)do
 begin
  inc(loops);
  SetLength(Result,Length(Result)+1);
  Result[High(Result)]:=n;
  f:=ReadByte(DgEntAddr(n));
  if(f and $20)<>0 then n:=ReadByte(DgEntAddr(n)+24) else n:=-1;
 end;
end;

//The extents of a file: pairs of LSN and count
function TDiscImage.DgExtents(first: Integer;var lastbytes: Integer): TDgInts;
var ch: TDgInts; i,k,cnt,a,lsn: Integer;
begin
 Result:=nil;
 ch:=DgChain(first);
 lastbytes:=0;
 for i:=0 to High(ch) do
 begin
  a:=DgEntAddr(ch[i]);
  if i=0 then cnt:=4 else cnt:=7;
  for k:=0 to cnt-1 do
  begin
   if i=0 then lsn:=a+12+k*3 else lsn:=a+1+k*3;
   if ReadByte(lsn+2)>0 then
   begin
    SetLength(Result,Length(Result)+2);
    Result[High(Result)-1]:=ReadByte(lsn)*256+ReadByte(lsn+1);
    Result[High(Result)]:=ReadByte(lsn+2);
   end;
  end;
  if i=High(ch) then lastbytes:=ReadByte(a+24);
 end;
end;

function TDiscImage.DgFileLength(first: Integer): Cardinal;
var e: TDgInts; i,lb: Integer; secs: Cardinal;
begin
 e:=DgExtents(first,lb);
 secs:=0;
 i:=0;
 while i<Length(e) do begin inc(secs,e[i+1]); inc(i,2); end;
 if secs=0 then exit(0);
 if lb=0 then lb:=256;
 Result:=(secs-1)*256+lb;
end;

function TDiscImage.DgName(n: Integer): String;
var a,i: Integer; nm,ex: String;
begin
 a:=DgEntAddr(n);
 nm:=''; ex:='';
 for i:=1 to 8 do if ReadByte(a+i)>32 then nm:=nm+Chr(ReadByte(a+i));
 for i:=9 to 11 do if ReadByte(a+i)>32 then ex:=ex+Chr(ReadByte(a+i));
 Result:=nm;
 if ex<>'' then Result:=Result+'.'+ex;
end;

{-------------------------------------------------------------------------------
Read the disc
-------------------------------------------------------------------------------}
function TDiscImage.ReadDragonDisc: Boolean;
var
 n,j: Integer;
 f  : Byte;
 E  : TDirEntry;
 b  : TDIByteArray;
begin
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 FDisc[0].Directory:=FPartitions[0].RootName;
 FDisc[0].Title:='';
 FDisc[0].BeenRead:=True;
 for n:=0 to DgEntries-1 do
 begin
  f:=ReadByte(DgEntAddr(n));
  if(f and $08)<>0 then break;            //End of the directory
  if(f and $81)<>0 then continue;         //Deleted, or a continuation
  ResetDirEntry(E);
  E.Filename:=DgName(n);
  E.Parent:=FPartitions[0].RootName;
  E.Length:=DgFileLength(n);
  E.Sector:=n;                            //Its directory entry
  E.DirRef:=-1;
  if(f and $02)<>0 then E.Attributes:='L' else E.Attributes:='';
  E.ShortFileType:=Copy(E.Filename,Pos('.',E.Filename)+1,3);
  if Pos('.',E.Filename)=0 then E.ShortFileType:='';
  E.Filetype:='Data';
  //BASIC and binary files start with a header: $55, type, load, length, exec, $AA
  if E.Length>=9 then
  begin
   b:=nil;
   if ExtractDragonFile(FPartitions[0].RootName+':'+E.Filename,b,9) then
    if(b[0]=$55)and(b[8]=$AA)then
    begin
     E.LoadAddr:=b[2]*256+b[3];
     E.ExecAddr:=b[6]*256+b[7];
     case b[1] of
      1: E.Filetype:='BASIC';
      2: E.Filetype:='Binary';
     else E.Filetype:='Type '+IntToHex(b[1],2);
     end;
    end;
  end;
  j:=Length(FDisc[0].Entries);
  SetLength(FDisc[0].Entries,j+1);
  FDisc[0].Entries[j]:=E;
 end;
 ReadDragonFSM;
 Result:=True;
end;

procedure TDiscImage.ReadDragonFSM;
var l,t: Cardinal;
begin
 FPartitions[0].FreeSpace:=0;
 SetLength(free_space_map,1);
 SetLength(free_space_map[0],FDgTracks*(FDgSPT div 18));
 for t:=0 to Length(free_space_map[0])-1 do
 begin
  SetLength(free_space_map[0,t],18);
  for l:=0 to 17 do free_space_map[0,t,l]:=$FF;
 end;
 for l:=0 to FDgTracks*FDgSPT-1 do
  if DgIsFree(l) then
  begin
   inc(FPartitions[0].FreeSpace,256);
   free_space_map[0,l div 18,l mod 18]:=$00;
  end;
 for l:=0 to 17 do
 begin
  free_space_map[0,DgDirLSN div 18,l]:=$FE;
  free_space_map[0,(16*FDgSPT)div 18,l]:=$FE;
 end;
end;

{-------------------------------------------------------------------------------
The bitmap
-------------------------------------------------------------------------------}
function TDiscImage.DgIsFree(lsn: Cardinal): Boolean;
var a: Cardinal;
begin
 if lsn>=FDgTracks*FDgSPT then exit(False);
 a:=DgLSNAddr(DgDirLSN+lsn div 1440)+(lsn mod 1440)div 8;
 Result:=((ReadByte(a)shr(lsn mod 8))and 1)=1;
end;

procedure TDiscImage.DgSetFree(lsn: Cardinal;isfree: Boolean);
var a: Cardinal; v: Byte;
begin
 a:=DgLSNAddr(DgDirLSN+lsn div 1440)+(lsn mod 1440)div 8;
 v:=ReadByte(a);
 if isfree then v:=v or(1 shl(lsn mod 8)) else v:=v and not(1 shl(lsn mod 8));
 WriteByte(v,a);
end;

//After every change: track 16 is a copy of track 20
procedure TDiscImage.DgBackup;
var i: Cardinal;
begin
 for i:=0 to 18*256-1 do
  WriteByte(ReadByte(DgLSNAddr(DgDirLSN)+i),DgLSNAddr(16*FDgSPT)+i);
end;

{-------------------------------------------------------------------------------
Extract a file (only the first 'limit' bytes, if given)
-------------------------------------------------------------------------------}
function TDiscImage.ExtractDragonFile(filename: String;var buffer: TDIByteArray;
                                      limit: Cardinal=0): Boolean;
var
 dir,entry: Cardinal;
 e        : TDgInts;
 i,lb     : Integer;
 len,got,k,s: Cardinal;
begin
 Result:=False;
 buffer:=nil;
 if not FileExists(filename,dir,entry) then exit;
 len:=FDisc[dir].Entries[entry].Length;
 if(limit>0)and(limit<len)then len:=limit;
 SetLength(buffer,len);
 e:=DgExtents(FDisc[dir].Entries[entry].Sector,lb);
 got:=0;
 i:=0;
 while(i<Length(e))and(got<len)do
 begin
  for s:=0 to e[i+1]-1 do
   for k:=0 to 255 do
    if got<len then
    begin
     buffer[got]:=ReadByte(DgLSNAddr(e[i]+s)+k);
     inc(got);
    end;
  inc(i,2);
 end;
 Result:=got=len;
end;

{-------------------------------------------------------------------------------
Names: 8 characters and an extension of 3
-------------------------------------------------------------------------------}
procedure TDiscImage.DgSplitName(name: String;var nm,ex: String);
var p,i: Integer;
begin
 name:=UpperCase(name);
 for i:=1 to Length(name) do
  if(name[i]<=' ')or(name[i]>#126)or(name[i]in[':','/','\'])then name[i]:='_';
 p:=Pos('.',name);
 if p>0 then begin nm:=Copy(name,1,p-1); ex:=Copy(name,p+1,Length(name)); end
 else begin nm:=name; ex:=''; end;
 ex:=StringReplace(ex,'.','_',[rfReplaceAll]);
 nm:=LeftStr(nm,8); ex:=LeftStr(ex,3);
 if nm='' then nm:='NONAME';
end;

procedure TDiscImage.DgPutName(n: Integer;const nm,ex: String);
var a,i: Integer;
begin
 a:=DgEntAddr(n);
 for i:=1 to 11 do WriteByte(0,a+i);
 for i:=1 to Length(nm) do WriteByte(Ord(nm[i]),a+i);
 for i:=1 to Length(ex) do WriteByte(Ord(ex[i]),a+8+i);
end;

//A free directory entry (from 'from' on), -1 if there is none
function TDiscImage.DgFreeEntry(from: Integer): Integer;
var n: Integer; f: Byte;
begin
 Result:=-1;
 for n:=from to DgEntries-1 do
 begin
  f:=ReadByte(DgEntAddr(n));
  if(f and $80)<>0 then exit(n);
 end;
end;

//An entry that was 'end of directory' is used: the next one keeps the end
procedure TDiscImage.DgTakeEntry(n: Integer);
var k: Integer;
begin
 for k:=0 to DgEntSize-1 do WriteByte(0,DgEntAddr(n)+k);
end;

function TDiscImage.DgFreeSectors: Cardinal;
var l: Cardinal;
begin
 Result:=0;
 for l:=0 to FDgTracks*FDgSPT-1 do if DgIsFree(l) then inc(Result);
end;

function TDiscImage.DgSystemLSN(lsn: Cardinal): Boolean;
begin
 Result:=((lsn>=DgDirLSN)and(lsn<DgDirLSN+18))or((lsn>=16*FDgSPT)and(lsn<16*FDgSPT+18));
end;

{-------------------------------------------------------------------------------
Allocate sectors as DragonDOS 1.0 does ($CD31): a run from the sector that
would continue the file, if it is free; if not, from the tracks below the
directory (the second of two in a row with their first sector free), then above
it, and failing those the longest run in the bitmap. A run is up to 255 sectors,
and stops at the end of the bitmap sector it began in.
-------------------------------------------------------------------------------}
function TDiscImage.DgAllocate(hint: Integer;var lsn,count: Cardinal): Boolean;
var
 position,cand,run,run2,lsn2: Cardinal;
 found,down: Boolean;
 //Longest run of bytes, a nonzero one then $FF ones, in a bitmap sector
 procedure ScanBitmap(base: Cardinal;var bestrun,at: Cardinal);
 var off,start,len,best,bestoff,pos: Cardinal; v: Byte; bit: Integer;
  function BB(o: Cardinal): Byte;
  var first: Cardinal;
  begin
   Result:=0;
   first:=base+o*8;
   if(first>=FDgTracks*FDgSPT)or(o>=180)then exit;
   Result:=ReadByte(DgLSNAddr(DgDirLSN+base div 1440)+o);
   if first+8>FDgTracks*FDgSPT then
    Result:=Result and((1 shl(FDgTracks*FDgSPT-first))-1);
  end;
 begin
  best:=0; bestoff:=0;
  bestrun:=0; at:=base+1440;
  off:=0;
  while off<180 do
  begin
   start:=off; len:=1;
   v:=BB(off); inc(off);
   if v=0 then continue;
   while BB(off)=$FF do begin inc(len); inc(off); end;
   if len>best then begin best:=len; bestoff:=start; end;
  end;
  if best=0 then exit;
  v:=BB(bestoff);
  bit:=7;
  pos:=base+bestoff*8+8;
  if best=1 then
   while((v shr bit)and 1)=0 do begin dec(bit); dec(pos); end;
  while(bit>=0)and(((v shr bit)and 1)=1)do begin dec(bit); dec(pos); end;
  bestrun:=best;
  at:=pos;
 end;
begin
 Result:=False;
 position:=DgDirLSN;
 down:=True;
 found:=False;
 if hint>=0 then
 begin
  if DgIsFree(hint) then begin position:=hint; found:=True; end
  else if hint>=1440 then begin position:=1440-18; down:=False; end;
 end;
 if(not found)and down then
 begin
  //Down from the directory: the second of two tracks in a row whose first
  //sector is free, or else the lowest one found
  cand:=0;
  run:=0; //Used as 'the previous track was free'
  while(position>=18)and not found do
  begin
   dec(position,18);
   if not DgIsFree(position) then begin run:=0; continue; end;
   if run=1 then found:=True
   else begin run:=1; cand:=position; end;
  end;
  if(not found)and(run=1)then begin position:=cand; found:=True; end;
  if not found then position:=DgDirLSN;
 end;
 if not found then
 begin
  //Up, to the end of the disc
  inc(position,18);
  while(position<=2880)and not found do
   if DgIsFree(position) then found:=True else inc(position,18);
 end;
 if not found then
 begin
  //The longest run in the second, then the first, sector of the bitmap
  ScanBitmap(1440,run2,lsn2);
  position:=lsn2;
  if run2<2 then
  begin
   ScanBitmap(0,run,position);
   if(run<2)and(run<=run2)then
   begin
    position:=lsn2;
    if not DgIsFree(position) then exit;
   end;
  end;
 end;
 //Take the run
 lsn:=position;
 count:=0;
 repeat
  DgSetFree(lsn+count,False);
  inc(count);
 until(count>=255)or((lsn+count)mod 1440=0)or not DgIsFree(lsn+count);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Write a file (as DragonDOS does: $CBEC)
-------------------------------------------------------------------------------}
function TDiscImage.WriteDragonFile(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
var
 nm,ex      : String;
 ref        : Cardinal;
 needed,used,run,start,spare,spare_lsn,k: Cardinal;
 ext        : TDgInts=nil; //LSN, count
 ents       : TDgInts=nil;
 main,x,a,i,slot,ei: Integer;
 newext     : Boolean;
 hint       : Integer;
 olddisc    : TDIByteArray;
begin
 Result:=-5;
 if GetMajorFormatNumber<>diDragon then exit;
 DgSplitName(file_details.Filename,nm,ex);
 if ex<>'' then file_details.Filename:=nm+'.'+ex else file_details.Filename:=nm;
 Result:=-3;
 if FileExists(FPartitions[0].RootName+':'+file_details.Filename,ref) then exit;
 needed:=(Length(buffer)+255)div 256;
 Result:=-2;
 if DgFreeSectors<needed then exit;
 //Keep the disc as it is, in case it does not fit after all
 SetLength(olddisc,18*256);
 for k:=0 to 18*256-1 do olddisc[k]:=ReadByte(DgLSNAddr(DgDirLSN)+k);
 //The entry
 Result:=-4;
 main:=DgFreeEntry(0);
 if main<0 then exit;
 DgTakeEntry(main);
 DgPutName(main,nm,ex);
 SetLength(ents,1); ents[0]:=main;
 //The sectors, a run at a time; the next run is asked for at the sector
 //that would continue the file (as when DragonDOS writes a sector at a time)
 spare:=0; spare_lsn:=0;
 hint:=-1;
 while needed>0 do
 begin
  if not DgAllocate(hint,start,run) then
  begin
   for k:=0 to 18*256-1 do WriteByte(olddisc[k],DgLSNAddr(DgDirLSN)+k);
   Result:=-2;
   exit;
  end;
  spare_lsn:=start; spare:=run;
  while(spare>0)and(needed>0)do
  begin
   used:=needed; if used>spare then used:=spare;
   newext:=(Length(ext)=0)or(Integer(spare_lsn)<>hint);
   //A run that would overflow the extent goes in a new one
   if(not newext)and(ext[High(ext)]+used>255)then newext:=True;
   if newext then
   begin
    SetLength(ext,Length(ext)+2);
    ext[High(ext)-1]:=spare_lsn;
    ext[High(ext)]:=0;
   end;
   inc(ext[High(ext)],used);
   dec(spare,used);
   inc(spare_lsn,used);
   dec(needed,used);
   hint:=spare_lsn;
  end;
 end;
 //What was taken but not used goes back
 for k:=0 to spare-1 do if spare>0 then DgSetFree(spare_lsn+k,True);
 //Continuation entries: the first entry has 4 extents, the others 7
 x:=Length(ext)div 2;
 while x>4+7*(Length(ents)-1) do
 begin
  i:=DgFreeEntry(1);
  if i<0 then
  begin
   for k:=0 to 18*256-1 do WriteByte(olddisc[k],DgLSNAddr(DgDirLSN)+k);
   Result:=-4;
   exit;
  end;
  DgTakeEntry(i);
  WriteByte($01,DgEntAddr(i)); //Taken, so the next search finds another
  SetLength(ents,Length(ents)+1);
  ents[High(ents)]:=i;
 end;
 //The data: the bytes of the file, the rest of the last sector as it was
 k:=0;
 x:=0;
 while x<Length(ext) do
 begin
  for i:=0 to ext[x+1]-1 do
   for a:=0 to 255 do
   begin
    if k<Length(buffer) then WriteByte(buffer[k],DgLSNAddr(ext[x]+i)+a);
    inc(k);
   end;
  inc(x,2);
 end;
 //The entries
 x:=0;
 for i:=0 to High(ents) do
 begin
  a:=DgEntAddr(ents[i]);
  if i=0 then
  begin
   WriteByte(0,a);
   if Pos('L',UpperCase(file_details.Attributes))>0 then WriteByte($02,a);
   for slot:=0 to 3 do
    if x<Length(ext) then
    begin
     WriteByte(ext[x]shr 8,a+12+slot*3); WriteByte(ext[x]and $FF,a+13+slot*3); WriteByte(ext[x+1],a+14+slot*3);
     inc(x,2);
    end;
  end
  else
   for slot:=0 to 6 do
    if x<Length(ext) then
    begin
     WriteByte(ext[x]shr 8,a+1+slot*3); WriteByte(ext[x]and $FF,a+2+slot*3); WriteByte(ext[x+1],a+3+slot*3);
     inc(x,2);
    end;
  if i<High(ents) then
  begin
   WriteByte(ReadByte(a)or $20,a);
   WriteByte(ents[i+1],a+24);
  end
  else WriteByte(Length(buffer)mod 256,a+24);
 end;
 DgBackup;
 ReadDragonDisc;
 Result:=-1;
 for slot:=0 to Length(FDisc[0].Entries)-1 do
  if FDisc[0].Entries[slot].Sector=main then Result:=slot;
end;

{-------------------------------------------------------------------------------
Delete, rename, protect
-------------------------------------------------------------------------------}
function TDiscImage.DeleteDragonFile(filename: String): Boolean;
var dir,entry: Cardinal; ch,e: TDgInts; i,k,lb: Integer;
begin
 Result:=False;
 if not FileExists(filename,dir,entry) then exit;
 e:=DgExtents(FDisc[dir].Entries[entry].Sector,lb);
 i:=0;
 while i<Length(e) do
 begin
  for k:=0 to e[i+1]-1 do
   if not DgSystemLSN(e[i]+k) then DgSetFree(e[i]+k,True);
  inc(i,2);
 end;
 ch:=DgChain(FDisc[dir].Entries[entry].Sector);
 for i:=0 to High(ch) do WriteByte($81,DgEntAddr(ch[i])); //As DragonDOS KILL does
 DgBackup;
 ReadDragonDisc;
 Result:=True;
end;

function TDiscImage.RenameDragonFile(oldfilename: String;var newfilename: String): Integer;
var dir,entry,ref: Cardinal; nm,ex: String; n,slot: Integer;
begin
 Result:=-2;
 if not FileExists(oldfilename,dir,entry) then exit;
 DgSplitName(newfilename,nm,ex);
 if ex<>'' then newfilename:=nm+'.'+ex else newfilename:=nm;
 Result:=-3;
 if(UpperCase(newfilename)<>UpperCase(FDisc[dir].Entries[entry].Filename))
 and FileExists(FPartitions[0].RootName+':'+newfilename,ref) then exit;
 n:=FDisc[dir].Entries[entry].Sector;
 DgPutName(n,nm,ex);
 DgBackup;
 ReadDragonDisc;
 Result:=-1;
 for slot:=0 to Length(FDisc[0].Entries)-1 do
  if FDisc[0].Entries[slot].Sector=n then Result:=slot;
end;

function TDiscImage.UpdateDragonFileAttributes(filename,attributes: String): Boolean;
var dir,entry: Cardinal; a: Cardinal; f: Byte;
begin
 Result:=False;
 if not FileExists(filename,dir,entry) then exit;
 a:=DgEntAddr(FDisc[dir].Entries[entry].Sector);
 f:=ReadByte(a);
 if Pos('L',UpperCase(attributes))>0 then f:=f or $02 else f:=f and not $02;
 WriteByte(f,a);
 DgBackup;
 FDisc[dir].Entries[entry].Attributes:='';
 if(f and $02)<>0 then FDisc[dir].Entries[entry].Attributes:='L';
 Result:=True;
end;

{-------------------------------------------------------------------------------
A new disc: minor 0 40 tracks single sided, 1 40 double, 2 80 single, 3 80 double
-------------------------------------------------------------------------------}
function TDiscImage.FormatDragon(minor: Byte): Boolean;
var
 trk,spt: Byte;
 i,n,size: Cardinal;
 hdr: array[0..11] of Byte=($64,$6B,$0C,$00,$10,$10,$00,$00,0,0,0,0);
begin
 Result:=False;
 if minor>3 then exit;
 if minor<2 then trk:=40 else trk:=80;
 if odd(minor) then spt:=36 else spt:=18;
 ResetVariables;
 FDisc:=nil;
 size:=trk*spt*256;
 SetDataLength(0);
 SetDataLength(12+size);
 hdr[8]:=trk;
 hdr[9]:=spt div 18;
 for i:=0 to 11 do WriteByte(hdr[i],i);
 for i:=12 to 12+size-1 do WriteByte($E5,i); //As DragonDOS formats
 FDgBase:=12; FDgTracks:=trk; FDgSPT:=spt; FDgVDK:=True;
 //Directory track: bitmap, geometry, empty entries
 for i:=0 to 18*256-1 do WriteByte(0,DgLSNAddr(DgDirLSN)+i);
 WriteByte(trk,DgLSNAddr(DgDirLSN)+$FC);
 WriteByte(spt,DgLSNAddr(DgDirLSN)+$FD);
 WriteByte(trk xor $FF,DgLSNAddr(DgDirLSN)+$FE);
 WriteByte(spt xor $FF,DgLSNAddr(DgDirLSN)+$FF);
 for n:=0 to DgEntries-1 do WriteByte($89,DgEntAddr(n));
 //Every sector is free, but the directory track and its copy (side 0)
 for i:=0 to trk*spt-1 do
  DgSetFree(i,not(((i>=DgDirLSN)and(i<DgDirLSN+18))or((i>=16*spt)and(i<16*spt+18))));
 DgBackup;
 if IDImage then
 begin
  ReadImage;
  Result:=True;
  imagefilename:='Untitled.'+FormatExt;
 end;
end;

function TDiscImage.DragonReport: TStringList;
begin
 Result:=TStringList.Create;
 Result.Add('DragonDOS');
 Result.Add('Tracks: '+IntToStr(FDgTracks));
 Result.Add('Sides: '+IntToStr(FDgSPT div 18));
 if FDgVDK then Result.Add('Image: VDK') else Result.Add('Image: raw sectors');
 Result.Add('Disc Size: '+IntToStr(FPartitions[0].TotalSize)+' bytes');
 Result.Add('Free Space: '+IntToStr(FPartitions[0].FreeSpace)+' bytes');
end;

{-------------------------------------------------------------------------------
Make the image a VDK (with its header), or raw sectors
-------------------------------------------------------------------------------}
procedure TDiscImage.DgSetVDK(vdk: Boolean);
var
 data: TDIByteArray=nil;
 i,n : Cardinal;
 hdr : array[0..11] of Byte=($64,$6B,$0C,$00,$10,$10,$00,$00,0,0,0,0);
begin
 if vdk=FDgVDK then exit;
 n:=FDgTracks*FDgSPT*256;
 SetLength(data,n);
 for i:=0 to n-1 do data[i]:=ReadByte(FDgBase+i);
 if vdk then
 begin
  hdr[8]:=FDgTracks;
  hdr[9]:=FDgSPT div 18;
  SetDataLength(12+n);
  for i:=0 to 11 do WriteByte(hdr[i],i);
  FDgBase:=12;
 end
 else
 begin
  SetDataLength(n);
  FDgBase:=0;
 end;
 for i:=0 to n-1 do WriteByte(data[i],FDgBase+i);
 FDgVDK:=vdk;
end;
