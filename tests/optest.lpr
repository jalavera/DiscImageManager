program optest;
{Optical disc images (ISO, BIN/CUE; ISO 9660, Joliet, Rock Ridge, UDF), used
 by the "Test images" workflow; opcheck.sh checks the images with xorriso,
 isoinfo, udfinfo and 7-Zip.
 Usage:
  optest new <image> <options> <folder> [<wav>...]  a new image of a folder
  optest rebuild <image> <new image> <options>
  optest append <image> <folder> [<file to delete>]  a new session
  optest ls <image> [scan]
  optest get <image> <path> <output>
  optest dump <image|bad=..|flaky=..|noisy=..> <output> [raw] [slow]
                                       read a simulated drive (bad sectors...)
 Options: iso, joliet, rr, udf=0x0102..0x0260, raw (BIN/CUE), noiso}
{$mode objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,BaseUnix,{$ENDIF} SysUtils, Classes, OpticalCore, OpticalFS, OpticalBuild, OpticalDrive;

var
 I: TODImage;
 V: TODVolume;
 err: String;

function Opts(s: String): TODBuildOptions;
var p: TStringArray; k: Integer;
begin
 Result:=ODDefaultOptions;
 Result.Joliet:=False; Result.RockRidge:=False;
 p:=s.Split(',');
 for k:=0 to High(p) do
 begin
  if p[k]='joliet' then Result.Joliet:=True;
  if p[k]='rr' then Result.RockRidge:=True;
  if p[k]='raw' then Result.Raw:=True;
  if p[k]='noiso' then Result.ISO:=False;
  if Copy(p[k],1,4)='udf=' then Result.UDFRev:=StrToInt('$'+Copy(p[k],7,4));
 end;
 Result.VolumeID:='DIMTEST';
end;

//A folder of the computer into the tree
procedure AddHost(dir: String;node: TODNode);
var
 sr: TSearchRec;
 n: TODNode;
begin
 if FindFirst(IncludeTrailingPathDelimiter(dir)+'*',faAnyFile or faSymLink,sr)=0 then
 repeat
  if(sr.Name='.')or(sr.Name='..')then continue;
  if(sr.Attr and faSymLink)<>0 then
  begin
   n:=TODNode.Create(sr.Name,nkLink,node);
   {$IFDEF UNIX}n.LinkTo:=fpReadLink(IncludeTrailingPathDelimiter(dir)+sr.Name);{$ENDIF}
  end
  else if(sr.Attr and faDirectory)<>0 then
  begin
   n:=TODNode.Create(sr.Name,nkDir,node);
   AddHost(IncludeTrailingPathDelimiter(dir)+sr.Name,n);
  end
  else
  begin
   n:=TODNode.Create(sr.Name,nkFile,node);
   n.HostFile:=IncludeTrailingPathDelimiter(dir)+sr.Name;
   n.Size:=sr.Size;
  end;
  n.MTime:=FileDateToDateTime(sr.Time);
 until FindNext(sr)<>0;
 FindClose(sr);
end;

function Find(path: String): TODNode;
var p: TStringArray; k: Integer;
begin
 Result:=V.Root;
 p:=path.Split('/');
 for k:=0 to High(p) do
  if(p[k]<>'')and(Result<>nil)then Result:=Result.Find(p[k]);
end;

procedure Dump(n: TODNode;ind: String);
var k: Integer; c: TODNode;
begin
 for k:=0 to n.Count-1 do
 begin
  c:=n.Child(k);
  Write(ind,c.Name);
  case c.Kind of
   nkDir  : Write('/');
   nkLink : Write(' -> ',c.LinkTo);
  else Write(' ',c.Size);
  end;
  if c.Damaged>0 then Write(' damaged=',c.Damaged);
  WriteLn;
  if c.Kind=nkDir then Dump(c,ind+'  ');
 end;
end;

procedure Get(path,outf: String);
var n: TODNode; F: TFileStream; b: array of Byte; pos: Int64; got: Integer;
begin
 n:=Find(path);
 if n=nil then
 begin
  //In the folders of what is hidden
  if V.Sessions<>nil then n:=V.Sessions;
  WriteLn('not found: ',path); ExitCode:=2; exit;
 end;
 F:=TFileStream.Create(outf,fmCreate);
 b:=nil; SetLength(b,1 shl 20);
 pos:=0;
 while pos<n.Size do
 begin
  got:=V.ReadNode(n,pos,Length(b),b[0]);
  if got<=0 then break;
  F.Write(b[0],got);
  inc(pos,got);
 end;
 F.Free;
end;

var
 aud: TFPList;
 k: Integer;
 n: TODNode;
 o: TODBuildOptions;
 cmd: String;
 D: TODDrive;
 P: TODDumper;
 dopt: TODDumpOptions;
begin
 cmd:=ParamStr(1);
 if cmd='dump' then
 begin
  D:=ODNewDrive('sim:'+ParamStr(2));
  if not(D.Open and D.ReadInfo)then begin WriteLn('FAIL no drive'); halt(1); end;
  P:=TODDumper.Create(D);
  dopt:=ODDefaultDump;
  dopt.Raw:=(ParamStr(4)='raw')or(ParamStr(5)='raw');
  dopt.SlowDown:=(ParamStr(4)='slow')or(ParamStr(5)='slow');
  if not P.Run(ParamStr(3),dopt,err) then begin WriteLn('FAIL ',err); ExitCode:=1; end;
  WriteLn('good ',P.State.Good,' bad ',P.State.Bad,' corrected ',P.State.Corrected);
  exit;
 end;
 I:=TODImage.Create;
 V:=TODVolume.Create(I);
 aud:=TFPList.Create;
 if cmd='new' then
 begin
  o:=Opts(ParamStr(3));
  AddHost(ParamStr(4),V.Root);
  for k:=5 to ParamCount do
  begin
   n:=TODNode.Create(ExtractFileName(ParamStr(k)),nkAudio,nil);
   n.HostFile:=ParamStr(k);
   aud.Add(n);
  end;
  if not ODBuild(V,aud,o,ParamStr(2),nil,err) then begin WriteLn('FAIL ',err); ExitCode:=1; end;
 end
 else
 begin
  if not I.Open(ParamStr(2)) then begin WriteLn('FAIL cannot open ',ParamStr(2)); halt(1); end;
  V.Read;
  if cmd='ls' then
  begin
   WriteLn(V.Description,' [',V.VolumeID,'] sessions ',I.LastSession,' tracks ',Length(I.Tracks));
   Dump(V.Root,'');
   if ParamStr(3)='scan' then V.DeepScan(nil);
   if V.Sessions<>nil then begin WriteLn(V.Sessions.Name); Dump(V.Sessions,'  '); end;
   if V.Deleted<>nil then begin WriteLn(V.Deleted.Name); Dump(V.Deleted,'  '); end;
   if V.Unalloc<>nil then begin WriteLn(V.Unalloc.Name); Dump(V.Unalloc,'  '); end;
  end
  else if cmd='get' then Get(ParamStr(3),ParamStr(4))
  else if cmd='rebuild' then
  begin
   o:=Opts(ParamStr(4));
   if V.Audio<>nil then aud.Assign(V.Audio.Children);
   if not ODBuild(V,aud,o,ParamStr(3),nil,err) then begin WriteLn('FAIL ',err); ExitCode:=1; end;
  end
  else if cmd='append' then
  begin
   o:=ODDefaultOptions;
   o.Joliet:=V.HasJoliet; o.RockRidge:=V.HasRR; o.UDFRev:=V.UDFRev;
   o.Raw:=I.IsRaw; o.Append:=True; o.VolumeID:=V.VolumeID;
   if ParamStr(4)<>'' then
   begin
    n:=Find(ParamStr(4));
    if n<>nil then begin n.Parent.Children.Remove(n); n.Free; end;
   end;
   AddHost(ParamStr(3),V.Root);
   if not ODBuild(V,nil,o,ParamStr(2),nil,err) then begin WriteLn('FAIL ',err); ExitCode:=1; end;
  end;
 end;
end.
