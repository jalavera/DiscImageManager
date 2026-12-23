unit UnknownDiscUnit;

{
Shows a floppy disc image whose filing system is not recognised (games that
boot their own system, copy protected discs, damaged discs...): its tracks and
sectors, which ones are unusual, the contents of each sector, and lets it be
saved as a raw image (.img), ImageDisk (.imd) or CFI.
}

{$mode objfpc}{$H+}

interface

uses
 Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, Dialogs, Graphics,
 DiscImage, DIMLang;

//True if the boot sector was rebuilt and the disc can now be opened as DOS
function ShowUnknownDisc(Image: TDiscImage;const filename: String): Boolean;

implementation

type
 TUnknownDiscForm = class(TForm)
 private
  FImage   : TDiscImage;
  FFile    : String;
  Info     : TLabel;
  Sectors  : TListBox;
  Dump     : TMemo;
  FIndex   : array of array[0..1] of Integer; //List line -> track, sector
  procedure SectorClick(Sender: TObject);
  procedure SaveClick(Sender: TObject);
  procedure CloseClick(Sender: TObject);
  procedure RebuildClick(Sender: TObject);
  procedure Fill;
 public
  constructor CreateFor(Image: TDiscImage;const filename: String);
 end;

const
 MONOFONT = {$IFDEF DARWIN}'Menlo'{$ELSE}{$IFDEF WINDOWS}'Courier New'{$ELSE}'Monospace'{$ENDIF}{$ENDIF};

{-------------------------------------------------------------------------------
What is unusual about a sector
-------------------------------------------------------------------------------}
function SectorMarks(const S: TCtSector;usual: Cardinal): String;
begin
 Result:='';
 if(S.flags AND 1)<>0 then Result:=Result+', '+_T('deleted');
 if(S.flags AND 2)<>0 then Result:=Result+', '+_T('data error');
 if(S.flags AND 4)<>0 then Result:=Result+', '+_T('not read');
 if S.size<>usual then Result:=Result+', '+IntToStr(S.size)+' '+_T('bytes');
 if S.ofs<0 then Result:=Result+', '+_T('not in the raw image');
 if Result<>'' then Result:=' ['+Copy(Result,3)+']';
end;

constructor TUnknownDiscForm.CreateFor(Image: TDiscImage;const filename: String);
var
 toppan: TPanel;
 bottom: TPanel;
 split : TSplitter;
 procedure AddButton(const cap,ext: String;enabled: Boolean);
 var B: TButton;
 begin
  B:=TButton.Create(Self);
  B.Parent :=bottom;
  B.Caption:=cap;
  B.AutoSize:=True;
  B.Align  :=alLeft;
  B.BorderSpacing.Around:=4;
  B.Hint   :=ext;
  B.Enabled:=enabled;
  if ext='' then B.OnClick:=@CloseClick else B.OnClick:=@SaveClick;
  if ext='' then B.Align:=alRight;
  if ext='rebuild' then
  begin
   B.OnClick:=@RebuildClick;
   B.Align  :=alRight;
  end;
 end;
var
 noboot: Boolean=False;
begin
 inherited CreateNew(Application);
 FImage:=Image;
 FFile :=filename;
 Caption :=ExtractFileName(filename)+' - '+_T('Unrecognised disc');
 Width   :=920;
 Height  :=560;
 Position:=poMainFormCenter;
 //Explanation at the top
 toppan:=TPanel.Create(Self);
 toppan.Parent:=Self;
 toppan.Align :=alTop;
 toppan.BevelOuter:=bvNone;
 toppan.AutoSize:=True;
 Info:=TLabel.Create(Self);
 Info.Parent  :=toppan;
 Info.Align   :=alTop;
 Info.WordWrap:=True;
 Info.BorderSpacing.Around:=6;
 //Buttons at the bottom
 bottom:=TPanel.Create(Self);
 bottom.Parent:=Self;
 bottom.Align :=alBottom;
 bottom.BevelOuter:=bvNone;
 bottom.AutoSize:=True;
 AddButton(_T('Close'),'',True);
 //A DOS FAT was found: the boot sector can be rebuilt
 if Image.CanRebuildDOSBoot(noboot)<>'' then
  AddButton(_T('Rebuild the boot sector'),'rebuild',True);
 //(each new one goes to the left of the one before)
 AddButton(_T('Save as .cfi'),'.cfi',Image.CanSaveCFI);
 AddButton(_T('Save as .imd'),'.imd',Image.CanSaveIMD);
 AddButton(_T('Save as .img'),'.img',True);
 //List of sectors on the left, contents on the right
 Sectors:=TListBox.Create(Self);
 Sectors.Parent:=Self;
 Sectors.Align :=alLeft;
 Sectors.Width :=280;
 Sectors.Font.Name:=MONOFONT;
 Sectors.OnClick:=@SectorClick;
 split:=TSplitter.Create(Self);
 split.Parent:=Self;
 split.Align :=alLeft;
 split.Left  :=Sectors.Width+1;
 Dump:=TMemo.Create(Self);
 Dump.Parent    :=Self;
 Dump.Align     :=alClient;
 Dump.ReadOnly  :=True;
 Dump.ScrollBars:=ssAutoBoth;
 Dump.WordWrap  :=False;
 Dump.Font.Name :=MONOFONT;
 Fill;
end;

{-------------------------------------------------------------------------------
Fill in the list of tracks and sectors
-------------------------------------------------------------------------------}
procedure TUnknownDiscForm.Fill;
 function Summary: String;
 begin
  Result:=FImage.CtSummary;
  Result:=StringReplace(Result,' cylinders, ',_T(' cylinders, '),[]);
  Result:=StringReplace(Result,' side(s), ',_T(' side(s), '),[]);
  Result:=StringReplace(Result,' sectors',_T(' sectors'),[]);
  Result:=StringReplace(Result,' unusual)',_T(' unusual)'),[]);
 end;
var
 t,s,n  : Integer;
 usual  : Cardinal=512;
 tracks : TCtTrackList;
 line   : String;
begin
 tracks:=FImage.ContainerTracks;
 //The usual sector size is that of the first sector found
 for t:=Length(tracks)-1 downto 0 do
  if Length(tracks[t].secs)>0 then usual:=tracks[t].secs[0].size;
 Info.Caption:=_T('The filing system on this disc has not been recognised. It may be a disc that boots its own system (many games do), a copy protected disc or a damaged one. Its tracks and sectors are shown below, and it can be saved in another format.')
              +LineEnding+LineEnding+Summary;
 if FImage.ContainerDamaged then
  Info.Caption:=Info.Caption+LineEnding+_T('The disc image file is damaged or ends early: only the part that could be read is shown, and the rest of the disc is left empty.');
 if FImage.ContainerComment<>'' then
  Info.Caption:=Info.Caption+LineEnding+_T('Comment')+': '+Trim(FImage.ContainerComment);
 Sectors.Items.BeginUpdate;
 Sectors.Items.Clear;
 FIndex:=nil;
 for t:=0 to Length(tracks)-1 do
 begin
  line:=Format(_T('Cylinder')+' %d, '+_T('side')+' %d: %d '+_T('sector(s)'),
               [tracks[t].cyl,tracks[t].head,Length(tracks[t].secs)]);
  if Length(tracks[t].secs)=0 then line:=line+' ('+_T('empty or unformatted')+')';
  Sectors.Items.Add(line);
  n:=Length(FIndex);
  SetLength(FIndex,n+1);
  FIndex[n][0]:=t;
  FIndex[n][1]:=-1;
  for s:=0 to Length(tracks[t].secs)-1 do
  begin
   Sectors.Items.Add(Format('   '+_T('Sector')+' %3d',[tracks[t].secs[s].id])
                    +SectorMarks(tracks[t].secs[s],usual));
   n:=Length(FIndex);
   SetLength(FIndex,n+1);
   FIndex[n][0]:=t;
   FIndex[n][1]:=s;
  end;
 end;
 Sectors.Items.EndUpdate;
 //Show the first sector (the boot sector)
 if Sectors.Items.Count>1 then
 begin
  Sectors.ItemIndex:=1;
  SectorClick(Sectors);
 end;
end;

{-------------------------------------------------------------------------------
Show the contents of the chosen sector
-------------------------------------------------------------------------------}
procedure TUnknownDiscForm.SectorClick(Sender: TObject);
var
 data : TDIByteArray;
 i,x  : Integer;
 hex  : String;
 asc  : String;
 tr   : TCtTrack;
begin
 i:=Sectors.ItemIndex;
 if(i<0)or(i>=Length(FIndex))then exit;
 Dump.Lines.BeginUpdate;
 Dump.Lines.Clear;
 tr:=FImage.ContainerTracks[FIndex[i][0]];
 if FIndex[i][1]<0 then
 begin
  //A track: list its sectors in the order they are on the disc
  Dump.Lines.Add(Format(_T('Cylinder')+' %d, '+_T('side')+' %d',[tr.cyl,tr.head]));
  Dump.Lines.Add('');
  for x:=0 to Length(tr.secs)-1 do
   Dump.Lines.Add(Format(_T('Sector')+' %3d  ID C%d H%d  %5d '+_T('bytes'),
                  [tr.secs[x].id,tr.secs[x].cyl,tr.secs[x].head,tr.secs[x].size])
                 +SectorMarks(tr.secs[x],tr.secs[x].size));
 end
 else
 begin
  //A sector: hex dump
  with tr.secs[FIndex[i][1]] do
  begin
   Dump.Lines.Add(Format(_T('Cylinder')+' %d, '+_T('side')+' %d, '+_T('sector')
                 +' %d (ID C%d H%d), %d '+_T('bytes'),[tr.cyl,tr.head,id,cyl,head,size]));
   if ofs>=0 then Dump.Lines.Add(_T('Offset in the raw image')+': $'+IntToHex(ofs,6))
   else Dump.Lines.Add(_T('Not in the raw image (only kept when saved as .imd)'));
  end;
  Dump.Lines.Add('');
  data:=FImage.CtSectorData(FIndex[i][0],FIndex[i][1]);
  if Length(data)=0 then Dump.Lines.Add(_T('(no data)'));
  x:=0;
  while x<Length(data) do
  begin
   hex:='';
   asc:='';
   for i:=x to x+15 do
    if i<Length(data) then
    begin
     hex:=hex+IntToHex(data[i],2)+' ';
     if data[i] in[32..126] then asc:=asc+Chr(data[i]) else asc:=asc+'.';
    end
    else hex:=hex+'   ';
   Dump.Lines.Add(IntToHex(x,4)+'  '+hex+' '+asc);
   inc(x,16);
  end;
 end;
 Dump.Lines.EndUpdate;
 Dump.SelStart:=0;
end;

{-------------------------------------------------------------------------------
Save in another format
-------------------------------------------------------------------------------}
procedure TUnknownDiscForm.SaveClick(Sender: TObject);
var
 ext: String;
 D  : TSaveDialog;
begin
 ext:=TButton(Sender).Hint;
 D:=TSaveDialog.Create(Self);
 try
  D.Title     :=TButton(Sender).Caption;
  D.DefaultExt:=Copy(ext,2);
  D.Filter    :=UpperCase(Copy(ext,2))+'|*'+ext;
  D.FileName  :=ChangeFileExt(ExtractFileName(FFile),ext);
  D.InitialDir:=ExtractFilePath(FFile);
  D.Options   :=D.Options+[ofOverwritePrompt];
  if D.Execute then
   if FImage.SaveToFile(ChangeFileExt(D.FileName,ext)) then
    MessageDlg(_T('Saved')+': '+ExtractFileName(ChangeFileExt(D.FileName,ext)),mtInformation,[mbOK],0)
   else
    MessageDlg(_T('Could not save')+LineEnding+FImage.LoadErrorMessage,mtError,[mbOK],0);
 finally
  D.Free;
 end;
end;

procedure TUnknownDiscForm.CloseClick(Sender: TObject);
begin
 Close;
end;

{-------------------------------------------------------------------------------
Put a new boot sector, so that the files can be read again
-------------------------------------------------------------------------------}
procedure TUnknownDiscForm.RebuildClick(Sender: TObject);
var
 noboot: Boolean=False;
 kind  : String;
 msg   : String;
begin
 kind:=FImage.CanRebuildDOSBoot(noboot);
 if kind='' then exit;
 msg:=_T('A DOS FAT for a floppy of this size has been found')+': '+kind+'.'
     +LineEnding+LineEnding
     +_T('A new boot sector, without a system, can be put on the disc so that its files can be read again.');
 if noboot then
  msg:=msg+' '+_T('The disc has no boot sector at all, so everything moves on by one sector.');
 msg:=msg+LineEnding+LineEnding
     +_T('If the disc booted by itself (a game, a copy protection) or had a virus in its boot sector, it will no longer boot that way. The original file is not changed: save the result with another name.')
     +LineEnding+LineEnding+_T('Rebuild the boot sector?');
 if MessageDlg(msg,mtConfirmation,[mbYes,mbNo],0)<>mrYes then exit;
 if FImage.RebuildDOSBoot then
  ModalResult:=mrOK
 else
  MessageDlg(_T('The files could not be read, even with a new boot sector.'),mtError,[mbOK],0);
end;

{-------------------------------------------------------------------------------
Show the disc
-------------------------------------------------------------------------------}
function ShowUnknownDisc(Image: TDiscImage;const filename: String): Boolean;
var
 F: TUnknownDiscForm;
begin
 F:=TUnknownDiscForm.CreateFor(Image,filename);
 try
  Result:=F.ShowModal=mrOK;
 finally
  F.Free;
 end;
end;

end.
