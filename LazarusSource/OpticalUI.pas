unit OpticalUI;

{
Windows of Disc Image Manager for CD, DVD and Blu-ray images:
 - how an image is saved (file systems; a new image or a new session);
 - reading a drive into an image, with what happens with the read errors;
 - looking for what is hidden on a disc.
The windows are made in code. They are updated only when something shown
changes, a few times a second at most.

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Math, DateUtils, Forms, Controls, StdCtrls, ExtCtrls,
     ComCtrls, Dialogs, Spin, DiscImage, OpticalCore, OpticalFS, OpticalBuild,
     OpticalDrive, DIMLang;

//Ask how to save, and save. False if not saved.
function OpticalSave(Image: TDiscImage;filename: String;var error: String): Boolean;
//Read a drive into an image: the image made, or ''
function OpticalReadDrive: String;
//Look for what is hidden. How many things were found.
function OpticalScan(Image: TDiscImage): Integer;
//The names of the folders of what is hidden, in the language of DIM
procedure OpticalTranslate;

implementation

type
 { TOptProgress: a small window that says how it is going }
 TOptProgress = class(TForm)
 public
  Lab : TLabel;
  Bar : TProgressBar;
  Stop: TButton;
  Cancelled: Boolean;
  Last: TDateTime;
  LastPos: Integer;
  procedure StopClick(Sender: TObject);
  procedure Step(done,total: Int64;var cancel: Boolean);
  procedure ScanStep(Sender: TObject);
 end;

 { TOptSaveForm }
 TOptSaveForm = class(TForm)
 public
  cbISO,cbJoliet,cbRR: TCheckBox;
  cbUDF: TComboBox;
  rgMode: TRadioGroup;
  edLabel: TEdit;
  procedure OKClick(Sender: TObject);
 end;

 { TDumpThread }
 TDumpThread = class(TThread)
 public
  Dumper: TODDumper;
  OutFile: String;
  Opt: TODDumpOptions;
  Ok: Boolean;
  Err: String;
  St: TODDumpState;
  CancelIt: Boolean;
  Form: TObject;
  procedure Execute; override;
  procedure Progress(const s: TODDumpState;var cancel: Boolean);
  procedure Show;
 end;

 { TOptDriveForm }
 TOptDriveForm = class(TForm)
 public
  cbDrive: TComboBox;
  lbInfo: TLabel;
  rgFormat: TRadioGroup;
  seRetries: TSpinEdit;
  lbTries: TLabel;
  cbSkip,cbSlow,cbECC: TCheckBox;
  edFile: TEdit;
  btBrowse,btRead,btStop,btClose: TButton;
  Bar: TProgressBar;
  lbPhase,lbPos,lbGood,lbBad,lbFixed,lbSpeed: TLabel;
  Thread: TDumpThread;
  Drive: TODDrive;
  Made: String;
  Devices: TStringList;
  procedure DriveChange(Sender: TObject);
  procedure SlowChange(Sender: TObject);
  procedure BrowseClick(Sender: TObject);
  procedure ReadClick(Sender: TObject);
  procedure StopClick(Sender: TObject);
  procedure CloseClick(Sender: TObject);
  procedure Done(Sender: TObject);
  procedure ShowState(const st: TODDumpState);
  procedure FormDestroy(Sender: TObject);
  procedure CloseQuery(Sender: TObject;var CanClose: Boolean);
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

//Only when it changes: no redrawing for nothing
procedure SetCap(l: TLabel;t: String);
begin
 if l.Caption<>t then l.Caption:=t;
end;

procedure OpticalTranslate;
begin
 OptLabelSessions  :=_T('[Earlier sessions]');
 OptLabelSession   :=_T('Session');
 OptLabelDeleted   :=_T('[Deleted]');
 OptLabelDeletedOne:=_T('Deleted');
 OptLabelUnalloc   :=_T('[Unallocated data]');
 OptLabelUnallocOne:=_T('Data of no file');
 OptLabelAudio     :=_T('[Audio tracks]');
 OptLabelAudioOne  :=_T('Audio track');
 OptLabelDamaged   :=_T('Damaged: %d sectors');
end;

{ TOptProgress }

function NewProgress(title: String): TOptProgress;
begin
 Result:=TOptProgress.CreateNew(nil);
 Result.Caption:=title;
 Result.BorderStyle:=bsDialog;
 Result.Position:=poScreenCenter;
 Result.SetBounds(0,0,420,120);
 Result.Lab:=Lbl(Result,12,10,'');
 Result.Bar:=TProgressBar.Create(Result);
 Result.Bar.Parent:=Result;
 Result.Bar.SetBounds(12,36,396,20);
 Result.Bar.Max:=1000;
 Result.Stop:=Btn(Result,308,72,100,_T('Stop'),@Result.StopClick);
 Result.LastPos:=-1;
end;

procedure TOptProgress.StopClick(Sender: TObject);
begin
 Cancelled:=True;
end;

procedure TOptProgress.Step(done,total: Int64;var cancel: Boolean);
var p: Integer;
begin
 if MilliSecondsBetween(Now,Last)<250 then exit;
 Last:=Now;
 p:=Round(done*1000/Max(1,total));
 if p<>LastPos then
 begin
  Bar.Position:=p;
  SetCap(Lab,Format('%d%%',[p div 10]));
  LastPos:=p;
 end;
 Application.ProcessMessages;
 cancel:=Cancelled;
end;

procedure TOptProgress.ScanStep(Sender: TObject);
var c: Boolean=False;
begin
 Step(ODScanPos,ODScanTotal,c);
 ODScanCancel:=c;
end;

{ TOptSaveForm }

procedure TOptSaveForm.OKClick(Sender: TObject);
begin
 if not(cbISO.Checked or(cbUDF.ItemIndex>0))then
 begin
  ShowMessage(_T('The image needs ISO 9660 or UDF'));
  exit;
 end;
 ModalResult:=mrOK;
end;

const
 UDFRevs: array[0..4] of Integer=(0,$0102,$0201,$0250,$0260);

function OpticalSave(Image: TDiscImage;filename: String;var error: String): Boolean;
var
 F: TOptSaveForm;
 P: TOptProgress;
 o: TODBuildOptions;
 i,y: Integer;
 same,raw: Boolean;
begin
 Result:=False;
 error:='';
 o:=Image.OptOptions;
 raw:=(LowerCase(ExtractFileExt(filename))='.cue')or(LowerCase(ExtractFileExt(filename))='.bin');
 //Is it the same image? Then it can have a new session
 same:=(Image.OptVolume<>nil)and(Image.OptVolume.Image<>nil)and(Image.OptVolume.Image.ImageName<>'')
   and((ExpandFileName(filename)=ExpandFileName(Image.Filename))
    or(ExpandFileName(ChangeFileExt(filename,'.bin'))=ExpandFileName(Image.OptVolume.Image.ImageName)));
 F:=TOptSaveForm.CreateNew(nil);
 try
  F.Caption:=_T('Save the CD/DVD/Blu-ray image');
  F.BorderStyle:=bsDialog;
  F.Position:=poScreenCenter;
  F.SetBounds(0,0,600,360);
  y:=12;
  Lbl(F,12,y,_T('Volume name'));
  F.edLabel:=TEdit.Create(F); F.edLabel.Parent:=F;
  F.edLabel.SetBounds(200,y-4,380,24); F.edLabel.Text:=o.VolumeID;
  F.edLabel.MaxLength:=32;
  inc(y,36);
  F.cbISO:=TCheckBox.Create(F); F.cbISO.Parent:=F; F.cbISO.SetBounds(12,y,570,22);
  F.cbISO.Caption:='ISO 9660'; F.cbISO.Checked:=o.ISO; inc(y,26);
  F.cbJoliet:=TCheckBox.Create(F); F.cbJoliet.Parent:=F; F.cbJoliet.SetBounds(28,y,560,22);
  F.cbJoliet.Caption:='Joliet ('+_T('long names for Windows')+')'; F.cbJoliet.Checked:=o.Joliet; inc(y,26);
  F.cbRR:=TCheckBox.Create(F); F.cbRR.Parent:=F; F.cbRR.SetBounds(28,y,560,22);
  F.cbRR.Caption:='Rock Ridge ('+_T('names, links and permissions for Linux and macOS')+')';
  F.cbRR.Checked:=o.RockRidge; inc(y,32);
  Lbl(F,12,y+4,'UDF');
  F.cbUDF:=TComboBox.Create(F); F.cbUDF.Parent:=F; F.cbUDF.Style:=csDropDownList;
  F.cbUDF.SetBounds(200,y,380,24);
  F.cbUDF.Items.Add(_T('No'));
  F.cbUDF.Items.Add('1.02 (DVD)');
  F.cbUDF.Items.Add('2.01');
  F.cbUDF.Items.Add('2.50 (Blu-ray)');
  F.cbUDF.Items.Add('2.60 (Ultra HD Blu-ray)');
  F.cbUDF.ItemIndex:=0;
  for i:=0 to High(UDFRevs) do if UDFRevs[i]=o.UDFRev then F.cbUDF.ItemIndex:=i;
  inc(y,40);
  F.rgMode:=TRadioGroup.Create(F); F.rgMode.Parent:=F;
  F.rgMode.SetBounds(12,y,568,90);
  F.rgMode.Caption:=_T('How');
  F.rgMode.Items.Add(_T('A new image, with everything in it'));
  F.rgMode.Items.Add(_T('A new session added to this one (the earlier ones stay on it)'));
  F.rgMode.ItemIndex:=0;
  if not same then F.rgMode.Items[1]:=F.rgMode.Items[1]+' - '+_T('only when saved over the same image');
  inc(y,104);
  Btn(F,372,y,100,_T('Save'),@F.OKClick).Default:=True;
  with Btn(F,480,y,100,_T('Cancel'),nil) do begin ModalResult:=mrCancel; Cancel:=True; end;
  F.Height:=y+44;
  if F.ShowModal<>mrOK then exit;
  o.VolumeID:=F.edLabel.Text;
  o.ISO:=F.cbISO.Checked;
  o.Joliet:=F.cbJoliet.Checked and o.ISO;
  o.RockRidge:=F.cbRR.Checked and o.ISO;
  o.UDFRev:=UDFRevs[F.cbUDF.ItemIndex];
  o.Append:=(F.rgMode.ItemIndex=1)and same;
  o.Raw:=raw;
 finally
  F.Free;
 end;
 Image.OptOptions:=o;
 P:=NewProgress(_T('Writing the image'));
 try
  P.Show;
  Application.ProcessMessages;
  Result:=Image.OptSave(filename,@P.Step,error);
 finally
  P.Free;
 end;
end;

function OpticalScan(Image: TDiscImage): Integer;
var P: TOptProgress;
begin
 P:=NewProgress(_T('Looking for hidden data'));
 try
  P.Show;
  Application.ProcessMessages;
  Result:=Image.OptDeepScan(@P.ScanStep);
 finally
  P.Free;
 end;
end;

{ TDumpThread }

procedure TDumpThread.Execute;
begin
 Dumper.OnProgress:=@Progress;
 Ok:=Dumper.Run(OutFile,Opt,Err);
end;

procedure TDumpThread.Progress(const s: TODDumpState;var cancel: Boolean);
begin
 St:=s;
 Synchronize(@Show);
 cancel:=CancelIt;
end;

procedure TDumpThread.Show;
begin
 TOptDriveForm(Form).ShowState(St);
end;

{ TOptDriveForm }

procedure TOptDriveForm.DriveChange(Sender: TObject);
var t: String;
begin
 if Drive<>nil then FreeAndNil(Drive);
 SetCap(lbInfo,'');
 if cbDrive.ItemIndex<0 then exit;
 t:=Devices[cbDrive.ItemIndex];
 Drive:=ODNewDrive(Copy(t,1,Pos(#9,t+#9)-1));
 if not Drive.Open then
 begin
  SetCap(lbInfo,Drive.LastError);
  FreeAndNil(Drive);
  exit;
 end;
 if not Drive.ReadInfo then
 begin
  SetCap(lbInfo,_T('No disc, or it cannot be read')+' ('+Drive.LastError+')');
  exit;
 end;
 t:=Drive.MediaName+', '+FormatFloat('0.0',Drive.Capacity*2048/1048576)+' MB';
 if Drive.IsCD and(Length(Drive.TOC)>0)then
 begin
  if Length(Drive.TOC)=1 then t:=t+', 1 '+_T('track')
  else t:=t+Format(', %d '+_T('tracks'),[Length(Drive.TOC)]);
  if Length(Drive.LeadOut)=1 then t:=t+', 1 '+_T('session')
  else t:=t+Format(', %d '+_T('sessions'),[Length(Drive.LeadOut)]);
 end;
 if Drive.Protection<>'' then
  t:=t+LineEnding+Format(_T('Protected against copying (%s): DIM does not decrypt it, so the protected parts cannot be read.'),[Drive.Protection]);
 SetCap(lbInfo,t);
 if not Drive.IsCD then rgFormat.ItemIndex:=0;
end;

//The tries only when the bad sectors are tried again
procedure TOptDriveForm.SlowChange(Sender: TObject);
begin
 seRetries.Enabled:=cbSlow.Checked;
 lbTries.Enabled:=cbSlow.Checked;
end;

procedure TOptDriveForm.BrowseClick(Sender: TObject);
var D: TSaveDialog;
begin
 D:=TSaveDialog.Create(Self);
 try
  if rgFormat.ItemIndex=1 then
  begin
   D.Filter:='BIN/CUE (*.cue)|*.cue'; D.DefaultExt:='cue';
  end
  else
  begin
   D.Filter:='ISO (*.iso)|*.iso'; D.DefaultExt:='iso';
  end;
  D.FileName:=edFile.Text;
  D.Options:=D.Options+[ofOverwritePrompt];
  if D.Execute then edFile.Text:=D.FileName;
 finally
  D.Free;
 end;
end;

procedure TOptDriveForm.ReadClick(Sender: TObject);
var f: String;
begin
 if Drive=nil then DriveChange(nil);
 if Drive=nil then exit;
 f:=edFile.Text;
 if f='' then begin BrowseClick(nil); f:=edFile.Text; end;
 if f='' then exit;
 if rgFormat.ItemIndex=1 then f:=ChangeFileExt(f,'.cue')
 else if LowerCase(ExtractFileExt(f))<>'.iso' then f:=ChangeFileExt(f,'.iso');
 edFile.Text:=f;
 if(rgFormat.ItemIndex=1)and not Drive.IsCD then
 begin
  ShowMessage(_T('Only CDs can be read as BIN/CUE: it will be an ISO'));
  rgFormat.ItemIndex:=0;
  f:=ChangeFileExt(f,'.iso');
  edFile.Text:=f;
 end;
 Thread:=TDumpThread.Create(True);
 //(it frees itself when it ends: freeing it in OnTerminate would wait for itself)
 Thread.FreeOnTerminate:=True;
 Thread.Form:=Self;
 Thread.Dumper:=TODDumper.Create(Drive);
 Thread.OutFile:=f;
 Thread.Opt:=ODDefaultDump;
 Thread.Opt.Raw:=rgFormat.ItemIndex=1;
 if cbSlow.Checked then Thread.Opt.Retries:=seRetries.Value else Thread.Opt.Retries:=0;
 Thread.Opt.Skip:=cbSkip.Checked;
 Thread.Opt.SlowDown:=cbSlow.Checked;
 Thread.Opt.Repair:=cbECC.Checked;
 Thread.OnTerminate:=@Done;
 btRead.Enabled:=False; btStop.Enabled:=True; btClose.Enabled:=False;
 cbDrive.Enabled:=False;
 Thread.Start;
end;

procedure TOptDriveForm.StopClick(Sender: TObject);
begin
 if Thread<>nil then Thread.CancelIt:=True;
end;

//The map of the sectors of an image read from a drive
function MapName(f: String): String;
begin
 if LowerCase(ExtractFileExt(f))='.cue' then f:=ChangeFileExt(f,'.bin');
 Result:=ExtractFileName(f)+'.map';
end;

procedure TOptDriveForm.Done(Sender: TObject);
var ok: Boolean; err,f: String; st: TODDumpState;
begin
 ok:=Thread.Ok; err:=Thread.Err; f:=Thread.OutFile;
 st:=Thread.Dumper.State;
 ShowState(st);
 Thread.Dumper.Free;
 Thread.Dumper:=nil;
 Thread:=nil;
 btRead.Enabled:=True; btStop.Enabled:=False; btClose.Enabled:=True;
 cbDrive.Enabled:=True;
 if ok then
 begin
  if st.Bad=1 then
   ShowMessage(Format(_T('The disc has been read. 1 sector could not be read: it is listed in %s, and DIM shows which file it is in. Reading again later goes on from there.'),
                      [MapName(f)]))
  else if st.Bad>1 then
   ShowMessage(Format(_T('The disc has been read. %d sectors could not be read: they are listed in %s, and DIM shows which files they are in. Reading again later goes on from there.'),
                      [st.Bad,MapName(f)]))
  else ShowMessage(_T('The disc has been read with no errors.'));
  Made:=f;
  ModalResult:=mrOK;
 end
 else if err<>'' then ShowMessage(_T(err));
end;

procedure TOptDriveForm.ShowState(const st: TODDumpState);
var t: String;
begin
 case st.Phase of
  1: t:=_T('Reading');
  2: t:=_T('Reading what was skipped');
  3: t:=_T('Reading sector by sector where there were errors');
  4: t:=_T('Trying again, slowly');
 else t:=_T('Done');
 end;
 SetCap(lbPhase,t);
 if st.Total>0 then
  if Bar.Position<>Round(st.Pos*1000/st.Total) then Bar.Position:=Round(st.Pos*1000/st.Total);
 SetCap(lbPos,Format(_T('Sector %d of %d'),[st.Pos,st.Total]));
 SetCap(lbGood,Format(_T('Read: %d'),[st.Good]));
 SetCap(lbBad,Format(_T('Unreadable: %d'),[st.Bad]));
 SetCap(lbFixed,Format(_T('Corrected with ECC: %d'),[st.Corrected]));
 SetCap(lbSpeed,FormatFloat('0',st.Speed)+' KB/s');
end;

procedure TOptDriveForm.CloseClick(Sender: TObject);
begin
 ModalResult:=mrCancel;
end;

procedure TOptDriveForm.CloseQuery(Sender: TObject;var CanClose: Boolean);
begin
 //Not while it is reading (stop it first)
 CanClose:=Thread=nil;
end;

procedure TOptDriveForm.FormDestroy(Sender: TObject);
begin
 if Drive<>nil then Drive.Free;
 Devices.Free;
end;

function OpticalReadDrive: String;
var
 F: TOptDriveForm;
 i,y: Integer;
begin
 Result:='';
 F:=TOptDriveForm.CreateNew(nil);
 try
  F.Caption:=_T('Read a CD, DVD or Blu-ray disc');
  F.BorderStyle:=bsDialog;
  F.Position:=poScreenCenter;
  F.OnDestroy:=@F.FormDestroy;
  F.OnCloseQuery:=@F.CloseQuery;
  F.SetBounds(0,0,600,520);
  y:=12;
  Lbl(F,12,y+4,_T('Drive'));
  F.cbDrive:=TComboBox.Create(F); F.cbDrive.Parent:=F; F.cbDrive.Style:=csDropDownList;
  F.cbDrive.SetBounds(120,y,384,24);
  Screen.Cursor:=crHourGlass;
  try
   F.Devices:=ODListDrives;
  finally
   Screen.Cursor:=crDefault;
  end;
  for i:=0 to F.Devices.Count-1 do
   F.cbDrive.Items.Add(Copy(F.Devices[i],Pos(#9,F.Devices[i])+1,MaxInt));
  F.cbDrive.OnChange:=@F.DriveChange;
  inc(y,32);
  F.lbInfo:=Lbl(F,12,y,'');
  F.lbInfo.WordWrap:=True; F.lbInfo.AutoSize:=False; F.lbInfo.SetBounds(12,y,492,48);
  inc(y,52);
  F.rgFormat:=TRadioGroup.Create(F); F.rgFormat.Parent:=F;
  F.rgFormat.SetBounds(12,y,492,70);
  F.rgFormat.Caption:=_T('Image');
  F.rgFormat.Items.Add('.iso ('+_T('the data; CD, DVD and Blu-ray')+')');
  F.rgFormat.Items.Add('.bin/.cue ('+_T('raw CD sectors, audio tracks too')+')');
  F.rgFormat.ItemIndex:=0;
  inc(y,80);
  Lbl(F,12,y+4,_T('File'));
  F.edFile:=TEdit.Create(F); F.edFile.Parent:=F; F.edFile.SetBounds(120,y,290,24);
  F.btBrowse:=Btn(F,416,y-2,88,'...',@F.BrowseClick);
  inc(y,36);
  F.cbSkip:=TCheckBox.Create(F); F.cbSkip.Parent:=F; F.cbSkip.SetBounds(12,y,492,22);
  F.cbSkip.Caption:=_T('After an error, skip ahead and come back later (as ddrescue)');
  F.cbSkip.Checked:=True; inc(y,24);
  //Off unless asked for: a hole in the dye of a CD-R does not read slower,
  //and trying again only takes a long time
  F.cbSlow:=TCheckBox.Create(F); F.cbSlow.Parent:=F; F.cbSlow.SetBounds(12,y,492,22);
  F.cbSlow.Caption:=_T('Try the bad sectors again at low speed');
  F.cbSlow.Checked:=False;
  F.cbSlow.OnChange:=@F.SlowChange;
  inc(y,26);
  F.lbTries:=Lbl(F,32,y+4,_T('Tries of a bad sector'));
  F.seRetries:=TSpinEdit.Create(F); F.seRetries.Parent:=F;
  F.seRetries.SetBounds(260,y,70,24); F.seRetries.MinValue:=1; F.seRetries.MaxValue:=99;
  F.seRetries.Value:=4;
  F.SlowChange(nil);
  inc(y,32);
  F.cbECC:=TCheckBox.Create(F); F.cbECC.Parent:=F; F.cbECC.SetBounds(12,y,492,22);
  F.cbECC.Caption:=_T('Correct raw CD sectors with their ECC');
  F.cbECC.Checked:=True; inc(y,32);
  F.Bar:=TProgressBar.Create(F); F.Bar.Parent:=F; F.Bar.SetBounds(12,y,492,20);
  F.Bar.Max:=1000; inc(y,28);
  F.lbPhase:=Lbl(F,12,y,''); inc(y,22);
  F.lbPos:=Lbl(F,12,y,''); F.lbSpeed:=Lbl(F,300,y,''); inc(y,22);
  F.lbGood:=Lbl(F,12,y,''); F.lbBad:=Lbl(F,200,y,''); F.lbFixed:=Lbl(F,340,y,''); inc(y,32);
  F.btRead:=Btn(F,192,y,100,_T('Read'),@F.ReadClick);
  F.btStop:=Btn(F,300,y,100,_T('Stop'),@F.StopClick); F.btStop.Enabled:=False;
  F.btClose:=Btn(F,408,y,96,_T('Close'),@F.CloseClick);
  F.Height:=y+44;
  if F.cbDrive.Items.Count=0 then SetCap(F.lbInfo,_T('No CD, DVD or Blu-ray drive has been found.'))
  else begin F.cbDrive.ItemIndex:=0; F.DriveChange(nil); end;
  if F.ShowModal=mrOK then Result:=F.Made;
 finally
  F.Free;
 end;
end;

end.
