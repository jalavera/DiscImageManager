program zxtest;
{Spectrum +3 / Amstrad CPC / PCW discs (DSK) and Spectrum / CPC tapes (TAP,
 TZX, CDT), used by the "Test images" workflow. Writes the images into the
 folder given; zxcheck.sh checks the discs with cpmtools.
 Usage: zxtest <folder>
        zxtest --get <image> <file> <output> (extracts a file, for zxcheck.sh)}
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
end;

procedure SaveF(name: String;const b: TDIByteArray);
var F: TFileStream;
begin
 F:=TFileStream.Create(name,fmCreate);
 if Length(b)>0 then F.Write(b[0],Length(b));
 F.Free;
end;

function Same(const a,b: TDIByteArray): Boolean;
begin
 Result:=(Length(a)=Length(b))and((Length(a)=0)or(CompareByte(a[0],b[0],Length(a))=0));
end;

function Put(I: TDiscImage;name: String;const b: TDIByteArray;ftype: String='';
             hdr: TDSKHeaderType=diNone;p1: Cardinal=0;p2: Cardinal=0): Integer;
var e: TDirEntry; x: TDIByteArray;
begin
 x:=Copy(b);
 ResetDirEntry(e);
 e.Filename:=name; e.Parent:='A'; e.Length:=Length(x);
 e.Filetype:=ftype; e.HeaderType:=hdr; e.LoadAddr:=p1; e.ExecAddr:=p2;
 Result:=I.WriteFile(e,x);
end;

function Get(I: TDiscImage;name: String;var b: TDIByteArray): Boolean;
begin
 Result:=I.ExtractFile('A:'+name,b,0);
end;

function Entry(I: TDiscImage;name: String): Integer;
var e: Integer;
begin
 Result:=-1;
 if Length(I.Disc)=0 then exit;
 for e:=0 to Length(I.Disc[0].Entries)-1 do
  if I.Disc[0].Entries[e].Filename=name then Result:=e;
end;

function Has(I: TDiscImage;name: String;const b: TDIByteArray): Boolean;
var x: TDIByteArray;
begin
 Result:=(Entry(I,name)>=0)and Get(I,name,x)and Same(x,b);
end;

//CP/M only knows the length in 128-byte records: the rest is padded with $1A
function HasPad(I: TDiscImage;name: String;const b: TDIByteArray): Boolean;
var x: TDIByteArray; q: Integer;
begin
 Result:=(Entry(I,name)>=0)and Get(I,name,x)and(Length(x)=((Length(b)+127)div 128)*128)
       and(CompareByte(x[0],b[0],Length(b))=0);
 if Result then for q:=Length(b) to Length(x)-1 do if x[q]<>$1A then Result:=False;
end;

//10 PRINT "<text>" as Spectrum BASIC
function ZXBasic(text: String): TDIByteArray;
var q,n: Integer;
begin
 Result:=nil;
 n:=Length(text)+4;
 SetLength(Result,4+n);
 Result[0]:=0; Result[1]:=10;          //Line 10 (high byte first)
 Result[2]:=n AND $FF; Result[3]:=n shr 8;
 Result[4]:=$F5; Result[5]:=$22;       //PRINT "
 for q:=1 to Length(text) do Result[5+q]:=Ord(text[q]);
 Result[6+Length(text)]:=$22;
 Result[7+Length(text)]:=$0D;
end;

var
 I,J   : TDiscImage;
 small,big,huge,b,bas: TDIByteArray;
 k,sk  : Integer;
 s     : String;
const
 kinds: array[0..4] of String=('cpcdata','cpcsys','plus3','pcw720','pcw180');
begin
 if ParamStr(1)='--get' then
 begin
  I:=TDiscImage.Create;
  b:=nil;
  if I.LoadFromFile(ParamStr(2)) and Get(I,ParamStr(3),b) then SaveF(ParamStr(4),b)
  else ExitCode:=2;
  I.Free;
  exit;
 end;
 Dir:=IncludeTrailingPathDelimiter(ParamStr(1));
 ForceDirectories(Dir);
 small:=Data(300,1);
 big:=Data(40000,2);   //More than two 16K extents
 huge:=Data(70000,3);  //Several directory entries on any disc
 WriteLn('== new discs, files on them');
 for k:=0 to 4 do
 begin
  I:=TDiscImage.Create;
  Check(I.FormatFDD(diSinclair,k),'new '+kinds[k]);
  Check(Put(I,'SMALL.BIN',small)>=0,kinds[k]+': small file');
  Check(Put(I,'BIG.DAT',big)>=0,kinds[k]+': 40K file');
  if k<>4 then Check(Put(I,'HUGE.DAT',huge)>=0,kinds[k]+': 70K file');
  Check(Put(I,'USER3.TXT[3]',small)>=0,kinds[k]+': a file of user 3');
  Check(I.SaveToFile(Dir+kinds[k]+'.dsk'),kinds[k]+': save');
  I.Free;
  J:=TDiscImage.Create;
  Check(J.LoadFromFile(Dir+kinds[k]+'.dsk'),kinds[k]+': read it again');
  Check(HasPad(J,'SMALL.BIN',small) and HasPad(J,'BIG.DAT',big)
    and ((k=4)or HasPad(J,'HUGE.DAT',huge)) and HasPad(J,'USER3.TXT[3]',small),kinds[k]+': the files');
  //Rename, attributes, delete, replace
  s:='NEWNAME.BIN';
  Check(J.RenameFile('A:SMALL.BIN',s)>=0,kinds[k]+': rename');
  Check(J.UpdateAttributes('A:NEWNAME.BIN','RA'),kinds[k]+': attributes');
  Check(Pos('R',J.Disc[0].Entries[Entry(J,'NEWNAME.BIN')].Attributes)>0,kinds[k]+': read only now');
  Check(J.DeleteFile('A:BIG.DAT'),kinds[k]+': delete');
  Check(Put(J,'NEWNAME.BIN',Data(5000,9))>=0,kinds[k]+': replace');
  Check(HasPad(J,'NEWNAME.BIN',Data(5000,9)) and (Entry(J,'BIG.DAT')<0),kinds[k]+': as it should be');
  Check(J.SaveToFile(Dir+kinds[k]+'_edited.dsk'),kinds[k]+': save the changes');
  J.Free;
 end;
 //The disc fills up
 I:=TDiscImage.Create;
 I.FormatFDD(diSinclair,0);
 k:=0;
 while(k<20)and(Put(I,'F'+IntToStr(k)+'.DAT',Data(20000,k))>=0)do inc(k);
 Check((k>0)and(k<20),'a full disc says so ('+IntToStr(k)+' files of 20K on a 178K disc)');
 I.Free;

 WriteLn('== headers');
 I:=TDiscImage.Create;
 I.FormatFDD(diSinclair,2);
 bas:=ZXBasic('DISK OK 123');
 Check(Put(I,'DISK',bas,'Program',diPLUS3DOS,10,Length(bas))>=0,'+3: a BASIC program, with its header');
 Check(Put(I,'SCREEN',Data(6912,4),'Bytes',diPLUS3DOS,16384,32768)>=0,'+3: bytes');
 I.SaveToFile(Dir+'plus3_boot.dsk');
 I.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'plus3_boot.dsk');
 k:=Entry(J,'DISK');
 Check((k>=0)and(J.Disc[0].Entries[k].HeaderType=diPLUS3DOS)
       and(J.Disc[0].Entries[k].Filetype='Program')and(J.Disc[0].Entries[k].LoadAddr=10),'+3: the header is read');
 Check(Has(J,'DISK',bas),'+3: extracted without the header');
 J.Free;
 I:=TDiscImage.Create;
 I.FormatFDD(diSinclair,0);
 Check(Put(I,'CODE.BIN',small,'Binary',diSOFT968,$4000,$4010)>=0,'CPC: a binary, with an AMSDOS header');
 I.SaveToFile(Dir+'cpc_hdr.dsk');
 I.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'cpc_hdr.dsk');
 k:=Entry(J,'CODE.BIN');
 Check((k>=0)and(J.Disc[0].Entries[k].HeaderType=diSOFT968)and(J.Disc[0].Entries[k].LoadAddr=$4000)
       and(J.Disc[0].Entries[k].ExecAddr=$4010)and Has(J,'CODE.BIN',small),'CPC: the header is read');
 J.Free;

 WriteLn('== tapes');
 for k:=0 to 2 do
 begin
  I:=TDiscImage.Create;
  Check(I.FormatFDD(diSinclair,5+k),'new tape '+IntToStr(k));
  if k<2 then
  begin
   Check(Put(I,'TAPEOK',ZXBasic('TAPE OK 123'),'Program',diPLUS3DOS,10,Length(ZXBasic('TAPE OK 123')))>=0,'tape: BASIC');
   Check(Put(I,'code',big,'Bytes',diPLUS3DOS,32768,32768)>=0,'tape: bytes');
   Check(Put(I,'loose',small,'Headerless',diNone,0,$FF)>=0,'tape: headerless');
  end
  else
  begin
   Check(Put(I,'PROGRAM',big,'Binary',diSOFT968,$1000,$1000)>=0,'CDT: a 40K binary (20 blocks of 2K)');
   Check(Put(I,'SMALL',small,'Binary',diSOFT968,$4000,$4000)>=0,'CDT: a small one');
  end;
  case k of 0: s:='zx.tap'; 1: s:='zx.tzx'; 2: s:='cpc.cdt'; end;
  Check(I.SaveToFile(Dir+s),'save '+s);
  I.Free;
  J:=TDiscImage.Create;
  Check(J.LoadFromFile(Dir+s) and (J.TapLostBlocks=0),'read '+s);
  if k<2 then
  begin
   Check(Has(J,'TAPEOK',ZXBasic('TAPE OK 123')) and Has(J,'code',big),s+': the files');
   Check(J.Disc[0].Entries[Entry(J,'code')].LoadAddr=32768,s+': load address');
   Check(Length(J.Disc[0].Entries)=3,s+': headerless block too');
  end
  else
   Check(Has(J,'PROGRAM',big) and Has(J,'SMALL',small)
         and(J.Disc[0].Entries[Entry(J,'PROGRAM')].LoadAddr=$1000),s+': the files');
  J.Free;
 end;
 //Editing a TZX keeps what is not a file
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'zx.tzx');
 b:=nil;
 SetLength(b,10+2+5);
 b[0]:=Ord('Z');b[1]:=Ord('X');b[2]:=Ord('T');b[3]:=Ord('a');b[4]:=Ord('p');b[5]:=Ord('e');b[6]:=Ord('!');
 b[7]:=$1A; b[8]:=1; b[9]:=20;
 b[10]:=$30; b[11]:=5; b[12]:=Ord('H'); b[13]:=Ord('E'); b[14]:=Ord('L'); b[15]:=Ord('L'); b[16]:=Ord('O');
 Check(J.TapInsertTap(0,b),'TZX: insert a text block');
 s:='RENAMED';
 Check(J.RenameFile('A:code',s)>=0,'TZX: rename');
 Check(J.DeleteFile('A:Headerless 3'),'TZX: delete (a block with no header is named by its place)');
 Check(Put(J,'added',small)>=0,'TZX: add');
 J.SaveToFile(Dir+'zx_edited.tzx');
 J.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'zx_edited.tzx');
 Check((J.TapBlockCount>0)and(J.TapBlock(0).kind=tbZXOther)and(J.TapBlockName(0)='Text: HELLO'),'TZX: the text block is still there');
 Check(Has(J,'RENAMED',big) and Has(J,'added',small) and Has(J,'TAPEOK',ZXBasic('TAPE OK 123'))
       and(Length(J.Disc[0].Entries)=3),'TZX: the files');
 Check(J.TapCompact(True,True,False,2)>=0,'TZX: compact');
 J.Free;

 WriteLn('== between discs and tapes');
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'zx.tap');
 Check(J.SaveSinclairAs(Dir+'from_tape.dsk',2,sk) and (sk=0),'Spectrum tape to a +3 disc');
 J.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'from_tape.dsk');
 k:=Entry(J,'TAPEOK');
 Check((k>=0)and(J.Disc[0].Entries[k].HeaderType=diPLUS3DOS)and(J.Disc[0].Entries[k].LoadAddr=10)
       and Has(J,'TAPEOK',ZXBasic('TAPE OK 123')),'with the BASIC header');
 Check(J.SaveSinclairAs(Dir+'from_disc.tzx',5,sk),'and back to a TZX');
 WriteLn('    (skipped ',sk,')');
 J.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'from_disc.tzx');
 Check(Has(J,'CODE',big) and(J.Disc[0].Entries[Entry(J,'CODE')].LoadAddr=32768),'the bytes keep their address');
 J.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'cpc.cdt');
 Check(J.SaveSinclairAs(Dir+'from_cdt.dsk',0,sk) and (sk=0),'CPC tape to a CPC disc');
 J.Free;
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'from_cdt.dsk');
 k:=Entry(J,'PROGRAM');
 Check((k>=0)and(J.Disc[0].Entries[k].HeaderType=diSOFT968)and(J.Disc[0].Entries[k].LoadAddr=$1000)
       and Has(J,'PROGRAM',big),'with its AMSDOS header');
 J.Free;
 //For the emulators: a +3 disc that boots, a Spectrum tape
 I:=TDiscImage.Create;
 I.FormatFDD(diSinclair,5);
 Put(I,'TAPEOK',ZXBasic('TAPE OK 123'),'Program',diPLUS3DOS,10,Length(ZXBasic('TAPE OK 123')));
 I.SaveToFile(Dir+'fuse.tap');
 I.Free;
 if Fail then ExitCode:=3;
end.
