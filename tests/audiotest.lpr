program audiotest;
{Command line use of TapeAudio, for the tests:
  audiotest export <tape> <out.wav|out.flac> [rate] [bits]
  audiotest import <in.wav|in.flac> <c64|vic20|c16|spectrum|cpc> <out> [ntsc] [noraw]
  audiotest copy <in.wav|in.flac> <out.wav|out.flac>   (read and write: codec tests)
  audiotest compare <tape> <in.wav|in.flac> <target> [ntsc]
     (the recording read into a tape must hold the same files as the tape)
  audiotest merge <spectrum|cpc> <out> <in1> <in2> ...   (recordings combined)
  audiotest mkuef <out.uef>   (an Acorn tape with four files, made by DIM)
  audiotest roundtrip <tape> <c64|vic20|c16|spectrum|cpc> <dir> [ntsc]
     (the tape as WAV and as FLAC, both read back: the files must be the same)}
{$MODE objFPC}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF}SysUtils, Classes, md5, TapeAudio, DiscImage;
var
 A: TAudio; err: String; b: TAudioBytes; F: TFileStream; rep: TAudioReport;
 t: TAudioTarget; rate,bits: Integer;
 fmt: String; fails: Integer=0; fi: Integer;
 many: array of TAudioBytes; fixed,still: Integer;
const Fmts: array[0..1] of String=('wav','flac');

function Listing(const fn: String): String;
var d: TDiscImage; j: Integer; buf: TDIByteArray;
begin
 Result:='';
 d:=TDiscImage.Create;
 try
  if not d.LoadFromFile(fn) then exit('(cannot load)');
  if Length(d.Disc)=0 then exit('(no files)');
  for j:=0 to Length(d.Disc[0].Entries)-1 do
  begin
   buf:=nil;
   d.ExtractFile(d.Disc[0].Directory+d.DirSep+d.Disc[0].Entries[j].Filename,buf,j);
   Result:=Result+d.Disc[0].Entries[j].Filename+' '+IntToStr(Length(buf));
   if Length(buf)>0 then Result:=Result+' '+MD5Print(MD5Buffer(buf[0],Length(buf)));
   Result:=Result+LineEnding;
  end;
 finally
  d.Free;
 end;
end;

procedure MakeUEFTape(const fn: String);
const sizes: array[0..3] of Integer=(10,256,700,5000);
var d: TDiscImage; E: TDirEntry; buf: TDIByteArray; i,k: Integer;
begin
 d:=TDiscImage.Create;
 d.FormatFDD(diAcornUEF,0,0);
 for k:=0 to 3 do
 begin
  buf:=nil;
  SetLength(buf,sizes[k]);
  for i:=0 to sizes[k]-1 do buf[i]:=(i*7+k*13)AND $FF;
  FillChar(E,SizeOf(E),0);
  E.Filename:='FILE'+IntToStr(k);
  E.Parent:=d.Disc[0].Directory;
  E.LoadAddr:=$1900+k; E.ExecAddr:=$8023; E.Length:=sizes[k];
  d.WriteFile(E,buf);
 end;
 if not d.SaveToFile(fn) then begin writeln('FAIL cannot save ',fn); halt(1); end;
 d.Free;
end;

function Target(const s: String): TAudioTarget;
begin
 case s of 'vic20': Result:=atVIC20; 'c16': Result:=atC16; 'spectrum': Result:=atSpectrum;
  'cpc': Result:=atCPC; 'acorn': Result:=atAcorn; 'msx': Result:=atMSX;
  'dragon': Result:=atDragon; else Result:=atC64; end;
end;

begin
 if ParamStr(1)='export' then
 begin
  F:=TFileStream.Create(ParamStr(2),fmOpenRead); SetLength(b,F.Size);
  if Length(b)>0 then F.ReadBuffer(b[0],Length(b)); F.Free;
  rate:=StrToIntDef(ParamStr(4),44100); bits:=StrToIntDef(ParamStr(5),16);
  if not TapeToAudio(b,rate,A) then begin writeln('not a tape'); halt(1); end;
  if not AudioSave(ParamStr(3),A,bits) then begin writeln('cannot write'); halt(1); end;
  writeln('samples ',Length(A.Samples),' seconds ',Length(A.Samples)/A.Rate:0:2);
 end
 else if ParamStr(1)='import' then
 begin
  if not AudioLoad(ParamStr(2),A,err) then begin writeln('error: ',err); halt(1); end;
  t:=Target(ParamStr(3));
  if not AudioToTape(A,t,ParamStr(5)='ntsc',ParamStr(6)<>'noraw',b,rep) then
  begin writeln('nothing found'); halt(1); end;
  F:=TFileStream.Create(ParamStr(4),fmCreate); F.WriteBuffer(b[0],Length(b)); F.Free;
  writeln('blocks ',rep.Blocks,' bad ',rep.BadSums,' raw ',rep.Raw,' seconds ',rep.Seconds:0:2);
 end
 else if ParamStr(1)='roundtrip' then
 begin
  F:=TFileStream.Create(ParamStr(2),fmOpenRead); SetLength(b,F.Size);
  if Length(b)>0 then F.ReadBuffer(b[0],Length(b)); F.Free;
  t:=Target(ParamStr(3));
  for fi:=0 to 1 do
  begin
   fmt:=Fmts[fi];
   if not TapeToAudio(b,44100,A) then begin writeln('FAIL ',ParamStr(2),': not a tape'); halt(1); end;
   if not AudioSave(ParamStr(4)+'/rt.'+fmt,A,16) then begin writeln('FAIL cannot write'); halt(1); end;
   if not AudioLoad(ParamStr(4)+'/rt.'+fmt,A,err) then begin writeln('FAIL read back: ',err); halt(1); end;
   if not AudioToTape(A,t,ParamStr(5)='ntsc',True,b,rep) then begin writeln('FAIL nothing found'); halt(1); end;
   F:=TFileStream.Create(ParamStr(4)+'/rt'+AudioTargetExt(t),fmCreate); F.WriteBuffer(b[0],Length(b)); F.Free;
   if(Listing(ParamStr(2))=Listing(ParamStr(4)+'/rt'+AudioTargetExt(t)))and(rep.BadSums=0)then
    writeln('ok   ',ParamStr(2),' via ',fmt)
   else
   begin
    writeln('FAIL ',ParamStr(2),' via ',fmt,' (bad checksums ',rep.BadSums,')');
    inc(fails);
   end;
   //(again from the original tape for the next format)
   F:=TFileStream.Create(ParamStr(2),fmOpenRead); SetLength(b,F.Size);
   if Length(b)>0 then F.ReadBuffer(b[0],Length(b)); F.Free;
  end;
  if fails>0 then halt(1);
 end
 else if ParamStr(1)='compare' then
 begin
  if not AudioLoad(ParamStr(3),A,err) then begin writeln('FAIL read: ',err); halt(1); end;
  t:=Target(ParamStr(4));
  if not AudioToTape(A,t,ParamStr(5)='ntsc',True,b,rep) then begin writeln('FAIL nothing found'); halt(1); end;
  F:=TFileStream.Create(GetTempDir+'audiotest'+AudioTargetExt(t),fmCreate); F.WriteBuffer(b[0],Length(b)); F.Free;
  if Listing(ParamStr(2))=Listing(GetTempDir+'audiotest'+AudioTargetExt(t)) then writeln('ok')
  else begin writeln('FAIL files differ'); halt(1); end;
 end
 else if ParamStr(1)='merge' then
 begin
  t:=Target(ParamStr(2));
  SetLength(many,ParamCount-3);
  for fi:=4 to ParamCount do
  begin
   if not AudioLoad(ParamStr(fi),A,err) then begin writeln('FAIL read: ',err); halt(1); end;
   AudioToTape(A,t,False,True,many[fi-4],rep);
   writeln(ParamStr(fi),': blocks ',rep.Blocks,' bad ',rep.BadSums);
  end;
  b:=MergeTZX(many,t=atCPC,fixed,still);
  F:=TFileStream.Create(ParamStr(3),fmCreate); F.WriteBuffer(b[0],Length(b)); F.Free;
  writeln('fixed ',fixed,' still bad ',still);
 end
 else if ParamStr(1)='same' then
 begin
  //Do two tapes hold the same files? (the second may have any extension)
  if Listing(ParamStr(2))=Listing(ParamStr(3)) then halt(0) else halt(1);
 end
 else if ParamStr(1)='mkuef' then
 begin
  MakeUEFTape(ParamStr(2));
 end
 else if ParamStr(1)='copy' then
 begin
  if not AudioLoad(ParamStr(2),A,err) then begin writeln('error: ',err); halt(1); end;
  if not AudioSave(ParamStr(3),A,16) then halt(1);
  writeln('samples ',Length(A.Samples),' rate ',A.Rate);
 end;
end.
