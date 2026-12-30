unit TapeAudioUI;

{
Windows of Disc Image Manager for tapes as sound:
 - a tape (Commodore .tap, or a disc or .t64 made into one; Spectrum .tap,
   TZX, CDT) saved as a WAV or FLAC recording;
 - a WAV or FLAC recording read into a Commodore .tap, a TZX or a CDT.
The windows are made in code.

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Graphics,
     Dialogs, Process,
     {$IFDEF WINDOWS}MMSystem,{$ENDIF}
     DiscImage, TapeAudio, DIMLang;

//Can this image be made into sound?
function TapeAudioCanExport(Image: TDiscImage): Boolean;
//Save it as sound. '' if done, else what went wrong (or 'cancelled')
function TapeAudioExport(Image: TDiscImage): String;
//Read a recording into a tape: the tape made, or ''
function TapeAudioImport: String;
//Play the tape through the computer's sound output ('' if it started)
function TapeAudioPlay(Image: TDiscImage): String;
procedure TapeAudioStop;
function TapeAudioPlaying: Boolean;

var
 //Called when the playing stops (the window is closed, or it is stopped)
 TapeAudioOnStop: TNotifyEvent=nil;

implementation

type
 TAudioForm = class(TForm)
  procedure OKClick(Sender: TObject);
  procedure TargetChange(Sender: TObject);
 public
  rgTarget: TRadioGroup;
  rgVideo : TRadioGroup;
  cbRate  : TComboBox;
  cbRaw   : TCheckBox;
 end;

function Lbl(f: TWinControl;x,y: Integer;t: String): TLabel;
begin
 Result:=TLabel.Create(f);
 Result.Parent:=f;
 Result.Left:=x; Result.Top:=y;
 Result.Caption:=t;
end;

function Btn(f: TWinControl;x,y,w: Integer;t: String;ev: TNotifyEvent): TButton;
begin
 Result:=TButton.Create(f);
 Result.Parent:=f;
 Result.SetBounds(x,y,w,28);
 Result.Caption:=t;
 Result.OnClick:=ev;
end;

procedure TAudioForm.OKClick(Sender: TObject);
begin
 ModalResult:=mrOK;
end;

//PAL/NTSC only for the Commodore machines, the unrecognised sound only for the others
procedure TAudioForm.TargetChange(Sender: TObject);
begin
 if rgTarget=nil then exit;
 if rgVideo<>nil then rgVideo.Enabled:=rgTarget.ItemIndex<=2;
 if cbRaw<>nil then cbRaw.Enabled:=rgTarget.ItemIndex in[3,4];
end;

function IsTapeImage(Image: TDiscImage): Boolean;
begin
 Result:=((Image.MajorFormatNumber=diCommodore)and(Image.MinorFormatNumber=6))
       or((Image.MajorFormatNumber=diSinclair)and(Image.MinorFormatNumber in[2,3,4]))
       or(Image.MajorFormatNumber=diAcornUEF)
       or(Image.MajorFormatNumber=diMSX)
       or((Image.MajorFormatNumber=diDragon)and(Image.MinorFormatNumber=4));
end;

function TapeAudioCanExport(Image: TDiscImage): Boolean;
begin
 Result:=(Image<>nil)and(IsTapeImage(Image)or(Image.MajorFormatNumber=diCommodore));
end;

function ReadAll(const f: String): TAudioBytes;
var S: TFileStream;
begin
 Result:=nil;
 S:=TFileStream.Create(f,fmOpenRead OR fmShareDenyNone);
 try
  SetLength(Result,S.Size);
  if Length(Result)>0 then S.ReadBuffer(Result[0],Length(Result));
 finally
  S.Free;
 end;
end;

const
 Rates: array[0..3] of Integer=(22050,44100,48000,96000);

{------------------------------------------------------------------------------}
//Playing: Windows plays the WAV itself; macOS has afplay; Linux paplay or aplay
{------------------------------------------------------------------------------}
var
 Player : TProcess=nil;
 Playing: Boolean=False;

function StartPlaying(const wav: String): String;
{$IFNDEF WINDOWS}
var exe: String;
{$ENDIF}
begin
 Result:='';
 {$IFDEF WINDOWS}
 if not PlaySound(PChar(wav),0,SND_FILENAME OR SND_ASYNC OR SND_NODEFAULT) then
  exit(_T('The sound could not be played'));
 Playing:=True;
 {$ELSE}
 {$IFDEF DARWIN}
 exe:='/usr/bin/afplay';
 {$ELSE}
 exe:=ExeSearch('paplay',GetEnvironmentVariable('PATH'));
 if exe='' then exe:=ExeSearch('aplay',GetEnvironmentVariable('PATH'));
 {$ENDIF}
 if(exe='')or not FileExists(exe) then exit(_T('There is no program to play sound on this computer'));
 Player:=TProcess.Create(nil);
 Player.Executable:=exe;
 Player.Parameters.Add(wav);
 Player.Options:=[];
 try
  Player.Execute;
  Playing:=True;
 except
  FreeAndNil(Player);
  Result:=_T('The sound could not be played');
 end;
 {$ENDIF}
end;

procedure TapeAudioStopSound;
begin
 {$IFDEF WINDOWS}
 if Playing then PlaySound(nil,0,0);
 {$ELSE}
 if Player<>nil then
 begin
  if Player.Running then Player.Terminate(0);
  FreeAndNil(Player);
 end;
 {$ENDIF}
 Playing:=False;
end;


{------------------------------------------------------------------------------}
//The player: the wave as it sounds, and where in the tape it is
{------------------------------------------------------------------------------}
type
 TPlayerForm = class(TForm)
 private
  A        : TAudio;
  Wave     : TPaintBox;
  Bmp      : TBitmap;
  Bar      : TTrackBar;
  lbTime   : TLabel;
  btnPause : TButton;
  Tick     : TTimer;
  BasePos  : Int64;    //The sample where the sound started
  Started  : QWord;    //When (ms)
  Running  : Boolean;
  Shown    : Int64;    //The sample the wave was last drawn at
  ShownSec : Integer;
  SetBar   : Boolean;
  SeekTo   : Int64;    //A move of the bar, not yet played (-1 none)
  SeekAt   : QWord;
  Part     : Integer;  //Which of the two sound files is next
  procedure PlayFrom(pos: Int64);
  procedure HaltSound;
  function NowPos: Int64;
  procedure WavePaint(Sender: TObject);
  procedure TickTimer(Sender: TObject);
  procedure BarChange(Sender: TObject);
  procedure PauseClick(Sender: TObject);
  procedure StopClick(Sender: TObject);
  procedure FormClose(Sender: TObject; var CloseAction: TCloseAction);
  procedure ShowTime(pos: Int64);
 public
  constructor Make(const audio: TAudio;const title: String);
  destructor Destroy; override;
 end;

var
 Player2: TPlayerForm=nil;

const
 WaveMs = 40; //How much of the sound the wave shows (ms)

function TimeText(s: Integer): String;
begin
 Result:=IntToStr(s div 60)+':'+Format('%.2d',[s mod 60]);
end;

constructor TPlayerForm.Make(const audio: TAudio;const title: String);
var y: Integer;
begin
 inherited CreateNew(nil);
 A:=audio;
 Caption:=_T('Play the tape')+' - '+title;
 BorderStyle:=bsSingle;
 BorderIcons:=[biSystemMenu,biMinimize];
 Position:=poScreenCenter;
 SetBounds(0,0,660,290);
 Wave:=TPaintBox.Create(Self);
 Wave.Parent:=Self;
 Wave.SetBounds(12,12,636,170);
 Wave.OnPaint:=@WavePaint;
 Bmp:=TBitmap.Create;
 Bmp.SetSize(Wave.Width,Wave.Height);
 y:=192;
 Bar:=TTrackBar.Create(Self);
 Bar.Parent:=Self;
 Bar.SetBounds(12,y,636,30);
 Bar.Min:=0;
 //In tenths of a second
 Bar.Max:=Max(1,Length(A.Samples)*10 div Max(1,A.Rate));
 Bar.TickStyle:=tsNone;
 Bar.LineSize:=10;  //A second with the arrow keys
 Bar.PageSize:=100; //Ten seconds
 Bar.OnChange:=@BarChange;
 inc(y,40);
 lbTime:=TLabel.Create(Self);
 lbTime.Parent:=Self;
 lbTime.Left:=12; lbTime.Top:=y+6;
 btnPause:=Btn(Self,440,y,100,_T('Pause'),@PauseClick);
 Btn(Self,548,y,100,_T('Stop'),@StopClick).Cancel:=True;
 Height:=y+44;
 OnClose:=@FormClose;
 SeekTo:=-1;
 Shown:=-1; ShownSec:=-1;
 Tick:=TTimer.Create(Self);
 Tick.Interval:=40;
 Tick.OnTimer:=@TickTimer;
 PlayFrom(0);
end;

destructor TPlayerForm.Destroy;
begin
 Bmp.Free;
 inherited Destroy;
end;

//The sample being heard now
function TPlayerForm.NowPos: Int64;
begin
 if Running then
  Result:=Min(Int64(Length(A.Samples)),BasePos+Int64(GetTickCount64-Started)*A.Rate div 1000)
 else Result:=BasePos;
end;

procedure TPlayerForm.HaltSound;
begin
 BasePos:=NowPos;
 Running:=False;
 TapeAudioStopSound;
end;

//Play from a sample: the rest of the tape is written to a sound file of our own
//(two of them in turn, as the one playing may still be in use)
procedure TPlayerForm.PlayFrom(pos: Int64);
var B: TAudio; fn,r: String;
begin
 TapeAudioStopSound;
 Running:=False;
 BasePos:=Max(0,Min(pos,Int64(Length(A.Samples))));
 if BasePos>=Length(A.Samples) then begin btnPause.Caption:=_T('Play'); exit; end;
 B.Rate:=A.Rate;
 B.Samples:=Copy(A.Samples,BasePos,Length(A.Samples)-BasePos);
 fn:=GetTempDir+'dim-tape-playing-'+IntToStr(Part)+'.wav';
 Part:=1-Part;
 if not AudioSaveWAV(fn,B,16) then r:=_T('The sound file could not be written')
 else r:=StartPlaying(fn);
 if r<>'' then begin ShowMessage(r); btnPause.Caption:=_T('Play'); exit; end;
 Started:=GetTickCount64;
 Running:=True;
 btnPause.Caption:=_T('Pause');
end;

procedure TPlayerForm.ShowTime(pos: Int64);
var sec: Integer;
begin
 sec:=pos div Max(1,A.Rate);
 if sec=ShownSec then exit; //Only when it changes
 ShownSec:=sec;
 lbTime.Caption:=TimeText(sec)+' / '+TimeText(Length(A.Samples) div Max(1,A.Rate));
end;

procedure TPlayerForm.TickTimer(Sender: TObject);
var pos: Int64;
begin
 //A move of the bar is played once it has stopped moving for a moment
 if(SeekTo>=0)and(GetTickCount64-SeekAt>=250)then
 begin
  pos:=SeekTo;
  SeekTo:=-1;
  if Running or(btnPause.Caption=_T('Pause'))then PlayFrom(pos) else BasePos:=pos;
 end;
 if SeekTo>=0 then pos:=SeekTo else pos:=NowPos;
 //At the end
 if Running and(pos>=Length(A.Samples))then
 begin
  HaltSound;
  BasePos:=Length(A.Samples);
  btnPause.Caption:=_T('Play');
 end;
 //Only what has changed is drawn again
 if pos<>Shown then
 begin
  Shown:=pos;
  Wave.Invalidate;
  if SeekTo<0 then
  begin
   SetBar:=True;
   Bar.Position:=pos*10 div Max(1,A.Rate);
   SetBar:=False;
  end;
 end;
 ShowTime(pos);
end;

procedure TPlayerForm.BarChange(Sender: TObject);
begin
 if SetBar then exit;
 SeekTo:=Int64(Bar.Position)*A.Rate div 10;
 SeekAt:=GetTickCount64;
end;

procedure TPlayerForm.PauseClick(Sender: TObject);
begin
 if Running then
 begin
  HaltSound;
  btnPause.Caption:=_T('Continue');
 end
 else if BasePos>=Length(A.Samples) then PlayFrom(0) //From the start again
 else PlayFrom(BasePos);
end;

procedure TPlayerForm.StopClick(Sender: TObject);
begin
 Close;
end;

procedure TPlayerForm.FormClose(Sender: TObject; var CloseAction: TCloseAction);
begin
 Tick.Enabled:=False;
 TapeAudioStopSound;
 Running:=False;
 CloseAction:=caFree;
 Player2:=nil;
 DeleteFile(GetTempDir+'dim-tape-playing-0.wav');
 DeleteFile(GetTempDir+'dim-tape-playing-1.wav');
 if Assigned(TapeAudioOnStop) then TapeAudioOnStop(nil);
end;

//The wave: what is being heard in the middle, a little before and after it
procedure TPlayerForm.WavePaint(Sender: TObject);
var w,h,x,mid,span,i: Integer; first,j0,j1: Int64; lo,hi,v: Integer; C: TCanvas;
begin
 w:=Bmp.Width; h:=Bmp.Height;
 C:=Bmp.Canvas;
 C.Brush.Color:=clBlack;
 C.FillRect(0,0,w,h);
 mid:=h div 2;
 C.Pen.Color:=$404040;
 C.Line(0,mid,w,mid);
 span:=Max(w,A.Rate*WaveMs div 1000);
 first:=Shown-span div 2;
 if first+span>Length(A.Samples) then first:=Length(A.Samples)-span;
 if first<0 then first:=0;
 for x:=0 to w-1 do
 begin
  j0:=first+Int64(x)*span div w;
  j1:=first+Int64(x+1)*span div w;
  if j1<=j0 then j1:=j0+1;
  lo:=MaxInt; hi:=-MaxInt;
  //(from the last sample of the column before, so that the wave joins up)
  for i:=Integer(j0)-1 to Integer(j1)-1 do
   if(i>=0)and(i<Length(A.Samples))then
   begin
    v:=A.Samples[i];
    if v<lo then lo:=v;
    if v>hi then hi:=v;
   end;
  if lo>hi then continue;
  C.Brush.Color:=clLime;
  C.FillRect(x,mid-hi*(mid-4) div 32768,x+1,mid-lo*(mid-4) div 32768+1);
 end;
 //Where it is now
 C.Pen.Color:=clYellow;
 x:=(Shown-first)*w div span;
 C.Line(x,0,x,h);
 Wave.Canvas.Draw(0,0,Bmp);
end;

procedure TapeAudioStop;
begin
 if Player2<>nil then Player2.Close else TapeAudioStopSound;
end;

function TapeAudioPlaying: Boolean;
begin
 Result:=Player2<>nil;
end;

function TapeAudioMake(Image: TDiscImage;play: Boolean): String;
var
 F      : TAudioForm;
 D      : TSaveDialog;
 C      : TDiscImage;
 tmp,fn : String;
 tape   : TAudioBytes;
 A      : TAudio;
 skipped: Integer;
 y,rate : Integer;
 asTap  : Boolean;
 plat   : Byte;
 ntsc   : Boolean;
begin
 Result:='';
 if not TapeAudioCanExport(Image) then exit(_T('This image cannot be made into sound'));
 asTap:=IsTapeImage(Image);
 plat:=0; ntsc:=False;
 //A tape needs no questions to be played
 if play and asTap then rate:=44100
 else
 begin
 F:=TAudioForm.CreateNew(nil);
 try
  if play then F.Caption:=_T('Play the tape') else
  F.Caption:=_T('Save the tape as sound');
  F.BorderStyle:=bsDialog;
  F.Position:=poScreenCenter;
  F.SetBounds(0,0,420,300);
  y:=12;
  if not asTap then
  begin
   //A disc or a .t64: which machine's tape
   F.rgTarget:=TRadioGroup.Create(F); F.rgTarget.Parent:=F;
   F.rgTarget.SetBounds(12,y,190,100);
   F.rgTarget.Caption:=_T('Machine');
   F.rgTarget.Items.Add('Commodore 64');
   F.rgTarget.Items.Add('VIC-20');
   F.rgTarget.Items.Add('C16 / Plus/4');
   F.rgTarget.ItemIndex:=0;
   F.rgVideo:=TRadioGroup.Create(F); F.rgVideo.Parent:=F;
   F.rgVideo.SetBounds(212,y,190,100);
   F.rgVideo.Caption:=_T('Video');
   F.rgVideo.Items.Add('PAL');
   F.rgVideo.Items.Add('NTSC');
   F.rgVideo.ItemIndex:=0;
   inc(y,112);
  end;
  Lbl(F,12,y+4,_T('Samples per second'));
  F.cbRate:=TComboBox.Create(F); F.cbRate.Parent:=F; F.cbRate.Style:=csDropDownList;
  F.cbRate.SetBounds(212,y,190,24);
  for rate in Rates do F.cbRate.Items.Add(IntToStr(rate));
  F.cbRate.ItemIndex:=1;
  inc(y,40);
  if play then Btn(F,194,y,100,_T('Play'),@F.OKClick).Default:=True
  else Btn(F,194,y,100,_T('Save'),@F.OKClick).Default:=True;
  with Btn(F,302,y,100,_T('Cancel'),nil) do begin ModalResult:=mrCancel; Cancel:=True; end;
  F.Height:=y+44;
  if F.ShowModal<>mrOK then exit('cancelled');
  rate:=Rates[F.cbRate.ItemIndex];
  if not asTap then
  begin
   plat:=F.rgTarget.ItemIndex;
   ntsc:=F.rgVideo.ItemIndex=1;
  end;
 finally
  F.Free;
 end;
 end;
 //Where to (to play: files of the player's own)
 if play then fn:=''
 else
 begin
 D:=TSaveDialog.Create(nil);
 try
  D.Title:=_T('Save the tape as sound');
  //WAV and FLAC, as they are or compressed with xz (at its most: a recording
  //of a tape takes a tenth of the room, and nothing is lost)
  D.Filter:=_T('WAV sound')+' (*.wav)|*.wav|'
           +_T('WAV sound compressed with xz')+' (*.wav.xz)|*.wav.xz|'
           +_T('FLAC sound')+' (*.flac)|*.flac|'
           +_T('FLAC sound compressed with xz')+' (*.flac.xz)|*.flac.xz';
  D.FilterIndex:=3;
  D.DefaultExt:='flac';
  D.FileName:=AudioFileName(ChangeFileExt(ExtractFileName(Image.Filename),''),'.flac');
  D.Options:=D.Options+[ofOverwritePrompt];
  if not D.Execute then exit('cancelled');
  case D.FilterIndex of
   1: fn:=AudioFileName(D.FileName,'.wav');
   2: fn:=AudioFileName(D.FileName,'.wav.xz');
   4: fn:=AudioFileName(D.FileName,'.flac.xz');
  else fn:=AudioFileName(D.FileName,'.flac');
  end;
 finally
  D.Free;
 end;
 end;
 Screen.Cursor:=crHourGlass;
 tmp:=GetTempFileName(GetTempDir,'dimtape');
 try
  try
   //The tape as it is now (a copy, so that the image open is not touched)
   if asTap then
   begin
    C:=TDiscImage.Create(Image);
    try
     if not C.SaveToFile(tmp) then exit(_T('The tape could not be prepared'));
    finally
     C.Free;
    end;
   end
   else
    if not Image.SaveTAP(tmp,plat,ntsc,skipped) then
     exit(_T('There are no PRG or SEQ files to put on a tape'));
   tape:=ReadAll(tmp);
   if not TapeToAudio(tape,rate,A) then exit(_T('The tape has no sound'));
   if play then
   begin
    //In a window that shows the wave and where in the tape it is
    TapeAudioStop;
    Player2:=TPlayerForm.Make(A,ExtractFileName(Image.Filename));
    Player2.Show;
    exit;
   end;
   if not AudioSave(fn,A,16) then exit(_T('The sound file could not be written'));
  except
   on E: Exception do Result:=E.Message;
  end;
 finally
  if FileExists(tmp) then DeleteFile(tmp);
  Screen.Cursor:=crDefault;
 end;
end;

function TapeAudioExport(Image: TDiscImage): String;
begin
 Result:=TapeAudioMake(Image,False);
end;

function TapeAudioPlay(Image: TDiscImage): String;
begin
 Result:=TapeAudioMake(Image,True);
end;

function TapeAudioImport: String;
var
 F     : TAudioForm;
 O     : TOpenDialog;
 D     : TSaveDialog;
 src,fn,err,msg: String;
 srcs  : TStringList;
 tapes : array of TAudioBytes;
 i,best,bestlost,lost,fixed,still: Integer;
 T     : TDiscImage;
 tmp   : String;
 A     : TAudio;
 tape  : TAudioBytes;
 rep   : TAudioReport;
 target: TAudioTarget;
 ntsc,keep: Boolean;
 y     : Integer;
 S     : TFileStream;
begin
 Result:='';
 O:=TOpenDialog.Create(nil);
 try
  O.Title:=_T('Read a tape from a sound recording');
  O.Filter:=_T('Sound')+' (*.wav, *.flac, *.wav.xz, *.flac.xz)|*.wav;*.WAV;*.flac;*.FLAC;*.xz;*.XZ|'
           +_T('All files')+'|*';
  //(several recordings of the same tape can be chosen: they are combined)
  O.Options:=O.Options+[ofAllowMultiSelect];
  if not O.Execute then exit;
  srcs:=TStringList.Create;
  srcs.Assign(O.Files);
  if srcs.Count=0 then srcs.Add(O.FileName);
  src:=srcs[0];
 finally
  O.Free;
 end;
 F:=TAudioForm.CreateNew(nil);
 try
  F.Caption:=_T('Read a tape from a sound recording');
  F.BorderStyle:=bsDialog;
  F.Position:=poScreenCenter;
  F.SetBounds(0,0,460,300);
  y:=12;
  F.rgTarget:=TRadioGroup.Create(F); F.rgTarget.Parent:=F;
  F.rgTarget.SetBounds(12,y,250,216);
  F.rgTarget.Caption:=_T('Machine');
  F.rgTarget.Items.Add('Commodore 64 (.tap)');
  F.rgTarget.Items.Add('VIC-20 (.tap)');
  F.rgTarget.Items.Add('C16 / Plus/4 (.tap)');
  F.rgTarget.Items.Add('ZX Spectrum (.tzx)');
  F.rgTarget.Items.Add('Amstrad CPC (.cdt)');
  F.rgTarget.Items.Add('Acorn BBC Micro / Electron (.uef)');
  F.rgTarget.Items.Add('MSX (.cas)');
  F.rgTarget.Items.Add('Dragon / CoCo (.cas)');
  F.rgTarget.ItemIndex:=0;
  F.rgTarget.OnClick:=@F.TargetChange;
  F.rgVideo:=TRadioGroup.Create(F); F.rgVideo.Parent:=F;
  F.rgVideo.SetBounds(272,y,170,80);
  F.rgVideo.Caption:=_T('Video');
  F.rgVideo.Items.Add('PAL');
  F.rgVideo.Items.Add('NTSC');
  F.rgVideo.ItemIndex:=0;
  inc(y,226);
  F.cbRaw:=TCheckBox.Create(F); F.cbRaw.Parent:=F;
  F.cbRaw.SetBounds(12,y,430,22);
  F.cbRaw.Caption:=_T('Keep the sound that is not a standard block (turbo loaders)');
  F.cbRaw.Checked:=True;
  inc(y,36);
  F.TargetChange(nil);
  Btn(F,234,y,100,_T('Read'),@F.OKClick).Default:=True;
  with Btn(F,342,y,100,_T('Cancel'),nil) do begin ModalResult:=mrCancel; Cancel:=True; end;
  F.Height:=y+44;
  if F.ShowModal<>mrOK then exit;
  target:=TAudioTarget(F.rgTarget.ItemIndex);
  ntsc:=F.rgVideo.ItemIndex=1;
  keep:=F.cbRaw.Checked;
 finally
  F.Free;
 end;
 D:=TSaveDialog.Create(nil);
 try
  D.Title:=_T('Save the tape');
  D.FileName:=ChangeFileExt(ExtractFileName(src),AudioTargetExt(target));
  D.DefaultExt:=Copy(AudioTargetExt(target),2,3);
  D.Filter:=_T('Tape')+' (*'+AudioTargetExt(target)+')|*'+AudioTargetExt(target);
  D.Options:=D.Options+[ofOverwritePrompt];
  if not D.Execute then exit;
  fn:=D.FileName;
 finally
  D.Free;
 end;
 Screen.Cursor:=crHourGlass;
 fixed:=0; still:=0; best:=0;
 try
  //Each recording into a tape
  tapes:=nil;
  SetLength(tapes,srcs.Count);
  for i:=0 to srcs.Count-1 do
  begin
   if not AudioLoad(srcs[i],A,err) then
   begin
    Screen.Cursor:=crDefault;
    ShowMessage(_T('The recording could not be read')+': '+ExtractFileName(srcs[i])+': '+err);
    exit;
   end;
   if not AudioToTape(A,target,ntsc,keep,tapes[i],rep) then
   begin
    Screen.Cursor:=crDefault;
    ShowMessage(_T('No tape signal has been found in the recording')+': '+ExtractFileName(srcs[i]));
    exit;
   end;
  end;
  tape:=tapes[0];
  if srcs.Count>1 then
   if target in[atSpectrum,atCPC] then
   begin
    //Block by block: each damaged block from a recording that read it right
    tape:=MergeTZX(tapes,target=atCPC,fixed,still);
   end
   else
   if target in[atAcorn,atMSX,atDragon] then
   begin
    //Acorn, MSX, Dragon: the recording with the fewest damaged blocks
    bestlost:=MaxInt;
    for i:=0 to Length(tapes)-1 do
    begin
     if not AudioLoad(srcs[i],A,err) then continue;
     AudioToTape(A,target,ntsc,keep,tape,rep);
     if rep.BadSums<bestlost then begin bestlost:=rep.BadSums; best:=i; end;
    end;
    tape:=tapes[best];
    still:=bestlost;
   end
   else
   begin
    //Commodore: the recording with the fewest blocks that could not be read
    bestlost:=MaxInt;
    tmp:=GetTempFileName(GetTempDir,'dimtap')+'.tap';
    for i:=0 to Length(tapes)-1 do
    begin
     S:=TFileStream.Create(tmp,fmCreate);
     try S.WriteBuffer(tapes[i][0],Length(tapes[i])); finally S.Free; end;
     T:=TDiscImage.Create;
     try
      if T.LoadFromFile(tmp) then lost:=T.TapLostBlocks else lost:=MaxInt-1;
     finally
      T.Free;
     end;
     if lost<bestlost then begin bestlost:=lost; best:=i; end;
    end;
    if FileExists(tmp) then DeleteFile(tmp);
    tape:=tapes[best];
    still:=bestlost;
   end;
  S:=TFileStream.Create(fn,fmCreate);
  try
   S.WriteBuffer(tape[0],Length(tape));
  finally
   S.Free;
  end;
 finally
  Screen.Cursor:=crDefault;
 end;
 //What was found
 if srcs.Count>1 then
 begin
  if target in[atSpectrum,atCPC] then
   msg:=Format(_T('%d recordings have been combined: %d damaged blocks have been taken from the other recordings, %d are still damaged.'),[srcs.Count,fixed,still])
  else
   msg:=Format(_T('%d recordings: the one with the fewest blocks that could not be read has been kept (%s, %d).'),[srcs.Count,ExtractFileName(srcs[best]),still]);
  srcs.Free;
  ShowMessage(msg);
  Result:=fn;
  exit;
 end;
 srcs.Free;
 if target in[atC64,atVIC20,atC16] then
  msg:=Format(_T('%d pulses have been read from %.0f seconds of sound.'),[rep.Blocks,rep.Seconds])
 else if target in[atAcorn,atMSX,atDragon] then
 begin
  msg:=Format(_T('%d blocks have been read from %.0f seconds of sound.'),[rep.Blocks,rep.Seconds]);
  if rep.BadSums>0 then
   msg:=msg+' '+Format(_T('%d of them have a wrong checksum: those parts of the recording are damaged.'),[rep.BadSums]);
 end
 else
 begin
  msg:=Format(_T('%d blocks have been read from %.0f seconds of sound.'),[rep.Blocks,rep.Seconds]);
  if rep.BadSums>0 then
   msg:=msg+' '+Format(_T('%d of them have a wrong checksum: those parts of the recording are damaged.'),[rep.BadSums]);
  if rep.Raw>0 then
   msg:=msg+' '+Format(_T('%d stretches of other sound have been kept as they are.'),[rep.Raw]);
 end;
 ShowMessage(msg);
 Result:=fn;
end;

finalization
 TapeAudioStop;
end.
