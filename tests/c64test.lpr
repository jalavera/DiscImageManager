program c64test;
{Commodore 1541/1571/1581 tests, used by the "Test images" workflow.
 Writes images and the original data of every file into the folder given,
 so that c64check.sh can check them with VICE's c1541 (and d81check.py).
 Usage: c64test <folder>}
{$mode objfpc}{$H+}
uses SysUtils, Classes, DiscImage;
var
 Dir : String;
 Fail: Boolean=False;

procedure Check(ok: Boolean;what: String);
begin
 if ok then WriteLn('  ok   ',what)
 else begin WriteLn('  FAIL ',what); Fail:=True; end;
end;

function Data(len,seed: Integer): TDIByteArray;
var i: Integer;
begin
 Result:=nil;
 SetLength(Result,len);
 RandSeed:=seed;
 for i:=0 to len-1 do Result[i]:=Random(256);
 if len>=2 then begin Result[0]:=$01; Result[1]:=$08; end;
end;

procedure Save(name: String;const b: TDIByteArray);
var F: TFileStream;
begin
 F:=TFileStream.Create(Dir+name,fmCreate);
 if Length(b)>0 then F.Write(b[0],Length(b));
 F.Free;
end;

function Put(I: TDiscImage;parent,name: String;const b: TDIByteArray): Integer;
var e: TDirEntry; x: TDIByteArray;
begin
 x:=b;
 ResetDirEntry(e);
 e.Filename:=name; e.ShortFileType:='PRG'; e.Parent:=parent; e.Length:=Length(x);
 Result:=I.WriteFile(e,x);
end;

{Add, delete, rename and lock on a new image of each type, then convert}
procedure Basic(minor: Byte;ext: String);
var I: TDiscImage; b: TDIByteArray; n: String; sk,k: Integer;
const sizes: array[0..6] of Integer=(1,253,254,255,508,1000,20000);
begin
 WriteLn('== basic ',ext);
 I:=TDiscImage.Create;
 Check(I.FormatFDD(diCommodore,minor),'format');
 for k:=0 to High(sizes) do
 begin
  b:=Data(sizes[k],k+1);
  Save('basic_'+ext+'_'+IntToStr(sizes[k])+'.bin',b);
  Check(Put(I,'$','FILE '+IntToStr(sizes[k]),b)>=0,'write '+IntToStr(sizes[k])+' bytes');
 end;
 Check(Put(I,'$','DELME',Data(3000,99))>=0,'write DELME');
 Check(I.DeleteFile('$\DELME'),'delete');
 n:='RENAMED 508';
 Check(I.RenameFile('$\FILE 508',n)>=0,'rename');
 Check(I.UpdateAttributes('$\FILE 1','CL'),'lock');
 Check(Put(I,'$','FILE 1000',Data(10,1))=-3,'refuses a duplicate name');
 Check(I.SaveToFile(Dir+'basic.'+ext),'save');
 Check(I.SaveCDRAs(Dir+'basic_'+ext+'_as.d81',2,sk) and (sk=0),'save as d81');
 Check(I.SaveT64(Dir+'basic_'+ext+'.t64',sk) and (sk=1),'save as t64 (1 byte file skipped)');
 I.Free;
end;

{Random adds and deletes until the disc is full}
procedure Stress(minor: Byte;ext: String);
var I: TDiscImage; b: TDIByteArray; L: TStringList; k,r,n: Integer;
begin
 WriteLn('== stress ',ext);
 I:=TDiscImage.Create;
 I.FormatFDD(diCommodore,minor);
 L:=TStringList.Create;
 n:=0;
 for k:=1 to 300 do
  if(k mod 3=0)and(L.Count>0)then
  begin
   r:=(k*7)mod L.Count;
   if not I.DeleteFile('$\'+L[r]) then Check(False,'delete '+L[r]);
   L.Delete(r);
  end
  else
  begin
   inc(n);
   b:=Data(1+(k*7919)mod 12000,k);
   if Put(I,'$','S'+IntToStr(n),b)>=0 then
   begin
    Save('stress_'+ext+'_S'+IntToStr(n)+'.bin',b);
    L.Add('S'+IntToStr(n));
   end;
  end;
 L.SaveToFile(Dir+'stress_'+ext+'.lst');
 Check(I.SaveToFile(Dir+'stress.'+ext),'save ('+IntToStr(L.Count)+' files)');
 L.Free;
 I.Free;
end;

{1581 partitions as directories}
procedure Parts;
var I,J: TDiscImage; b: TDIByteArray; a,n: String;
 procedure MkDir(name,parent: String);
 begin a:='C'; Check(I.CreateDirectory(name,parent,a)>=0,'mkdir '+parent+'\'+name); end;
 procedure PutS(parent,name: String;len,seed: Integer;fn: String);
 begin
  b:=Data(len,seed); Save(fn,b);
  Check(Put(I,parent,name,b)>=0,'write '+parent+'\'+name);
 end;
begin
 WriteLn('== partitions d81');
 I:=TDiscImage.Create;
 I.FormatFDD(diCommodore,2);
 PutS('$','ROOTFILE',1000,1,'part_ROOTFILE.bin');
 MkDir('GAMES','$');
 PutS('$\GAMES','SMALL',9000,2,'part_GAMES_SMALL.bin');
 PutS('$\GAMES','BIG',30000,3,'part_GAMES_BIG.bin'); //the partition has to grow
 MkDir('ARCADE','$\GAMES');
 PutS('$\GAMES\ARCADE','PACMAN',508,4,'part_GAMES_ARCADE_PACMAN.bin');
 MkDir('TOOLS','$');
 PutS('$\TOOLS','EDIT',255,5,'part_UTILS_EDIT.bin');
 Check(Put(I,'$\TOOLS','TEMP',Data(253,6))>=0,'write TEMP');
 Check(I.DeleteFile('$\TOOLS\TEMP'),'delete in a partition');
 n:='UTILS';
 Check(I.RenameFile('$\TOOLS',n)>=0,'rename a partition');
 MkDir('EMPTY','$');
 Check(I.DeleteFile('$\EMPTY'),'delete a partition');
 Check(I.SaveToFile(Dir+'part.d81'),'save');
 J:=TDiscImage.Create;
 Check(J.LoadFromFile(Dir+'part.d81'),'reload');
 Check(Length(J.Disc)=4,'4 directories after reload');
 Check(J.ExtractFile('$\GAMES\ARCADE\PACMAN',b,0) and (Length(b)=508),'extract from a nested partition');
 J.Free;
 I.Free;
end;

begin
 Dir:=IncludeTrailingPathDelimiter(ParamStr(1));
 ForceDirectories(Dir);
 Basic(0,'d64');
 Basic(1,'d71');
 Basic(2,'d81');
 Stress(0,'d64');
 Stress(1,'d71');
 Stress(2,'d81');
 Parts;
 if Fail then ExitCode:=3;
end.
