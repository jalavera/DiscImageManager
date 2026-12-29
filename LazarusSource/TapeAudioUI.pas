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

uses Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs,
     DiscImage, TapeAudio, DIMLang;

//Can this image be made into sound?
function TapeAudioCanExport(Image: TDiscImage): Boolean;
//Save it as sound. '' if done, else what went wrong (or 'cancelled')
function TapeAudioExport(Image: TDiscImage): String;
//Read a recording into a tape: the tape made, or ''
function TapeAudioImport: String;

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
 if cbRaw<>nil then cbRaw.Enabled:=rgTarget.ItemIndex>=3;
end;

function IsTapeImage(Image: TDiscImage): Boolean;
begin
 Result:=((Image.MajorFormatNumber=diCommodore)and(Image.MinorFormatNumber=6))
       or((Image.MajorFormatNumber=diSinclair)and(Image.MinorFormatNumber in[2,3,4]));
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

function TapeAudioExport(Image: TDiscImage): String;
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
 F:=TAudioForm.CreateNew(nil);
 try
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
  Btn(F,194,y,100,_T('Save'),@F.OKClick).Default:=True;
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
 //Where to
 D:=TSaveDialog.Create(nil);
 try
  D.Title:=_T('Save the tape as sound');
  D.Filter:=_T('FLAC sound')+' (*.flac)|*.flac|'+_T('WAV sound')+' (*.wav)|*.wav';
  D.DefaultExt:='flac';
  D.FileName:=ChangeFileExt(ExtractFileName(Image.Filename),'.flac');
  D.Options:=D.Options+[ofOverwritePrompt];
  if not D.Execute then exit('cancelled');
  fn:=D.FileName;
  if(D.FilterIndex=2)and(LowerCase(ExtractFileExt(fn))<>'.wav')then fn:=ChangeFileExt(fn,'.wav');
  if(D.FilterIndex=1)and(LowerCase(ExtractFileExt(fn))<>'.flac')then fn:=ChangeFileExt(fn,'.flac');
 finally
  D.Free;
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
   if not AudioSave(fn,A,16) then exit(_T('The sound file could not be written'));
  except
   on E: Exception do Result:=E.Message;
  end;
 finally
  if FileExists(tmp) then DeleteFile(tmp);
  Screen.Cursor:=crDefault;
 end;
end;

function TapeAudioImport: String;
var
 F     : TAudioForm;
 O     : TOpenDialog;
 D     : TSaveDialog;
 src,fn,err,msg: String;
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
  O.Filter:=_T('Sound')+' (*.wav, *.flac)|*.wav;*.WAV;*.flac;*.FLAC|'+_T('All files')+'|*';
  if not O.Execute then exit;
  src:=O.FileName;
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
  F.rgTarget.SetBounds(12,y,220,150);
  F.rgTarget.Caption:=_T('Machine');
  F.rgTarget.Items.Add('Commodore 64 (.tap)');
  F.rgTarget.Items.Add('VIC-20 (.tap)');
  F.rgTarget.Items.Add('C16 / Plus/4 (.tap)');
  F.rgTarget.Items.Add('ZX Spectrum (.tzx)');
  F.rgTarget.Items.Add('Amstrad CPC (.cdt)');
  F.rgTarget.ItemIndex:=0;
  F.rgTarget.OnClick:=@F.TargetChange;
  F.rgVideo:=TRadioGroup.Create(F); F.rgVideo.Parent:=F;
  F.rgVideo.SetBounds(242,y,200,80);
  F.rgVideo.Caption:=_T('Video');
  F.rgVideo.Items.Add('PAL');
  F.rgVideo.Items.Add('NTSC');
  F.rgVideo.ItemIndex:=0;
  inc(y,160);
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
 try
  if not AudioLoad(src,A,err) then
  begin
   Screen.Cursor:=crDefault;
   ShowMessage(_T('The recording could not be read')+': '+err);
   exit;
  end;
  if not AudioToTape(A,target,ntsc,keep,tape,rep) then
  begin
   Screen.Cursor:=crDefault;
   ShowMessage(_T('No tape signal has been found in the recording'));
   exit;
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
 if target in[atC64,atVIC20,atC16] then
  msg:=Format(_T('%d pulses have been read from %.0f seconds of sound.'),[rep.Blocks,rep.Seconds])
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

end.
