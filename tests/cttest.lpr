program cttest;
{$mode objfpc}{$H+}
uses SysUtils, Classes, DiscImage;
var I: TDiscImage; f: TFileStream; b: TDIByteArray; k,t,s: Integer; nb: Boolean=False; g: String;
begin
 I:=TDiscImage.Create;
 Write(ExtractFileName(ParamStr(1)),': load=',I.LoadFromFile(ParamStr(1)),' fmt="',I.FormatString,'" container=',I.ContainerKind);
 if Length(I.Disc)>0 then Write(' files=',Length(I.Disc[0].Entries)) else Write(' files=-');
 WriteLn(' imd=',I.CanSaveIMD,' cfi=',I.CanSaveCFI,'');
 if GetEnvironmentVariable('CTDUMP')<>'' then
  for t:=0 to Length(I.ContainerTracks)-1 do
  begin
   Write(' c',I.ContainerTracks[t].cyl,'h',I.ContainerTracks[t].head,':');
   for s:=0 to Length(I.ContainerTracks[t].secs)-1 do
    with I.ContainerTracks[t].secs[s] do
     Write(' ',id,'/',cyl,'.',head,'/',size,'/',flags,'@',ofs);
   WriteLn;
  end;
 //CTREBUILD: rebuild the boot sector of an unrecognised DOS floppy
 if(GetEnvironmentVariable('CTREBUILD')<>'')and(I.FormatString='')then
 begin
  g:=I.CanRebuildDOSBoot(nb);
  Write('  rebuild "',g,'" noboot=',nb);
  if g<>'' then
  begin
   Write(' ',I.RebuildDOSBoot,' fmt="',I.FormatString,'"');
   if Length(I.Disc)>0 then Write(' files=',Length(I.Disc[0].Entries));
  end;
  WriteLn;
 end;
 if(GetEnvironmentVariable('CTLIST')<>'')and(Length(I.Disc)>0)then
  for k:=0 to Length(I.Disc[0].Entries)-1 do
   WriteLn('   ',I.Disc[0].Entries[k].Filename,' ',I.Disc[0].Entries[k].Length);
 if ParamCount>=2 then
  for k:=2 to ParamCount do
   WriteLn('  save ',ExtractFileName(ParamStr(k)),' ',I.SaveToFile(ParamStr(k)));
end.
