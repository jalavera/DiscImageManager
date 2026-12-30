{ Lists a BASIC program as DIM's file viewer does.
  basictest <file> <cbm2|cbm35|cbm7|spectrum|cpc|msx|gw|dragon|coco> [shifted]
  basictest <image> guess <path in the image>    (the dialect DIM would pick) }
program basictest;
{$MODE objFPC}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF}SysUtils, Classes, TypInfo, DiscImage, BasicListing;
var b: TDIByteArray; F: TFileStream; L: TBasicLines; d: TBasicDialect; k: Integer;
    img: TDiscImage; dir,en: Cardinal;
begin
 if ParamStr(2)='guess' then
 begin
  img:=TDiscImage.Create;
  if not img.LoadFromFile(ParamStr(1)) then halt(2);
  if not img.FileExists(ParamStr(3),dir,en) then halt(3);
  b:=nil;
  img.ExtractFile(ParamStr(3),b,en);
  d:=GuessBasicDialect(b,img.MajorFormatNumber,img.MinorFormatNumber,img.MSXDisc,
                       img.Disc[dir].Entries[en].Filetype);
  writeln(BasicDialectNames[d]);
  if d=bdNone then halt(1);
 end
 else
 begin
  F:=TFileStream.Create(ParamStr(1),fmOpenRead); SetLength(b,F.Size);
  if Length(b)>0 then F.ReadBuffer(b[0],Length(b)); F.Free;
  d:=bdNone;
  for d:=Low(TBasicDialect) to High(TBasicDialect) do
   if LowerCase(StringReplace(Copy(GetEnumName(TypeInfo(TBasicDialect),Ord(d)),3,20),'CBM','cbm',[]))=ParamStr(2) then break;
 end;
 if not ListBasic(b,d,L,ParamStr(3)='shifted') then begin writeln('not a ',BasicDialectNames[d],' program'); halt(1); end;
 for k:=0 to High(L) do writeln(BasicLineText(L[k]));
end.
