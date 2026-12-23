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

{T64: a tape with a bad header (as many are) is read right, then edited}
procedure Tape;
var I,J: TDiscImage; t,b,g1,g2,intro: TDIByteArray; k,e,sk: Integer; n: String;
 procedure Entry(i,typ,start,off: Integer;name: String;pad: Byte);
 var q: Integer;
 begin
  e:=64+i*32;
  t[e]:=1; t[e+1]:=typ;
  t[e+2]:=start AND $FF; t[e+3]:=start shr 8;
  t[e+4]:=$C6; t[e+5]:=$C3;          //The well known wrong end address
  t[e+8]:=off AND $FF; t[e+9]:=off shr 8;
  for q:=0 to 15 do
   if q<Length(name) then t[e+16+q]:=Ord(name[q+1]) else t[e+16+q]:=pad;
 end;
 procedure AddData(const d: TDIByteArray);
 var q,l: Integer;
 begin
  l:=Length(t); SetLength(t,l+Length(d)-2);
  for q:=2 to Length(d)-1 do t[l+q-2]:=d[q];
 end;
begin
 WriteLn('== t64');
 g1:=Data(5002,11); g1[0]:=$01; g1[1]:=$08;
 intro:=Data(779,12); intro[0]:=$00; intro[1]:=$10;
 g2:=Data(302,13); g2[0]:=$00; g2[1]:=$C0;
 SetLength(t,64+30*32);
 for k:=0 to Length(t)-1 do t[k]:=0;
 n:='C64S tape file';
 for k:=1 to Length(n) do t[k-1]:=Ord(n[k]);
 t[$22]:=30; t[$24]:=1;                //Says 1 file is used: there are 3
 for k:=0 to 23 do t[$28+k]:=$20;
 t[$28]:=Ord('M'); t[$29]:=Ord('Y');
 Entry(0,$82,$0801,Length(t),'GAME',$20);
 Entry(1,$00,$1000,Length(t)+5000,'INTRO',$A0);   //No file type, shifted spaces
 Entry(2,$82,$C000,Length(t)+5000+777,'GAME',$20); //Same name as the first
 AddData(g1); AddData(intro); AddData(g2);
 Save('t64_broken.t64',t);
 I:=TDiscImage.Create;
 Check(I.LoadFromFile(Dir+'t64_broken.t64'),'opens a T64 with a bad header');
 Check(Length(I.Disc[0].Entries)=3,'finds all 3 files');
 Check(I.ExtractFile('$\GAME',b,0) and (Length(b)=5002) and (CompareByte(b[0],g1[0],5002)=0),'first file');
 Check(I.ExtractFile('$\INTRO',b,0) and (Length(b)=779) and (CompareByte(b[0],intro[0],779)=0),'second file');
 Check(I.ExtractFile('$\GAME #2',b,0) and (Length(b)=302) and (CompareByte(b[0],g2[0],302)=0),'same name, told apart');
 Check(I.DeleteFile('$\INTRO'),'delete');
 n:='LEVEL2';
 Check(I.RenameFile('$\GAME #2',n)>=0,'rename');
 b:=Data(1000,14); Save('t64_added.bin',b);
 Check(Put(I,'$','ADDED',b)>=0,'add');
 Check(I.SaveToFile(Dir+'t64_edited.t64'),'save');
 J:=TDiscImage.Create;
 Check(J.LoadFromFile(Dir+'t64_edited.t64') and (Length(J.Disc[0].Entries)=3),'reload');
 Check(J.ExtractFile('$\LEVEL2',b,0) and (Length(b)=302) and (CompareByte(b[0],g2[0],302)=0),'renamed file');
 Check(J.SaveCDRAs(Dir+'t64_as.d64',0,sk) and (sk=0),'save as d64');
 Save('t64_GAME.bin',g1); Save('t64_LEVEL2.bin',g2);
 J.Free;
 I.Free;
end;

{PRG load address: BASIC is moved (links redone); TAP: made, read back,
 and read back again from a tape played too fast, too slow and unevenly}
procedure PrgTap;
var I,J: TDiscImage; b,ok,big: TDIByteArray; basic: Boolean; sk,p,q: Integer;
    s: String;
const names: array[0..6] of String=('tap_0','tap_1','tap_2','tap_3','tap_slow','tap_fast','tap_jitter');
 function MakeBasic(load: Integer): TDIByteArray;
 var q: Integer;
 begin
  //10 PRINT"TAPE OK 123" as tokenised BASIC
  Result:=nil;
  SetLength(Result,23);
  Result[0]:=load AND $FF; Result[1]:=load shr 8;
  Result[2]:=(load+19)AND $FF; Result[3]:=(load+19)shr 8;
  Result[4]:=10; Result[5]:=0; Result[6]:=$99; Result[7]:=$22;
  for q:=1 to 11 do Result[7+q]:=Ord(('TAPE OK 123')[q]);
  Result[19]:=$22; Result[20]:=0; Result[21]:=0; Result[22]:=0;
 end;
 procedure Noisy(src,dst: String;speed,jitter: Double);
 var t: TDIByteArray; F: TFileStream; x: Integer;
 begin
  F:=TFileStream.Create(src,fmOpenRead); SetLength(t,F.Size); F.Read(t[0],F.Size); F.Free;
  RandSeed:=7;
  x:=$14;
  while x<Length(t) do
   if t[x]=0 then inc(x,4)
   else
   begin
    t[x]:=Round(t[x]*speed*(1+(Random*2-1)*jitter));
    inc(x);
   end;
  F:=TFileStream.Create(dst,fmCreate); F.Write(t[0],Length(t)); F.Free;
 end;
begin
 WriteLn('== prg & tap');
 ok:=MakeBasic($1001);
 Check(CDRBasicLines(ok)=1,'BASIC program recognised');
 big:=Data(3002,21); big[0]:=$00; big[1]:=$20;
 Check(CDRBasicLines(big)<0,'machine code recognised');
 I:=TDiscImage.Create;
 I.FormatFDD(diCommodore,0);
 Put(I,'$','OK',ok);
 Put(I,'$','BIGDATA',big);
 Check(CDRMemoryName(I.CDRLoadAddress('$\OK'))='VIC-20','VIC-20 unexpanded');
 Check((I.CDRSetLoadAddress('$\OK',$0401,basic)=0) and basic,'moved to +3K');
 Check(I.ExtractFile('$\OK',b,0) and (CompareByte(b[0],MakeBasic($0401)[0],23)=0),'BASIC links redone for +3K');
 Check(I.CDRSetLoadAddress('$\OK',$1001,basic)=0,'moved back');
 Check(I.CDRSetLoadAddress('$\BIGDATA',$A000,basic)=0,'machine code given a new address');
 Check(I.ExtractFile('$\BIGDATA',b,0) and (b[0]=$00) and (b[1]=$A0)
       and (CompareByte(b[2],big[2],3000)=0),'machine code otherwise unchanged');
 I.CDRSetLoadAddress('$\BIGDATA',$2000,basic);
 for p:=0 to 3 do
 begin
  s:='tap_'+IntToStr(p)+'.tap';
  Check(I.SaveTAP(Dir+s,Ord(p<2),Odd(p),sk) and (sk=0),'save '+s);
 end;
 Noisy(Dir+'tap_0.tap',Dir+'tap_slow.tap',1.07,0.05);
 Noisy(Dir+'tap_0.tap',Dir+'tap_fast.tap',0.93,0.05);
 Noisy(Dir+'tap_0.tap',Dir+'tap_jitter.tap',1.0,0.09);
 for q:=0 to High(names) do
 begin
  s:=names[q];
  J:=TDiscImage.Create;
  Check(J.LoadFromFile(Dir+s+'.tap') and (Length(J.Disc[0].Entries)=2),'read '+s);
  Check(J.ExtractFile('$\OK',b,0) and (Length(b)=23) and (CompareByte(b[0],ok[0],23)=0)
    and J.ExtractFile('$\BIGDATA',b,0) and (Length(b)=3002) and (CompareByte(b[0],big[0],3002)=0),
    s+': both files the same');
  J.Free;
 end;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'tap_0.tap');
 Check(J.SaveCDRAs(Dir+'tap_as.d64',0,sk) and (sk=0),'TAP saved as d64');
 Check(J.SaveT64(Dir+'tap_as.t64',sk) and (sk=0),'TAP saved as t64');
 Save('tap_OK.bin',ok); Save('tap_BIGDATA.bin',big);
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
 Tape;
 PrgTap;
 if Fail then ExitCode:=3;
end.
