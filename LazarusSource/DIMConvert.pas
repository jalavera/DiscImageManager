unit DIMConvert;

{
The command line of DIMConsole, without the console's own prompt:

 DIMConsole convert <input> <output> [options]   from one type to another
 DIMConsole list <image>                         what is in an image
 DIMConsole help                                 how to use it

The conversions are those of 'Save Image As' (and of tapes as sound):
 - Commodore: D64, D71, D81, T64 and TAP (VIC-20, C64, C16/Plus4; PAL or NTSC;
   C64 Turbo Tape), and a 1541 disc as G64
 - Spectrum/Amstrad: CPC Data and System, Spectrum +3 and PCW discs (.dsk), and
   Spectrum .tap/.tzx and Amstrad .cdt tapes
 - Dragon: .vdk and .dsk; any floppy disc DIM can, as ImageDisk (.imd) or CFI
 - A tape as sound (.wav, .flac, .wav.xz, .flac.xz), and a sound recording into
   a tape (and then into any of the above)
Anything else is refused: an image is not saved as another type it is not.

Copyright (c) the Disc Image Manager contributors. GPL v3, as the rest of DIM.
}

{$mode objfpc}{$H+}

interface

//True if the command line is one of these (it has been done: 'code' is the exit
//code); False to start the console as it was
function RunCommandLine(var code: Integer): Boolean;

implementation

uses SysUtils, Classes, DiscImage, Global, TapeAudio;

const
 //Commodore TAP: the targets of 'Save Image As' (4..10), and their machines
 TapPlat: array[4..10] of Byte=(1,1,0,0,2,2,0);

var
 OptMachine,OptType: String;
 OptNTSC,OptTurbo,OptRaw,OptForce: Boolean;
 OptRate: Integer;

procedure Say(const s: String);
begin
 WriteLn(s);
end;

procedure Fail(const s: String);
begin
 WriteLn(StdErr,'DIMConsole: '+s);
end;

function IsSoundName(const f: String): Boolean;
var l: String;
begin
 l:=LowerCase(f);
 Result:=(RightStr(l,4)='.wav')or(RightStr(l,5)='.flac')
       or(RightStr(l,7)='.wav.xz')or(RightStr(l,8)='.flac.xz');
end;

function ReadBytes(const f: String): TAudioBytes;
var S: TFileStream;
begin
 Result:=nil;
 S:=TFileStream.Create(f,fmOpenRead or fmShareDenyNone);
 try
  SetLength(Result,S.Size);
  if Length(Result)>0 then S.ReadBuffer(Result[0],Length(Result));
 finally
  S.Free;
 end;
end;

procedure WriteBytes(const f: String;const b: TAudioBytes);
var S: TFileStream;
begin
 S:=TFileStream.Create(f,fmCreate);
 try
  if Length(b)>0 then S.WriteBuffer(b[0],Length(b));
 finally
  S.Free;
 end;
end;

//The machine of a recording, from --machine or from the name of the tape wanted
function SoundTarget(const outname: String;var t: TAudioTarget): Boolean;
var ext: String;
begin
 Result:=True;
 ext:=LowerCase(ExtractFileExt(outname));
 case LowerCase(OptMachine) of
  'c64'          : t:=atC64;
  'vic20','vic-20': t:=atVIC20;
  'c16','plus4'  : t:=atC16;
  'spectrum','zx': t:=atSpectrum;
  'cpc','amstrad': t:=atCPC;
  'acorn','bbc','electron': t:=atAcorn;
  'msx'          : t:=atMSX;
  'dragon','coco': t:=atDragon;
  '':
   if ext='.tzx' then t:=atSpectrum
   else if ext='.cdt' then t:=atCPC
   else if ext='.uef' then t:=atAcorn
   else if ext='.cas' then t:=atMSX
   else t:=atC64; //A Commodore disc or tape
 else
  begin
   Fail('unknown machine "'+OptMachine+'" (c64, vic20, c16, spectrum, cpc, acorn, msx, dragon)');
   Result:=False;
  end;
 end;
end;

function IsTapeImage(I: TDiscImage): Boolean;
begin
 Result:=((I.MajorFormatNumber=diCommodore)and(I.MinorFormatNumber=6))
       or((I.MajorFormatNumber=diSinclair)and(I.MinorFormatNumber in[2,3,4]))
       or(I.MajorFormatNumber=diAcornUEF)
       or(I.MajorFormatNumber=diMSX)
       or((I.MajorFormatNumber=diDragon)and(I.MinorFormatNumber=4));
end;

//The Commodore platform for a tape made from a disc (0 C64, 1 VIC-20, 2 C16)
function CBMPlatform(var plat: Byte): Boolean;
begin
 Result:=True;
 case LowerCase(OptMachine) of
  '','c64'        : plat:=0;
  'vic20','vic-20': plat:=1;
  'c16','plus4'   : plat:=2;
 else
  begin
   Fail('a Commodore tape is for c64, vic20 or c16, not "'+OptMachine+'"');
   Result:=False;
  end;
 end;
end;

{-------------------------------------------------------------------------------
An image into a tape as sound
-------------------------------------------------------------------------------}
function ImageToSound(I: TDiscImage;const outname: String): Boolean;
var tmp: String; plat: Byte; skipped: Integer; A: TAudio; tape: TAudioBytes;
begin
 Result:=False;
 if not(IsTapeImage(I)or(I.MajorFormatNumber=diCommodore))then
 begin
  Fail('only tapes, and Commodore discs and .t64 files, can be made into sound');
  exit;
 end;
 tmp:=GetTempFileName(GetTempDir,'dimcl');
 try
  if IsTapeImage(I) then
  begin
   if not I.SaveToFile(tmp) then begin Fail('the tape could not be prepared'); exit; end;
  end
  else
  begin
   if not CBMPlatform(plat) then exit;
   skipped:=0;
   if not I.SaveTAP(tmp,plat,OptNTSC,skipped,OptTurbo) then
   begin Fail('there are no PRG or SEQ files to put on a tape'); exit; end;
  end;
  tape:=ReadBytes(tmp);
  if not TapeToAudio(tape,OptRate,A) then begin Fail('the tape has no sound'); exit; end;
  if not AudioSave(outname,A,16) then begin Fail('could not write "'+outname+'"'); exit; end;
  Result:=True;
 finally
  if FileExists(tmp) then DeleteFile(tmp);
 end;
end;

{-------------------------------------------------------------------------------
An image into another type (as 'Save Image As' does)
-------------------------------------------------------------------------------}
function ConvertImage(I: TDiscImage;const outname: String): Boolean;
var ext,allexts,e: String; target,index,skipped,kind: Integer; parts: TStringArray;
    ok: Boolean;
 function Done(r: Boolean): Boolean;
 begin
  Result:=r;
  if not r then Fail('could not save "'+outname+'"')
  else if skipped>0 then
   Say(IntToStr(skipped)+' file(s) could not be copied to the new image'
      +' (folders only fit on a 1581; a tape only holds PRG and SEQ files)');
 end;
begin
 Result:=False;
 skipped:=0;
 ext:=LowerCase(ExtractFileExt(outname));
 //Commodore: discs, tapes, G64
 if I.MajorFormatNumber=diCommodore then
 begin
  if ext='.g64' then
  begin
   if I.MinorFormatNumber<>0 then begin Fail('only a 1541 disc (D64) can be saved as a G64'); exit; end;
   exit(Done(I.SaveToFile(outname)));
  end;
  target:=-1;
  if ext='.d64' then target:=0;
  if ext='.d71' then target:=1;
  if ext='.d81' then target:=2;
  if ext='.t64' then target:=3;
  if ext='.tap' then
  begin
   if OptTurbo then target:=10
   else
   begin
    case LowerCase(OptMachine) of
     'vic20','vic-20': target:=4;
     'c16','plus4'   : target:=8;
     '','c64'        : target:=6;
    else begin Fail('a Commodore tape is for c64, vic20 or c16, not "'+OptMachine+'"'); exit; end;
    end;
    if OptNTSC then inc(target);
   end;
  end;
  if target<0 then
  begin
   Fail('a Commodore image can be saved as .d64, .d71, .d81, .t64, .tap or .g64');
   exit;
  end;
  //The same type: just saved (a .tap is kept for its own machine unless one is given)
  case I.MinorFormatNumber of
   5: index:=3;
   6: if(target in[4..10])and(OptMachine='')and not OptNTSC and not OptTurbo then
       index:=target
      else index:=-1;
  else index:=I.MinorFormatNumber mod 3;
  end;
  if target=index then exit(Done(I.SaveToFile(outname)));
  case target of
   3    : ok:=I.SaveT64(outname,skipped);
   4..10: ok:=I.SaveTAP(outname,TapPlat[target],target in[5,7,9],skipped,target=10);
  else    ok:=I.SaveCDRAs(outname,target,skipped);
  end;
  exit(Done(ok));
 end;
 //Spectrum/Amstrad: discs and tapes
 if I.MajorFormatNumber=diSinclair then
 begin
  kind:=-1;
  case LowerCase(OptType) of
   'cpc-data'  : kind:=0;
   'cpc-system': kind:=1;
   'plus3','+3': kind:=2;
   'pcw'       : kind:=3;
   '':;
  else begin Fail('unknown --type "'+OptType+'" (cpc-data, cpc-system, plus3, pcw)'); exit; end;
  end;
  if ext='.tap' then kind:=4
  else if ext='.tzx' then kind:=5
  else if ext='.cdt' then kind:=6
  else if ext='.dsk' then
  begin
   if kind<0 then
    //As it is, if it is a disc; from a tape: a +3 disc for a Spectrum, a CPC one
    case I.SinclairKind of
     0..3: kind:=I.SinclairKind;
     6   : kind:=0;
    else kind:=2;
    end;
  end
  else
  begin
   Fail('a Spectrum/Amstrad image can be saved as .dsk, .tap, .tzx or .cdt');
   exit;
  end;
  if kind=I.SinclairKind then exit(Done(I.SaveToFile(outname)));
  exit(Done(I.SaveSinclairAs(outname,kind,skipped)));
 end;
 //Anything else: its own type, ImageDisk, CFI (and Dragon's .vdk/.dsk)
 index:=0;
 allexts:=I.SaveFilter(index);
 ok:=(ext='.'+LowerCase(I.FormatExt))or(ext=LowerCase(ExtractFileExt(I.Filename)));
 if(index>0)then
 begin
  parts:=allexts.Split('|');
  if index*2<=Length(parts) then
   for e in parts[index*2-1].Split(';') do
    if LowerCase(Copy(Trim(e),2))=ext then ok:=True;
 end;
 if(ext='.imd')and I.CanSaveIMD then ok:=True;
 if(ext='.cfi')and I.CanSaveCFI then ok:=True;
 if(I.MajorFormatNumber=diDragon)and(I.MinorFormatNumber<>4)and((ext='.vdk')or(ext='.dsk'))then
  ok:=True;
 if I.IsOptical and(ext<>'.iso')then ok:=False;
 if not ok then
 begin
  Fail('this '+I.FormatString+' image cannot be converted to '+ext);
  exit;
 end;
 exit(Done(I.SaveToFile(outname)));
end;

{-------------------------------------------------------------------------------
convert <input> <output>
-------------------------------------------------------------------------------}
function DoConvert(const inname,outname: String): Boolean;
var I: TDiscImage; A: TAudio; err,tmp,tmpname: String; t: TAudioTarget;
    tape: TAudioBytes; rep: TAudioReport; src: String;
begin
 Result:=False;
 if not FileExists(inname) then begin Fail('"'+inname+'" does not exist'); exit; end;
 if FileExists(outname)and not OptForce then
 begin
  Fail('"'+outname+'" already exists (use --force to overwrite it)');
  exit;
 end;
 tmp:='';
 src:=inname;
 try
  //A sound recording: into a tape first
  if IsSoundName(inname) then
  begin
   if IsSoundName(outname) then
   begin
    //Sound to sound: as it is, in the other type
    if not AudioLoad(inname,A,err) then begin Fail(err); exit; end;
    Result:=AudioSave(outname,A,16);
    if not Result then Fail('could not write "'+outname+'"');
    exit;
   end;
   if not SoundTarget(outname,t) then exit;
   if not AudioLoad(inname,A,err) then begin Fail(err); exit; end;
   if not AudioToTape(A,t,OptNTSC,OptRaw,tape,rep) then
   begin Fail('no tape found in the recording'); exit; end;
   if t in[atC64,atVIC20,atC16] then Say(IntToStr(rep.Blocks)+' pulses read')
   else Say(IntToStr(rep.Blocks)+' blocks read, '+IntToStr(rep.BadSums)+' with errors');
   //The tape itself was asked for
   if LowerCase(ExtractFileExt(outname))=AudioTargetExt(t) then
   begin
    WriteBytes(outname,tape);
    exit(True);
   end;
   tmp:=GetTempFileName(GetTempDir,'dimcl');
   tmpname:=ChangeFileExt(tmp,AudioTargetExt(t));
   RenameFile(tmp,tmpname);
   tmp:=tmpname;
   WriteBytes(tmp,tape);
   src:=tmp;
  end;
  I:=TDiscImage.Create;
  try
   if not I.LoadFromFile(src) then
   begin
    Fail('"'+inname+'" is not an image DIM can read');
    exit;
   end;
   if IsSoundName(outname) then Result:=ImageToSound(I,outname)
   else Result:=ConvertImage(I,outname);
  finally
   I.Free;
  end;
 finally
  if(tmp<>'')and FileExists(tmp) then DeleteFile(tmp);
 end;
 if Result then Say('"'+inname+'" -> "'+outname+'"');
end;

{-------------------------------------------------------------------------------
list <image>
-------------------------------------------------------------------------------}
function DoList(const inname: String): Boolean;
var I: TDiscImage; d,e: Integer;
begin
 Result:=False;
 I:=TDiscImage.Create;
 try
  if not I.LoadFromFile(inname) then begin Fail('"'+inname+'" is not an image DIM can read'); exit; end;
  Say(inname+': '+I.FormatString);
  for d:=0 to Length(I.Disc)-1 do
  begin
   Say(I.GetParent(d)+':');
   for e:=0 to Length(I.Disc[d].Entries)-1 do
    with I.Disc[d].Entries[e] do
     if DirRef>=0 then Say('  '+Filename+'  (dir)')
     else Say(Format('  %-24s %-8s %10d',[Filename,ShortFileType,Length]));
  end;
  Result:=True;
 finally
  I.Free;
 end;
end;

procedure Usage;
begin
 Say('DIMConsole: the console of Disc Image Manager');
 Say('');
 Say('  DIMConsole                         the console, to type commands into');
 Say('  DIMConsole -c <script>             the console, running a file of commands');
 Say('  DIMConsole convert <in> <out> [options]');
 Say('                                     an image into another type, by <out>''s name');
 Say('  DIMConsole list <image>            what is in an image');
 Say('  DIMConsole help                    this');
 Say('');
 Say('Conversions (as Save Image As, and the tape tools):');
 Say('  Commodore   .d64 .d71 .d81 .t64 .tap (and a 1541 disc as .g64)');
 Say('  Spectrum/Amstrad  .dsk (--type cpc-data, cpc-system, plus3, pcw) .tap .tzx .cdt');
 Say('  Dragon      .vdk .dsk;   floppy discs: .imd, .cfi');
 Say('  Sound       a tape to .wav .flac .wav.xz .flac.xz, and a recording into a tape');
 Say('');
 Say('Options:');
 Say('  --machine <m>  c64, vic20, c16 (Commodore tapes); spectrum, cpc, acorn, msx,');
 Say('                 dragon (the machine of a recording, if <out> does not say it)');
 Say('  --ntsc         NTSC timings (Commodore tapes)');
 Say('  --turbo        C64 Turbo Tape');
 Say('  --type <t>     the kind of Spectrum/Amstrad disc');
 Say('  --rate <n>     samples per second of the sound (22050, 44100, 48000, 96000)');
 Say('  --raw          keep what cannot be read of a recording as direct recording');
 Say('  --force        overwrite <out>');
 Say('');
 Say('Examples:');
 Say('  DIMConsole convert game.tap game.t64');
 Say('  DIMConsole convert game.tap game.d64');
 Say('  DIMConsole convert game.d64 game.tap --machine vic20 --ntsc');
 Say('  DIMConsole convert recording.flac game.d64 --machine vic20');
 Say('  DIMConsole convert game.tzx game.flac.xz');
end;

function RunCommandLine(var code: Integer): Boolean;
var cmd: String; args: TStringList; k: Integer; a: String;
begin
 Result:=False;
 code:=0;
 if ParamCount<1 then exit;
 cmd:=LowerCase(ParamStr(1));
 if not((cmd='convert')or(cmd='list')or(cmd='help')or(cmd='--help')or(cmd='-h')
       or(cmd='/?'))then exit;
 Result:=True;
 if(cmd='help')or(cmd='--help')or(cmd='-h')or(cmd='/?')then begin Usage; exit; end;
 OptMachine:=''; OptType:=''; OptNTSC:=False; OptTurbo:=False; OptRaw:=False;
 OptForce:=False; OptRate:=44100;
 args:=TStringList.Create;
 try
  k:=2;
  while k<=ParamCount do
  begin
   a:=ParamStr(k);
   if(Length(a)>2)and(Copy(a,1,2)='--')then
   begin
    a:=LowerCase(a);
    if(a='--machine')and(k<ParamCount)then begin inc(k); OptMachine:=ParamStr(k); end
    else if(a='--type')and(k<ParamCount)then begin inc(k); OptType:=ParamStr(k); end
    else if(a='--rate')and(k<ParamCount)then
    begin
     inc(k);
     OptRate:=StrToIntDef(ParamStr(k),0);
     if(OptRate<>22050)and(OptRate<>44100)and(OptRate<>48000)and(OptRate<>96000)then
     begin Fail('the rate is 22050, 44100, 48000 or 96000'); code:=2; exit; end;
    end
    else if a='--ntsc' then OptNTSC:=True
    else if a='--turbo' then OptTurbo:=True
    else if a='--raw' then OptRaw:=True
    else if a='--force' then OptForce:=True
    else begin Fail('unknown option '+ParamStr(k)); code:=2; exit; end;
   end
   else args.Add(a);
   inc(k);
  end;
  if cmd='list' then
  begin
   if args.Count<>1 then begin Fail('list <image>'); code:=2; exit; end;
   if not DoList(args[0]) then code:=1;
   exit;
  end;
  if args.Count<>2 then begin Fail('convert <input> <output> [options]'); code:=2; exit; end;
  try
   if not DoConvert(args[0],args[1]) then code:=1;
  except
   on E: Exception do begin Fail(E.Message); code:=1; end;
  end;
 finally
  args.Free;
 end;
end;

end.
