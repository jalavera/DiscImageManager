program taptest;
{Commodore TAP tests, used by the "Test images" workflow: PRG and SEQ files on
 tapes for the C64, VIC-20 and C16/Plus4 (and Turbo Tape), read back, with
 noise; editing (add, delete, rename, replace) keeping what is not changed;
 blocks (delete, move, insert). Writes the tapes into the folder given, for
 tapcheck.sh to load them with VICE.
 Usage: taptest <folder>}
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

//Text for a SEQ file: lines of letters, no zero bytes
function Text(len,seed: Integer): TDIByteArray;
var i: Integer;
begin
 Result:=nil;
 SetLength(Result,len);
 RandSeed:=seed;
 for i:=0 to len-1 do
  if(i mod 20)=19 then Result[i]:=13 else Result[i]:=65+Random(26);
end;

function LoadF(name: String): TDIByteArray;
var F: TFileStream;
begin
 Result:=nil;
 F:=TFileStream.Create(name,fmOpenRead);
 SetLength(Result,F.Size);
 if F.Size>0 then F.Read(Result[0],F.Size);
 F.Free;
end;

procedure SaveF(name: String;const b: TDIByteArray);
var F: TFileStream;
begin
 F:=TFileStream.Create(name,fmCreate);
 if Length(b)>0 then F.Write(b[0],Length(b));
 F.Free;
end;

function Put(I: TDiscImage;name,typ: String;const b: TDIByteArray): Integer;
var e: TDirEntry; x: TDIByteArray;
begin
 x:=Copy(b);
 ResetDirEntry(e);
 e.Filename:=name; e.ShortFileType:=typ; e.Parent:='$'; e.Length:=Length(x);
 Result:=I.WriteFile(e,x);
end;

function Same(const a,b: TDIByteArray): Boolean;
begin
 Result:=(Length(a)=Length(b))and((Length(a)=0)or(CompareByte(a[0],b[0],Length(a))=0));
end;

function Has(I: TDiscImage;name,typ: String;const b: TDIByteArray): Boolean;
var x: TDIByteArray; e: Integer;
begin
 Result:=False;
 for e:=0 to Length(I.Disc[0].Entries)-1 do
  if I.Disc[0].Entries[e].Filename=name then
   Result:=(I.Disc[0].Entries[e].ShortFileType=typ)and I.ExtractFile('$\'+name,x,0)
           and Same(x,b);
end;

//10 PRINT"TAPE OK 123" as tokenised BASIC, loaded at load
function MakeBasic(load: Integer): TDIByteArray;
var q: Integer;
begin
 Result:=nil;
 SetLength(Result,23);
 Result[0]:=load AND $FF; Result[1]:=load shr 8;
 Result[2]:=(load+19)AND $FF; Result[3]:=(load+19)shr 8;
 Result[4]:=10; Result[5]:=0; Result[6]:=$99; Result[7]:=$22;
 for q:=1 to 11 do Result[7+q]:=Ord(('TAPE OK 123')[q]);
 Result[19]:=$22; Result[20]:=0; Result[21]:=0; Result[22]:=0;
end;

//A BASIC program (tokens already in) at load
function Tokens(load: Integer;const lines: array of String;const nums: array of Integer): TDIByteArray;
var l,x,p,link: Integer;
begin
 Result:=nil;
 SetLength(Result,2);
 Result[0]:=load AND $FF; Result[1]:=load shr 8;
 p:=2;
 for l:=0 to High(lines) do
 begin
  SetLength(Result,p+4+Length(lines[l])+1);
  link:=load+(p-2)+4+Length(lines[l])+1;
  Result[p]:=link AND $FF; Result[p+1]:=link shr 8;
  Result[p+2]:=nums[l] AND $FF; Result[p+3]:=nums[l] shr 8;
  for x:=1 to Length(lines[l]) do Result[p+3+x]:=Ord(lines[l][x]);
  Result[p+4+Length(lines[l])]:=0;
  p:=p+4+Length(lines[l])+1;
 end;
 SetLength(Result,p+2);
 Result[p]:=0; Result[p+1]:=0;
end;

//Reads LONGSEQ from the tape and prints it
function Reader(load: Integer): TDIByteArray;
begin
 Result:=Tokens(load,[#$9F'1,1,0,"LONGSEQ"',
                      #$A1'#1,A$:S'#$B2'ST:'#$99'A$;:'#$8B'S'#$B2'0'#$A7'20',
                      #$A0'1:'#$99'"*END*"'],[10,20,30]);
end;

//A copy of a tape run fast or slow, with each pulse a bit off
procedure Noisy(src,dst: String;speed,jitter: Double);
var t: TDIByteArray; x: Integer;
begin
 t:=LoadF(src);
 RandSeed:=7;
 x:=$14;
 while x<Length(t) do
  if t[x]=0 then inc(x,4)
  else
  begin
   t[x]:=Round(t[x]*speed*(1+(Random*2-1)*jitter));
   inc(x);
  end;
 SaveF(dst,t);
end;

var
 I,J   : TDiscImage;
 prg,big,seq,lseq,b,raw: TDIByteArray;
 sk,p,k,n,blk: Integer;
 s     : String;
 basic : Boolean;
 before: TDIByteArrayList;
const
 tapes: array[0..6] of String=('c64pal','c64ntsc','vicpal','vicntsc','c16pal','c16ntsc','c64tt');
 plat : array[0..6] of Byte=(0,0,1,1,2,2,0);
 ntsc : array[0..6] of Boolean=(False,True,False,True,False,True,False);
begin
 Dir:=IncludeTrailingPathDelimiter(ParamStr(1));
 ForceDirectories(Dir);
 WriteLn('== tapes for every machine');
 //BASIC at $1001 suits the VIC-20 and the C16; the files themselves are
 //checked on the C64 as well
 for p:=0 to High(tapes) do
 begin
  I:=TDiscImage.Create;
  I.FormatFDD(diCommodore,0);
  case plat[p] of
   0: prg:=MakeBasic($0801);
   else prg:=MakeBasic($1001);
  end;
  big:=Data(3000,21); big[0]:=$00; big[1]:=$20;
  seq:=Text(150,3);    //One block
  lseq:=Text(700,4);   //Four blocks
  Put(I,'OK','PRG',prg);
  Put(I,'BIGDATA','PRG',big);
  Put(I,'SEQFILE','SEQ',seq);
  Put(I,'LONGSEQ','SEQ',lseq);
  s:=Dir+tapes[p]+'.tap';
  Check(I.SaveTAP(s,plat[p],ntsc[p],sk,p=6) and (sk=0),'save '+tapes[p]);
  I.Free;
  for k:=0 to 2 do
  begin
   case k of
    0: s:=tapes[p];
    1: begin Noisy(Dir+tapes[p]+'.tap',Dir+tapes[p]+'_slow.tap',1.06,0.05); s:=tapes[p]+'_slow'; end;
    2: begin Noisy(Dir+tapes[p]+'.tap',Dir+tapes[p]+'_jitter.tap',1.0,0.08); s:=tapes[p]+'_jitter'; end;
   end;
   J:=TDiscImage.Create;
   Check(J.LoadFromFile(Dir+s+'.tap') and (Length(J.Disc[0].Entries)=4)
         and (J.TapLostBlocks=0),'read '+s);
   Check(Has(J,'OK','PRG',prg) and Has(J,'BIGDATA','PRG',big)
     and Has(J,'SEQFILE','SEQ',seq) and Has(J,'LONGSEQ','SEQ',lseq),s+': all four files the same');
   J.Free;
  end;
 end;
 //Turbo Tape blocks really are Turbo Tape
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'c64tt.tap');
 n:=0;
 for k:=0 to J.TapBlockCount-1 do if J.TapBlock(k).kind in[tbTTHeader,tbTTData] then inc(n);
 Check(n=4,'c64tt: the programs are in Turbo Tape ('+IntToStr(n)+' blocks)');
 J.Free;

 WriteLn('== editing a tape');
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'c64pal.tap');
 //Something no one knows, at the start: it has to stay as it is
 raw:=LoadF(Dir+'c64pal.tap');
 SetLength(raw,$14+3000);
 RandSeed:=11;
 for k:=$14 to Length(raw)-1 do raw[k]:=20+Random(200);
 Check(J.TapInsertTap(0,raw),'insert unknown pulses');
 Check(J.TapBlock(0).kind=tbRaw,'they stay as a raw block');
 //Blocks of the SEQ file before the changes
 before:=nil;
 for k:=0 to J.TapBlockCount-1 do
  if J.TapBlockName(k)='SEQFILE' then
  begin
   SetLength(before,Length(before)+1);
   before[Length(before)-1]:=J.TapBlockRaw(k);
  end;
 b:=J.TapBlockRaw(0);
 Check(Put(J,'NEWPRG','PRG',MakeBasic($0801))>=0,'add a PRG');
 Check(Put(J,'NEWSEQ','SEQ',Text(400,9))>=0,'add a SEQ');
 s:='RENAMED';
 Check(J.RenameFile('$\OK',s)>=0,'rename');
 Check(J.DeleteFile('$\BIGDATA'),'delete');
 Check(J.CDRSetLoadAddress('$\NEWPRG',$1001,basic)=0,'new load address');
 Check(J.SaveToFile(Dir+'edited.tap'),'save');
 J.Free;
 J:=TDiscImage.Create;
 Check(J.LoadFromFile(Dir+'edited.tap') and (Length(J.Disc[0].Entries)=5)
       and (J.TapLostBlocks=0),'read it again: five files');
 Check(Has(J,'RENAMED','PRG',MakeBasic($0801)) and Has(J,'SEQFILE','SEQ',seq)
   and Has(J,'LONGSEQ','SEQ',lseq) and Has(J,'NEWPRG','PRG',MakeBasic($1001))
   and Has(J,'NEWSEQ','SEQ',Text(400,9)),'all as they should be');
 Check(Same(J.TapBlockRaw(0),b),'the unknown pulses are still there, as they were');
 n:=0;
 for k:=0 to J.TapBlockCount-1 do
  if J.TapBlockName(k)='SEQFILE' then
  begin
   if(n<Length(before))and Same(J.TapBlockRaw(k),before[n])then inc(n);
  end;
 Check(n=Length(before),'a file not changed keeps its pulses exactly');

 WriteLn('== blocks');
 n:=J.TapBlockCount;
 blk:=-1;
 for k:=0 to n-1 do
  if(J.TapBlock(k).kind=tbCBMHeader)and(J.TapBlockName(k)='NEWSEQ')then blk:=k;
 Check(blk>=0,'find a header');
 Check(J.TapDeleteBlock(blk) and (Length(J.Disc[0].Entries)=4),'delete it: the file goes');
 Check(J.TapLostBlocks>0,'its data blocks are left on their own');
 //Compact: the blocks of no file go, pauses together become one
 n:=J.TapBlockCount;
 k:=J.TapCompact(True,True,False,1.0);
 Check((k>0)and(J.TapLostBlocks=0)and(J.TapBlockCount<n),'compact ('+IntToStr(k)+' taken out or shortened)');
 Check(Has(J,'RENAMED','PRG',MakeBasic($0801)) and Has(J,'SEQFILE','SEQ',seq)
   and Has(J,'LONGSEQ','SEQ',lseq),'the files are all still there');
 Check(J.TapBlock(0).kind=tbRaw,'what is not known stays (unless asked)');
 Check(J.TapCompact(False,False,True,0)=1,'and goes, when asked');
 for k:=0 to J.TapBlockCount-2 do
  if(J.TapBlock(k).kind=tbPause)and(J.TapBlock(k+1).kind=tbPause)then Check(False,'two pauses together');
 J.SaveToFile(Dir+'compact.tap');
 b:=Data(50,5);
 Check(J.TapInsertData(J.TapBlockCount,b,tbCBMData),'insert a data block (at the end)');
 k:=J.TapBlockCount-1;
 while(k>0)and not((J.TapBlock(k).kind=tbCBMData)and Same(J.TapBlock(k).data,b))do dec(k);
 Check((k>0)and Same(J.TapBlock(k).data,b),'its contents');
 blk:=J.TapBlock(k).p1;
 Check(J.TapMoveBlock(k,-1),'move a block');
 n:=-1;
 for p:=0 to J.TapBlockCount-1 do
  if(J.TapBlock(p).kind=tbCBMData)and Same(J.TapBlock(p).data,b)then n:=p;
 Check((n>=0)and(J.TapBlock(n).p1<blk),'it is further back');
 if n>=0 then WriteLn('   p1=',J.TapBlock(n).p1);
 Check(Has(J,'RENAMED','PRG',MakeBasic($0801)) and Has(J,'SEQFILE','SEQ',seq),'the files are still there');
 J.Free;

 WriteLn('== conversions');
 J:=TDiscImage.Create;
 J.LoadFromFile(Dir+'c16pal.tap');
 Check(J.SaveCDRAs(Dir+'c16_as.d64',0,sk) and (sk=0),'C16 TAP saved as d64');
 J.Free;
 J:=TDiscImage.Create;
 Check(J.LoadFromFile(Dir+'c16_as.d64') and Has(J,'LONGSEQ','SEQ',lseq),'the SEQ file is a SEQ file on the disc');
 Check(J.SaveTAP(Dir+'back.tap',0,False,sk) and (sk=0),'and back to a C64 tape');
 J.Free;
 J:=TDiscImage.Create;
 Check(J.LoadFromFile(Dir+'back.tap') and Has(J,'SEQFILE','SEQ',seq),'with its SEQ files');
 J.Free;
 //A new, empty, tape
 J:=TDiscImage.Create;
 Check(J.FormatFDD(diCommodore,6),'new tape');
 Check(Put(J,'FIRST','PRG',MakeBasic($0801))>=0,'a file on it');
 Check(J.SaveToFile(Dir+'new.tap'),'save it');
 J.Free;
 J:=TDiscImage.Create;
 Check(J.LoadFromFile(Dir+'new.tap') and Has(J,'FIRST','PRG',MakeBasic($0801)),'read it');
 J.Free;
 //VICE checks (tapcheck.sh): a program that reads LONGSEQ, then LONGSEQ
 for p:=0 to 5 do
 begin
  I:=TDiscImage.Create;
  I.FormatFDD(diCommodore,0);
  if plat[p]=0 then Put(I,'READER','PRG',Reader($0801))
               else Put(I,'READER','PRG',Reader($1001));
  Put(I,'LONGSEQ','SEQ',lseq);
  Check(I.SaveTAP(Dir+'vice_'+tapes[p]+'.tap',plat[p],ntsc[p],sk) and (sk=0),'tape for VICE: '+tapes[p]);
  I.Free;
 end;
 SaveF(Dir+'longseq.txt',lseq);
 if Fail then ExitCode:=3;
end.
