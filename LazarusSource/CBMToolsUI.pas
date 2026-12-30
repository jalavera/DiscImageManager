unit CBMToolsUI;

{
Windows of Disc Image Manager for Commodore discs:
 - validating the disc (as the drive's V command), with the report and the
   choice to repair the BAM;
 - editing a name with any PETSCII character, graphics included, chosen from
   a table drawn by DIM (no font needed).
The windows are made in code.

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Math, Forms, Controls, StdCtrls, ExtCtrls, Graphics, Dialogs,
     DiscImage, PetsciiDraw, DIMLang;

//Validate the disc: true if it was repaired
function CBMValidateDialog(Image: TDiscImage): Boolean;
//Edit a name (as DIM gives Commodore names) with any PETSCII character
function PetsciiNameDialog(var name: String;const caption: String;maxlen: Integer=16): Boolean;
//The messages of the validation, in the language in use
procedure CBMToolsTranslate;

implementation

type
 TPetForm = class(TForm)
  procedure OKClick(Sender: TObject);
  procedure GridPaint(Sender: TObject);
  procedure GridDown(Sender: TObject;Button: TMouseButton;Shift: TShiftState;X,Y: Integer);
  procedure NamePaint(Sender: TObject);
  procedure BackClick(Sender: TObject);
  procedure ClearClick(Sender: TObject);
  procedure KeyTyped(Sender: TObject;var Key: Char);
 public
  Grid,NameBox: TPaintBox;
  Bytes  : TDIByteArray;
  MaxLen : Integer;
  Codes  : array of Byte;
  procedure Add(b: Byte);
 end;

const
 Cols = 16;
 Cell = 30;

procedure CBMToolsTranslate;
begin
 CDRValMsg1 :=_T('%s uses the system sector %d/%d');
 CDRValMsg2 :=_T('%s and %s share the sector %d/%d');
 CDRValMsg3 :=_T('%s was never closed (a "splat" file): kept as it is');
 CDRValMsg4 :=_T('%s: its chain of sectors is broken');
 CDRValMsg5 :=_T('%s: its side sectors are broken');
 CDRValMsg6 :=_T('%s: the directory says %d blocks, it uses %d');
 CDRValMsg7 :=_T('%d blocks are marked as used in the BAM but no file uses them');
 CDRValMsg8 :=_T('%d blocks that files use are marked as free in the BAM');
 CDRValMsg9 :=_T('The BAM and the block counts have been written again');
 CDRValMsg10:=_T('The disc is correct: the BAM matches the files');
 CDRValMsg11:=_T('%d tracks have a wrong count of free blocks in the BAM');
end;

function MakeButton(f: TWinControl;x,y,w: Integer;const t: String;ev: TNotifyEvent): TButton;
begin
 Result:=TButton.Create(f);
 Result.Parent:=f;
 Result.SetBounds(x,y,w,28);
 Result.Caption:=t;
 Result.OnClick:=ev;
end;

{------------------------------------------------------------------------------}
//Validating
{------------------------------------------------------------------------------}
type
 TValForm = class(TForm)
  procedure FixClick(Sender: TObject);
 end;

procedure TValForm.FixClick(Sender: TObject);
begin
 ModalResult:=mrYes;
end;

function CBMValidateDialog(Image: TDiscImage): Boolean;
var
 F   : TValForm;
 M   : TMemo;
 L   : TStringList;
 n   : Integer;
 fixb: TButton;
begin
 Result:=False;
 if(Image=nil)or not Image.CDRCanArrange then exit;
 CBMToolsTranslate;
 L:=TStringList.Create;
 F:=TValForm.CreateNew(nil);
 try
  n:=Image.CDRValidate(False,L);
  F.Caption:=_T('Validate the disc');
  F.BorderStyle:=bsDialog;
  F.Position:=poScreenCenter;
  F.SetBounds(0,0,560,360);
  M:=TMemo.Create(F); M.Parent:=F;
  M.SetBounds(12,12,536,280);
  M.ReadOnly:=True;
  M.ScrollBars:=ssAutoBoth;
  M.Lines.Assign(L);
  fixb:=MakeButton(F,230,304,210,_T('Repair the BAM'),@F.FixClick);
  fixb.Enabled:=n>0;
  with MakeButton(F,448,304,100,_T('Close'),nil) do
  begin
   ModalResult:=mrCancel;
   Cancel:=True;
   Default:=n=0;
  end;
  if F.ShowModal=mrYes then
  begin
   L.Clear;
   Image.CDRValidate(True,L);
   Result:=True;
  end;
 finally
  F.Free;
  L.Free;
 end;
end;

{------------------------------------------------------------------------------}
//The PETSCII name editor
{------------------------------------------------------------------------------}
procedure TPetForm.OKClick(Sender: TObject);
begin
 ModalResult:=mrOK;
end;

procedure TPetForm.Add(b: Byte);
begin
 if Length(Bytes)>=MaxLen then exit;
 SetLength(Bytes,Length(Bytes)+1);
 Bytes[Length(Bytes)-1]:=b;
 NameBox.Invalidate;
end;

procedure TPetForm.BackClick(Sender: TObject);
begin
 if Length(Bytes)>0 then SetLength(Bytes,Length(Bytes)-1);
 NameBox.Invalidate;
end;

procedure TPetForm.ClearClick(Sender: TObject);
begin
 Bytes:=nil;
 NameBox.Invalidate;
end;

//One character, centred in its cell
procedure DrawCode(C: TCanvas;R: TRect;b: Byte);
var
 one: TDIByteArray;
 s  : String;
 w  : Integer;
begin
 one:=nil;
 SetLength(one,1);
 one[0]:=b;
 s:=PetToStr(one);
 //Codes with no character of their own are shown as {XX}: draw them small
 if Copy(s,1,1)='{' then
 begin
  C.Font.Size:=7;
  s:=IntToHex(b,2);
 end;
 w:=PetTextWidth(C,s);
 PetTextRect(C,R,R.Left+(R.Right-R.Left-w)div 2,R.Top+(R.Bottom-R.Top-C.TextHeight('Ag'))div 2,s);
end;

procedure TPetForm.GridPaint(Sender: TObject);
var i: Integer; R: TRect; C: TCanvas;
begin
 C:=Grid.Canvas;
 C.Brush.Color:=clWindow;
 C.FillRect(0,0,Grid.Width,Grid.Height);
 C.Pen.Color:=clBtnShadow;
 for i:=0 to Length(Codes)-1 do
 begin
  R:=Rect((i mod Cols)*Cell,(i div Cols)*Cell,(i mod Cols+1)*Cell,(i div Cols+1)*Cell);
  C.Brush.Style:=bsClear;
  C.Rectangle(R);
  C.Font.Size:=12;
  C.Font.Color:=clWindowText;
  DrawCode(C,Rect(R.Left+1,R.Top+1,R.Right-1,R.Bottom-1),Codes[i]);
 end;
end;

procedure TPetForm.GridDown(Sender: TObject;Button: TMouseButton;Shift: TShiftState;X,Y: Integer);
var i: Integer;
begin
 i:=(Y div Cell)*Cols+(X div Cell);
 if(X<Cols*Cell)and(i>=0)and(i<Length(Codes))then Add(Codes[i]);
end;

procedure TPetForm.NamePaint(Sender: TObject);
var C: TCanvas; i: Integer; R: TRect;
begin
 C:=NameBox.Canvas;
 C.Brush.Color:=clWindow;
 C.FillRect(0,0,NameBox.Width,NameBox.Height);
 C.Pen.Color:=clBtnShadow;
 C.Brush.Style:=bsClear;
 C.Rectangle(0,0,NameBox.Width,NameBox.Height);
 C.Font.Size:=14;
 C.Font.Color:=clWindowText;
 for i:=0 to MaxLen-1 do
 begin
  R:=Rect(4+i*Cell,4,4+(i+1)*Cell,NameBox.Height-4);
  if i<Length(Bytes) then DrawCode(C,R,Bytes[i])
  else
  begin
   C.Pen.Color:=clBtnFace;
   C.Line(R.Left+4,R.Bottom-3,R.Right-4,R.Bottom-3);
  end;
 end;
end;

procedure TPetForm.KeyTyped(Sender: TObject;var Key: Char);
var b: TDIByteArray;
begin
 if Key=#8 then begin BackClick(nil); Key:=#0; exit; end;
 if Key in[#13,#27] then exit;
 if Key>=' ' then
 begin
  b:=StrToPet(Key,1);
  if Length(b)=1 then Add(b[0]);
  Key:=#0;
 end;
end;

function PetsciiNameDialog(var name: String;const caption: String;maxlen: Integer=16): Boolean;
var
 F: TPetForm;
 i,n: Integer;
 hint: TLabel;
begin
 Result:=False;
 F:=TPetForm.CreateNew(nil);
 try
  F.Caption:=caption;
  F.BorderStyle:=bsDialog;
  F.Position:=poScreenCenter;
  F.KeyPreview:=True;
  F.OnKeyPress:=@F.KeyTyped;
  F.MaxLen:=maxlen;
  F.Bytes:=StrToPet(name,maxlen);
  //The characters: $20-$7F and $A1-$FF ($A0 ends a name)
  n:=0;
  for i:=$20 to $FF do
   if(i<$80)or(i>$A0)then
   begin
    SetLength(F.Codes,n+1);
    F.Codes[n]:=i;
    inc(n);
   end;
  F.NameBox:=TPaintBox.Create(F); F.NameBox.Parent:=F;
  F.NameBox.SetBounds(12,12,8+maxlen*Cell,Cell+12);
  F.NameBox.OnPaint:=@F.NamePaint;
  F.Grid:=TPaintBox.Create(F); F.Grid.Parent:=F;
  F.Grid.SetBounds(12,F.NameBox.Top+F.NameBox.Height+12,Cols*Cell+1,((n+Cols-1)div Cols)*Cell+1);
  F.Grid.OnPaint:=@F.GridPaint;
  F.Grid.OnMouseDown:=@F.GridDown;
  F.Grid.Cursor:=crHandPoint;
  hint:=TLabel.Create(F); hint.Parent:=F;
  hint.Left:=12; hint.Top:=F.Grid.Top+F.Grid.Height+8;
  hint.Caption:=_T('Click the characters, or type: the letters and figures go in as they are.');
  i:=hint.Top+hint.Height+12;
  MakeButton(F,12,i,170,_T('Delete the last one'),@F.BackClick);
  MakeButton(F,190,i,90,_T('Clear'),@F.ClearClick);
  MakeButton(F,F.Grid.Left+F.Grid.Width-210,i,100,_T('OK'),@F.OKClick).Default:=True;
  with MakeButton(F,F.Grid.Left+F.Grid.Width-102,i,100,_T('Cancel'),nil) do
  begin
   ModalResult:=mrCancel;
   Cancel:=True;
  end;
  F.ClientWidth:=Max(F.Grid.Left+F.Grid.Width,F.NameBox.Left+F.NameBox.Width)+12;
  F.ClientHeight:=i+28+12;
  if F.ShowModal=mrOK then
  begin
   name:=PetToStr(F.Bytes);
   Result:=Length(F.Bytes)>0;
  end;
 finally
  F.Free;
 end;
end;

end.
