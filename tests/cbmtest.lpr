{ Tests for the Commodore disc tools and G64 (checked by cbmcheck.sh with c1541).
  cbmtest open   <image> <out>        open, save as out (any format by extension)
  cbmtest edit   <image> <out>        delete the first file, add NEWFILE (4000 bytes)
  cbmtest move   <image> <out>        last entry to the top, a separator at 1
  cbmtest valid  <image> [fix] [out]  report problems (exit code: how many)     }
program cbmtest; {$MODE objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF}Classes, SysUtils, DiscImage;
var d: TDiscImage; E: TDirEntry; b: TDIByteArray; i,n: Integer; rep: TStringList;
    cmd: String;
begin
 cmd:=ParamStr(1);
 d:=TDiscImage.Create;
 if not d.LoadFromFile(ParamStr(2)) then begin writeln('cannot load'); halt(100); end;
 writeln('format ',d.FormatString,', container ',d.ContainerKind);
 if cmd='edit' then
 begin
  if not d.DeleteFile(d.Disc[0].Directory+d.DirSep+d.Disc[0].Entries[0].Filename) then halt(101);
  b:=nil; SetLength(b,4000); for i:=0 to 3999 do b[i]:=(i*31)AND $FF;
  E:=Default(TDirEntry); E.Filename:='NEWFILE'; E.Parent:=d.Disc[0].Directory;
  E.Length:=4000; E.ShortFileType:='PRG';
  if d.WriteFile(E,b)<0 then halt(102);
 end;
 if cmd='move' then
 begin
  n:=Length(d.Disc[0].Entries);
  if not d.CDRMoveEntry(0,n-1,0) then halt(103);
  if not d.CDRInsertSeparator(0,1,'----------------') then halt(104);
 end;
 if cmd='valid' then
 begin
  rep:=TStringList.Create;
  n:=d.CDRValidate(ParamStr(3)='fix',rep);
  for i:=0 to rep.Count-1 do writeln('  ',rep[i]);
  if(ParamStr(3)='fix')and(ParamStr(4)<>'')then d.SaveToFile(ParamStr(4));
  halt(n);
 end;
 if not d.SaveToFile(ParamStr(3)) then halt(105);
end.
