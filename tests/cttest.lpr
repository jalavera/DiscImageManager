program cttest;
{$mode objfpc}{$H+}
uses SysUtils, Classes, DiscImage;
var I: TDiscImage; f: TFileStream; b: TDIByteArray; k: Integer;
begin
 I:=TDiscImage.Create;
 Write(ExtractFileName(ParamStr(1)),': load=',I.LoadFromFile(ParamStr(1)),' fmt="',I.FormatString,'" container=',I.ContainerKind);
 WriteLn(' files=',Length(I.Disc[0].Entries),' imd=',I.CanSaveIMD,' cfi=',I.CanSaveCFI);
 if ParamCount>=2 then
  for k:=2 to ParamCount do
   WriteLn('  save ',ExtractFileName(ParamStr(k)),' ',I.SaveToFile(ParamStr(k)));
end.
