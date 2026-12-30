//++++++++++++++++++ MSX and Dragon/CoCo cassettes (.cas) ++++++++++++++++++++++
{
 MSX .cas: blocks, each after the mark 1F A6 DE BA CC 13 7D 74 (at a multiple of
 8 bytes). A file is a header block (ten bytes of its type: D3 BASIC, EA ASCII,
 D0 binary; then a name of 6) and its data: one block for BASIC (the program) and
 binary (start, end, exec and the bytes), and blocks of 256 for ASCII, up to the
 one with a 1A (end of file). Other blocks (custom loaders) are kept as they are.
 Files come out as an MSX disc has them: FF and the program for BASIC, FE, the
 addresses and the bytes for binary, the text for ASCII.

 Dragon (and CoCo) .cas: the bytes of the tape: a leader of 55s, then blocks of
 3C, type (00 name, 01 data, FF end), length, data and a checksum (of type,
 length and data). The name block: name (8), file type (0 BASIC, 1 data, 2
 machine code), ASCII flag, gap flag, exec and load addresses. BASIC and machine
 code come out with a DragonDOS header (55, type, load, length, exec, AA).
}

const
 MSXCasMark: array[0..7] of Byte=($1F,$A6,$DE,$BA,$CC,$13,$7D,$74);

function TDiscImage.CasIsMSX: Boolean;
begin
 Result:=GetMajorFormatNumber=diMSX;
end;

function TDiscImage.CasIsTape: Boolean;
begin
 Result:=(GetMajorFormatNumber=diMSX)or((GetMajorFormatNumber=diDragon)and(GetMinorFormatNumber=4));
end;

//The MSX blocks of the image
procedure TDiscImage.CasMSXBlocks(var blocks: TDIByteArrayList);
var
 i,j,start: Integer;
 marks: array of Integer=nil;
 function MarkAt(p: Integer): Boolean;
 var k: Integer;
 begin
  Result:=p+8<=GetDataLength;
  if Result then
   for k:=0 to 7 do if ReadByte(p+k)<>MSXCasMark[k] then exit(False);
 end;
begin
 blocks:=nil;
 i:=0;
 while i+8<=GetDataLength do
 begin
  if MarkAt(i) then begin SetLength(marks,Length(marks)+1); marks[High(marks)]:=i; inc(i,8); end
  else inc(i);
 end;
 for i:=0 to High(marks) do
 begin
  start:=marks[i]+8;
  if i<High(marks) then j:=marks[i+1] else j:=GetDataLength;
  SetLength(blocks,Length(blocks)+1);
  SetLength(blocks[High(blocks)],j-start);
  for j:=0 to Length(blocks[High(blocks)])-1 do blocks[High(blocks)][j]:=ReadByte(start+j);
 end;
end;

//The Dragon blocks: type, then the data
procedure TDiscImage.CasDragonBlocks(var blocks: TDIByteArrayList);
var p,len,k,sum: Integer; t: Byte;
begin
 blocks:=nil;
 FCasBad:=0;
 p:=0;
 while p<GetDataLength do
 begin
  if ReadByte(p)<>$3C then begin inc(p); continue; end;
  //A sync byte: is there a block here?
  if p+3>GetDataLength then break;
  t:=ReadByte(p+1);
  len:=ReadByte(p+2);
  if not(t in[0,1,$FF])or(p+3+len+1>GetDataLength)then begin inc(p); continue; end;
  //After a leader only (a 3C in the data of a block is not a block)
  if(p>0)and(ReadByte(p-1)<>$55)then begin inc(p); continue; end;
  sum:=t+len;
  for k:=0 to len-1 do inc(sum,ReadByte(p+3+k));
  if(sum and $FF)<>ReadByte(p+3+len) then inc(FCasBad);
  SetLength(blocks,Length(blocks)+1);
  SetLength(blocks[High(blocks)],len+1);
  blocks[High(blocks)][0]:=t;
  for k:=0 to len-1 do blocks[High(blocks)][k+1]:=ReadByte(p+3+k);
  p:=p+3+len+1;
 end;
end;

{-------------------------------------------------------------------------------
Identify a tape
-------------------------------------------------------------------------------}
function TDiscImage.ID_Cas: Boolean;
var i,p: Integer; ok: Boolean; sum,k: Integer;
begin
 Result:=False;
 if FFormat<>diInvalidImg then exit;
 if GetDataLength<16 then exit;
 ResetVariables;
 //MSX: starts with the mark
 ok:=True;
 for i:=0 to 7 do if ReadByte(i)<>MSXCasMark[i] then ok:=False;
 if ok then
 begin
  FFormat:=diMSX<<4;
  Result:=True;
 end
 else
 begin
  //Dragon/CoCo: a leader, then a name block (00, length 15) with a good checksum
  p:=0;
  while(p<GetDataLength)and(p<4096)and(ReadByte(p)=$55)do inc(p);
  if(p>=8)and(p+3+15+1<=GetDataLength)and(ReadByte(p)=$3C)and(ReadByte(p+1)=0)
  and(ReadByte(p+2)=15)then
  begin
   sum:=15;
   for k:=0 to 14 do inc(sum,ReadByte(p+3+k));
   if(sum and $FF)=ReadByte(p+18) then
   begin
    FFormat:=diDragon<<4+4;
    Result:=True;
   end;
  end;
 end;
 if Result then
 begin
  FPartitions[0].RootName:='CAS';
  FPartitions[0].DirSep:=':';
  FPartitions[0].TotalSize:=GetDataLength;
 end;
end;

{-------------------------------------------------------------------------------
Files of the tape
-------------------------------------------------------------------------------}
procedure TDiscImage.CasDecode;
var
 blocks: TDIByteArrayList;
 i,j,k,n,s,e,x: Integer;
 typ   : Byte;
 nm    : String;
 d     : TDIByteArray;
 procedure Add(const name: String;kind: Byte;const data: TDIByteArray;first,count: Integer;l,x: Cardinal);
 var q: Integer;
 begin
  q:=Length(FCasFiles);
  SetLength(FCasFiles,q+1);
  FCasFiles[q].Name:=name;
  FCasFiles[q].Kind:=kind;
  FCasFiles[q].Data:=data;
  FCasFiles[q].First:=first;
  FCasFiles[q].Count:=count;
  FCasFiles[q].Load:=l;
  FCasFiles[q].Exec:=x;
 end;
 function Name6(const b: TDIByteArray;at,len: Integer): String;
 var q: Integer;
 begin
  Result:='';
  for q:=at to at+len-1 do
   if q<Length(b) then
    if(b[q]>=32)and(b[q]<127)then Result:=Result+Chr(b[q]) else Result:=Result+'?';
  Result:=TrimRight(Result);
 end;
 function AllAre(const b: TDIByteArray;v: Byte): Boolean;
 var q: Integer;
 begin
  Result:=Length(b)>=16;
  for q:=0 to 9 do if Result and(b[q]<>v)then Result:=False;
 end;
begin
 FCasFiles:=nil;
 if CasIsMSX then
 begin
  CasMSXBlocks(blocks);
  i:=0;
  while i<Length(blocks) do
  begin
   typ:=0;
   if AllAre(blocks[i],$D3) then typ:=1        //BASIC
   else if AllAre(blocks[i],$EA) then typ:=2   //ASCII
   else if AllAre(blocks[i],$D0) then typ:=3;  //Binary
   if(typ=0)or(i+1>=Length(blocks))then
   begin
    //A block of its own (a custom loader, or a header without its data)
    Add('Block '+IntToStr(i+1),0,blocks[i],i,1,0,0);
    inc(i);
    continue;
   end;
   nm:=Name6(blocks[i],10,6);
   if nm='' then nm:='NONAME';
   case typ of
    1: begin //BASIC: FF, then the program (to its end: a link of 0000)
        d:=nil;
        SetLength(d,Length(blocks[i+1])+1);
        d[0]:=$FF;
        for j:=0 to Length(blocks[i+1])-1 do d[j+1]:=blocks[i+1][j];
        //Trim the padding after the end of the program
        k:=1; n:=Length(d);
        while(k+1<Length(d))do
        begin
         j:=d[k]+d[k+1]*256;
         if j=0 then begin n:=k+2; break; end;
         //Follow the line links (addresses from &H8001)
         if(j<$8001)or(j-$8000>=Length(d))or(j-$8000<=k)then break;
         k:=j-$8000;
        end;
        SetLength(d,n);
        Add(nm,1,d,i,2,$8001,0);
        inc(i,2);
       end;
    3: begin //Binary: FE, start, end, exec and the bytes
        d:=nil;
        if Length(blocks[i+1])>=6 then
        begin
         s:=blocks[i+1][0]+blocks[i+1][1]*256;
         e:=blocks[i+1][2]+blocks[i+1][3]*256;
         x:=blocks[i+1][4]+blocks[i+1][5]*256;
         n:=e-s+1;
         if(n<0)or(n>Length(blocks[i+1])-6)then n:=Length(blocks[i+1])-6;
         SetLength(d,7+n);
         d[0]:=$FE;
         for j:=0 to 5 do d[1+j]:=blocks[i+1][j];
         for j:=0 to n-1 do d[7+j]:=blocks[i+1][6+j];
        end
        else begin s:=0; x:=0; end;
        Add(nm,3,d,i,2,s,x);
        inc(i,2);
       end;
    2: begin //ASCII: blocks to the one with 1A
        d:=nil;
        j:=i+1;
        k:=0;
        while j<Length(blocks) do
        begin
         n:=0;
         while(n<Length(blocks[j]))and(blocks[j][n]<>$1A)do inc(n);
         SetLength(d,Length(d)+n);
         Move(blocks[j][0],d[Length(d)-n],n);
         inc(j);
         if n<Length(blocks[j-1]) then break;
        end;
        Add(nm,2,d,i,j-i,0,0);
        i:=j;
       end;
   end;
  end;
 end
 else
 begin
  CasDragonBlocks(blocks);
  i:=0;
  while i<Length(blocks) do
  begin
   if(blocks[i][0]=0)and(Length(blocks[i])>=16)then
   begin
    //A name block, then data blocks to the end block
    nm:=Name6(blocks[i],1,8);
    if nm='' then nm:='NONAME';
    typ:=blocks[i][9];
    s:=blocks[i][14]*256+blocks[i][15];      //Load
    x:=blocks[i][12]*256+blocks[i][13];      //Exec
    d:=nil;
    j:=i+1;
    while(j<Length(blocks))and(blocks[j][0]=1)do
    begin
     n:=Length(d);
     SetLength(d,n+Length(blocks[j])-1);
     for k:=1 to Length(blocks[j])-1 do d[n+k-1]:=blocks[j][k];
     inc(j);
    end;
    if(j<Length(blocks))and(blocks[j][0]=$FF)then inc(j);
    Add(nm,typ+1,d,i,j-i,s,x);
    FCasFiles[High(FCasFiles)].Ascii:=blocks[i][10]<>0;
    FCasFiles[High(FCasFiles)].Gaps:=blocks[i][11]<>0;
    i:=j;
   end
   else
   begin
    d:=Copy(blocks[i],1,Length(blocks[i])-1);
    Add('Block '+IntToStr(i+1),0,d,i,1,0,0);
    FCasFiles[High(FCasFiles)].Raw:=blocks[i][0];
    inc(i);
   end;
  end;
 end;
end;

//A file as it comes out (with the header a disc file has)
function TDiscImage.CasFileData(i: Integer): TDIByteArray;
var n: Integer;
begin
 Result:=FCasFiles[i].Data;
 if CasIsMSX then exit;
 //Dragon BASIC (0) and machine code (2): a DragonDOS header
 if(FCasFiles[i].Kind in[1,3])and not FCasFiles[i].Ascii then
 begin
  n:=Length(FCasFiles[i].Data);
  Result:=nil;
  SetLength(Result,9+n);
  Result[0]:=$55;
  if FCasFiles[i].Kind=1 then Result[1]:=1 else Result[1]:=2;
  if(FCasFiles[i].Kind=1)and(FCasFiles[i].Load=0)then
  begin
   Result[2]:=$24; Result[3]:=$01; Result[6]:=$8B; Result[7]:=$8D;
  end
  else
  begin
   Result[2]:=FCasFiles[i].Load shr 8; Result[3]:=FCasFiles[i].Load and $FF;
   Result[6]:=FCasFiles[i].Exec shr 8; Result[7]:=FCasFiles[i].Exec and $FF;
  end;
  Result[4]:=n shr 8; Result[5]:=n and $FF;
  Result[8]:=$AA;
  if n>0 then Move(FCasFiles[i].Data[0],Result[9],n);
 end;
end;

function TDiscImage.ReadCasTape: Boolean;
var i,k: Integer; E: TDirEntry; base: String;
const
 MSXKinds: array[0..3] of String=('Data block','BASIC','ASCII','Binary');
 DgKinds : array[0..3] of String=('Data block','BASIC','Data','Machine code');
begin
 CasDecode;
 FDisc:=nil;
 SetLength(FDisc,1);
 ResetDir(FDisc[0]);
 FDisc[0].Directory:=FPartitions[0].RootName;
 FDisc[0].BeenRead:=True;
 FHasDirs:=False;
 free_space_map:=nil;
 FPartitions[0].FreeSpace:=0;
 for i:=0 to High(FCasFiles) do
 begin
  ResetDirEntry(E);
  base:=FCasFiles[i].Name;
  E.Filename:=base;
  k:=1;
  while(k<100)and(FileExistsInTape(E.Filename,i))do
  begin
   inc(k);
   E.Filename:=base+' #'+IntToStr(k);
  end;
  E.Parent:=FPartitions[0].RootName;
  E.DirRef:=-1;
  E.Length:=Length(CasFileData(i));
  E.LoadAddr:=FCasFiles[i].Load;
  E.ExecAddr:=FCasFiles[i].Exec;
  E.Sector:=i;
  if CasIsMSX then E.Filetype:=MSXKinds[FCasFiles[i].Kind and 3]
  else
  begin
   E.Filetype:=DgKinds[FCasFiles[i].Kind and 3];
   if FCasFiles[i].Ascii and(FCasFiles[i].Kind>0)then E.Filetype:=E.Filetype+' (ASCII)';
  end;
  E.ShortFileType:=E.Filetype;
  SetLength(FDisc[0].Entries,i+1);
  FDisc[0].Entries[i]:=E;
 end;
 Result:=True;
end;

function TDiscImage.FileExistsInTape(const name: String;upto: Integer): Boolean;
var j: Integer;
begin
 Result:=False;
 for j:=0 to upto-1 do
  if(j<Length(FDisc[0].Entries))and(UpperCase(FDisc[0].Entries[j].Filename)=UpperCase(name))then
   exit(True);
end;

function TDiscImage.CasIndex(filename: String): Integer;
var dir,entry: Cardinal;
begin
 Result:=-1;
 if FileExists(filename,dir,entry) then Result:=FDisc[dir].Entries[entry].Sector;
end;

function TDiscImage.ExtractCasFile(filename: String;var buffer: TDIByteArray): Boolean;
var i: Integer;
begin
 Result:=False;
 buffer:=nil;
 i:=CasIndex(filename);
 if i<0 then exit;
 buffer:=CasFileData(i);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Make the tape again from the list of files
-------------------------------------------------------------------------------}
procedure TDiscImage.CasRebuild;
var
 out  : TDIByteArray=nil;
 i,j,k,n: Integer;
 hdr  : TDIByteArray;
 procedure Put(b: Byte);
 begin
  if n>=Length(out) then SetLength(out,Length(out)+65536);
  out[n]:=b; inc(n);
 end;
 procedure MSXBlock(const b: TDIByteArray;pad: Byte);
 var q: Integer;
 begin
  while(n mod 8)<>0 do Put(pad);
  for q:=0 to 7 do Put(MSXCasMark[q]);
  for q:=0 to Length(b)-1 do Put(b[q]);
 end;
 procedure DgBlock(t: Byte;const b: TDIByteArray;from,len: Integer;leader: Integer);
 var q,sum: Integer;
 begin
  for q:=1 to leader do Put($55);
  Put($3C); Put(t); Put(len);
  sum:=t+len;
  for q:=0 to len-1 do begin Put(b[from+q]); inc(sum,b[from+q]); end;
  Put(sum and $FF);
  Put($55);
 end;
 function MSXHeader(t: Byte;const name: String): TDIByteArray;
 var q: Integer;
 begin
  Result:=nil;
  SetLength(Result,16);
  for q:=0 to 9 do Result[q]:=t;
  for q:=0 to 5 do
   if q<Length(name) then Result[10+q]:=Ord(name[q+1]) else Result[10+q]:=32;
 end;
var
 d,blk: TDIByteArray;
 nm   : String;
begin
 n:=0;
 for i:=0 to High(FCasFiles) do
 begin
  d:=FCasFiles[i].Data;
  if CasIsMSX then
   case FCasFiles[i].Kind of
    0: MSXBlock(d,0);
    1: begin //BASIC: the program without its FF
        MSXBlock(MSXHeader($D3,FCasFiles[i].Name),0);
        MSXBlock(Copy(d,1,Length(d)),0);
       end;
    3: begin //Binary: the addresses and the bytes, without the FE
        MSXBlock(MSXHeader($D0,FCasFiles[i].Name),0);
        MSXBlock(Copy(d,1,Length(d)),0);
       end;
    2: begin //ASCII: blocks of 256, padded with 1A (always one with a 1A)
        MSXBlock(MSXHeader($EA,FCasFiles[i].Name),0);
        j:=0;
        repeat
         blk:=nil;
         SetLength(blk,256);
         for k:=0 to 255 do
          if j+k<Length(d) then blk[k]:=d[j+k] else blk[k]:=$1A;
         MSXBlock(blk,$1A);
         inc(j,256);
        until j>Length(d);
       end;
   end
  else
  begin
   if FCasFiles[i].Kind=0 then
   begin
    blk:=nil;
    SetLength(blk,Length(d)+1);
    blk[0]:=FCasFiles[i].Raw;
    DgBlock(FCasFiles[i].Raw,d,0,Length(d),128);
    continue;
   end;
   //Name block
   hdr:=nil;
   SetLength(hdr,15);
   nm:=UpperCase(FCasFiles[i].Name);
   for k:=0 to 7 do if k<Length(nm) then hdr[k]:=Ord(nm[k+1]) else hdr[k]:=32;
   hdr[8]:=FCasFiles[i].Kind-1;
   if FCasFiles[i].Ascii then hdr[9]:=$FF;
   if FCasFiles[i].Gaps then hdr[10]:=$FF;
   hdr[11]:=FCasFiles[i].Exec shr 8; hdr[12]:=FCasFiles[i].Exec and $FF;
   hdr[13]:=FCasFiles[i].Load shr 8; hdr[14]:=FCasFiles[i].Load and $FF;
   DgBlock(0,hdr,0,15,128);
   //Data blocks of 255, after a leader
   j:=0;
   k:=128;
   while j<Length(d) do
   begin
    if Length(d)-j>255 then DgBlock(1,d,j,255,k) else DgBlock(1,d,j,Length(d)-j,k);
    inc(j,255);
    k:=0;
   end;
   DgBlock($FF,d,0,0,0);
  end;
 end;
 SetLength(out,n);
 SetDataLength(n);
 for i:=0 to n-1 do WriteByte(out[i],i);
 FPartitions[0].TotalSize:=n;
end;

{-------------------------------------------------------------------------------
Change the files
-------------------------------------------------------------------------------}
function TDiscImage.WriteCasFile(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
var
 i,n,len: Integer;
 f      : TCasFile;
 nm     : String;
begin
 Result:=-5;
 f:=Default(TCasFile);
 nm:=file_details.Filename;
 if Pos('.',nm)>0 then nm:=Copy(nm,1,Pos('.',nm)-1); //No extensions on tape
 if CasIsMSX then nm:=LeftStr(nm,6) else nm:=UpperCase(LeftStr(nm,8));
 f.Name:=nm;
 if CasIsMSX then
 begin
  //As an MSX disc has it: FF BASIC, FE binary, anything else ASCII
  if(Length(buffer)>0)and(buffer[0]=$FF)then f.Kind:=1
  else if(Length(buffer)>=7)and(buffer[0]=$FE)then
  begin
   f.Kind:=3;
   f.Load:=buffer[1]+buffer[2]*256;
   f.Exec:=buffer[5]+buffer[6]*256;
  end
  else f.Kind:=2;
  f.Data:=Copy(buffer,0,Length(buffer));
 end
 else
 begin
  //A DragonDOS header: BASIC or machine code; anything else is data
  if(Length(buffer)>=9)and(buffer[0]=$55)and(buffer[8]=$AA)and(buffer[1]in[1,2])then
  begin
   len:=buffer[4]*256+buffer[5];
   if len>Length(buffer)-9 then len:=Length(buffer)-9;
   if buffer[1]=1 then f.Kind:=1 else f.Kind:=3;
   f.Load:=buffer[2]*256+buffer[3];
   f.Exec:=buffer[6]*256+buffer[7];
   if f.Kind=1 then begin f.Load:=0; f.Exec:=0; end;
   f.Data:=Copy(buffer,9,len);
  end
  else
  begin
   f.Kind:=2;
   f.Ascii:=True;
   f.Data:=Copy(buffer,0,Length(buffer));
  end;
 end;
 n:=Length(FCasFiles);
 SetLength(FCasFiles,n+1);
 FCasFiles[n]:=f;
 CasRebuild;
 ReadCasTape;
 file_details.Filename:=FDisc[0].Entries[n].Filename;
 Result:=n;
end;

function TDiscImage.DeleteCasFile(filename: String): Boolean;
var i,j: Integer;
begin
 Result:=False;
 i:=CasIndex(filename);
 if i<0 then exit;
 for j:=i to High(FCasFiles)-1 do FCasFiles[j]:=FCasFiles[j+1];
 SetLength(FCasFiles,Length(FCasFiles)-1);
 CasRebuild;
 ReadCasTape;
 Result:=True;
end;

function TDiscImage.RenameCasFile(oldfilename: String;var newfilename: String): Integer;
var i: Integer;
begin
 Result:=-1;
 i:=CasIndex(oldfilename);
 if i<0 then exit;
 if CasIsMSX then newfilename:=LeftStr(newfilename,6)
             else newfilename:=UpperCase(LeftStr(newfilename,8));
 FCasFiles[i].Name:=newfilename;
 CasRebuild;
 ReadCasTape;
 newfilename:=FDisc[0].Entries[i].Filename;
 Result:=i;
end;

//Move a file one place up or down the tape
function TDiscImage.MoveCasFile(i,dir: Integer): Boolean;
var f: TCasFile;
begin
 Result:=False;
 if(i<0)or(i+dir<0)or(i+dir>High(FCasFiles))then exit;
 f:=FCasFiles[i];
 FCasFiles[i]:=FCasFiles[i+dir];
 FCasFiles[i+dir]:=f;
 CasRebuild;
 ReadCasTape;
 Result:=True;
end;

function TDiscImage.FormatCas(msx: Boolean): Boolean;
begin
 ResetVariables;
 FDisc:=nil;
 FCasFiles:=nil;
 if msx then FFormat:=diMSX<<4 else FFormat:=diDragon<<4+4;
 FPartitions[0].RootName:='CAS';
 FPartitions[0].DirSep:=':';
 SetDataLength(0);
 Result:=ReadCasTape;
 imagefilename:='Untitled.cas';
end;

function TDiscImage.CasReport: TStringList;
begin
 Result:=TStringList.Create;
 if CasIsMSX then Result.Add('MSX tape (CAS)') else Result.Add('Dragon/CoCo tape (CAS)');
 Result.Add('Files: '+IntToStr(Length(FCasFiles)));
 if(not CasIsMSX)and(FCasBad>0)then Result.Add('Blocks with a bad checksum: '+IntToStr(FCasBad));
end;
