unit TapeViewUnit;

{
The blocks of a Commodore TAP (a recording of a tape): what each one is, the
pulses on the tape as a graph, and taking blocks out, putting them in,
deleting and moving them.
}

{$mode objfpc}{$H+}

interface

uses
 Classes, SysUtils, Forms, Controls, StdCtrls, ExtCtrls, ComCtrls, Dialogs,
 Graphics, Math, Spin, DiscImage, DIMLang;

//True if the tape was changed
function ShowTapeBlocks(Image: TDiscImage): Boolean;

implementation

type
 TTapeForm = class(TForm)
 private
  FImage   : TDiscImage;
  FChanged : Boolean;
  Info     : TLabel;
  List     : TListView;
  Graph    : TPaintBox;
  Scroll   : TScrollBar;
  Zoom     : TTrackBar;
  GraphInfo: TLabel;
  FPulses  : array of Single;  //The block shown, in microseconds
  FStartUs : array of Double;  //Where each block starts, in seconds
  procedure Fill;
  procedure ShowBlock;
  procedure ListSelect(Sender: TObject;Item: TListItem;Selected: Boolean);
  procedure GraphPaint(Sender: TObject);
  procedure ScrollChange(Sender: TObject);
  procedure ZoomChange(Sender: TObject);
  procedure ExtractDataClick(Sender: TObject);
  procedure ExtractTapClick(Sender: TObject);
  procedure InsertDataClick(Sender: TObject);
  procedure InsertTapClick(Sender: TObject);
  procedure DeleteClick(Sender: TObject);
  procedure CompactClick(Sender: TObject);
  function TapeSeconds: Double;
  procedure UpClick(Sender: TObject);
  procedure DownClick(Sender: TObject);
  procedure CloseClick(Sender: TObject);
  procedure FormShown(Sender: TObject);
  function Selected: Integer;
  procedure Reselect(i: Integer);
  function PerPixel: Double;
 public
  constructor CreateFor(Image: TDiscImage);
 end;

{-------------------------------------------------------------------------------
Names of things
-------------------------------------------------------------------------------}
function KindName(const B: TTapBlock): String;
begin
 case B.kind of
  tbRaw      : Result:=_T('Unknown (kept as it is)');
  tbPause    : Result:=_T('Pause');
  tbCBMHeader:
   if Length(B.data)>0 then
    case B.data[0] of
     1  : Result:=_T('Header: BASIC program');
     3  : Result:=_T('Header: program');
     4  : Result:=_T('Header: SEQ file');
     5  : Result:=_T('End of tape');
    else Result:=_T('Header');
    end
   else Result:=_T('Header');
  tbCBMData  :
   if(Length(B.data)=192)and(B.data[0]=2)then Result:=_T('Data (SEQ file)')
   else Result:=_T('Data');
  tbTTHeader : Result:=_T('Turbo Tape: header');
  tbTTData   : Result:=_T('Turbo Tape: data');
  tbZXHeader :
   if Length(B.data)>0 then
    case B.data[0] of
     0  : Result:=_T('Header: BASIC program');
     1  : Result:=_T('Header: number array');
     2  : Result:=_T('Header: character array');
     3  : Result:=_T('Header: bytes');
    else Result:=_T('Header');
    end
   else Result:=_T('Header');
  tbZXData   : Result:=_T('Data');
  tbZXOther  : Result:=_T('Other block (kept as it is)');
  tbCPCHeader: Result:=_T('Header');
  tbCPCData  : Result:=_T('Data');
 else Result:='?';
 end;
end;

{-------------------------------------------------------------------------------
The window
-------------------------------------------------------------------------------}
constructor TTapeForm.CreateFor(Image: TDiscImage);
var
 toppan,bottom,right,gbar: TPanel;
 split : TSplitter;
 procedure Btn(const cap: String;ev: TNotifyEvent;al: TAlign=alLeft);
 var B: TButton;
 begin
  B:=TButton.Create(Self);
  B.Parent  :=bottom;
  B.Caption :=cap;
  B.AutoSize:=True;
  B.Align   :=al;
  B.BorderSpacing.Around:=3;
  B.OnClick :=ev;
 end;
 procedure Col(const cap: String;w: Integer);
 var C: TListColumn;
 begin
  C:=List.Columns.Add;
  C.Caption:=cap;
  C.Width  :=w;
 end;
begin
 inherited CreateNew(Application);
 FImage  :=Image;
 FChanged:=False;
 Caption :=_T('Tape blocks');
 Width   :=1000;
 Height  :=640;
 Position:=poMainFormCenter;
 //At the top: what the tape is
 toppan:=TPanel.Create(Self);
 toppan.Parent:=Self;
 toppan.Align:=alTop;
 toppan.BevelOuter:=bvNone;
 toppan.AutoSize:=True;
 Info:=TLabel.Create(Self);
 Info.Parent:=toppan;
 Info.Align:=alTop;
 Info.BorderSpacing.Around:=6;
 //At the bottom: what can be done (each new button goes on the left of the
 //last one, so they are made from right to left)
 bottom:=TPanel.Create(Self);
 bottom.Parent:=Self;
 bottom.Align:=alBottom;
 bottom.BevelOuter:=bvNone;
 bottom.AutoSize:=True;
 Btn(_T('Compact...'),@CompactClick,alRight);
 Btn(_T('Close'),@CloseClick,alRight);
 Btn(_T('Down'),@DownClick);
 Btn(_T('Up'),@UpClick);
 Btn(_T('Delete'),@DeleteClick);
 Btn(_T('Insert pulses from a TAP...'),@InsertTapClick);
 Btn(_T('Insert a block of data...'),@InsertDataClick);
 Btn(_T('Extract the pulses (TAP)...'),@ExtractTapClick);
 Btn(_T('Extract the data...'),@ExtractDataClick);
 //The graph of the pulses, underneath the list
 right:=TPanel.Create(Self);
 right.Parent:=Self;
 right.Align:=alBottom;
 right.Height:=250;
 right.BevelOuter:=bvNone;
 split:=TSplitter.Create(Self);
 split.Parent:=Self;
 split.Align:=alBottom;
 gbar:=TPanel.Create(Self);
 gbar.Parent:=right;
 gbar.Align:=alTop;
 gbar.Height:=32;
 gbar.BevelOuter:=bvNone;
 GraphInfo:=TLabel.Create(Self);
 GraphInfo.Parent:=gbar;
 GraphInfo.Align:=alClient;
 GraphInfo.BorderSpacing.Around:=4;
 Zoom:=TTrackBar.Create(Self);
 Zoom.Parent:=gbar;
 Zoom.Align:=alRight;
 Zoom.Width:=220;
 Zoom.TickStyle:=tsNone;
 Zoom.Min:=0;
 Zoom.Max:=16;
 Zoom.Position:=4;
 Zoom.OnChange:=@ZoomChange;
 Zoom.Hint:=_T('Zoom');
 Zoom.ShowHint:=True;
 Scroll:=TScrollBar.Create(Self);
 Scroll.Parent:=right;
 Scroll.Align:=alBottom;
 Scroll.Kind:=sbHorizontal;
 Scroll.OnChange:=@ScrollChange;
 Graph:=TPaintBox.Create(Self);
 Graph.Parent:=right;
 Graph.Align:=alClient;
 Graph.OnPaint:=@GraphPaint;
 right.DoubleBuffered:=True;
 //The list of blocks
 List:=TListView.Create(Self);
 List.Parent:=Self;
 List.Align:=alClient;
 List.ViewStyle:=vsReport;
 List.ReadOnly:=True;
 List.RowSelect:=True;
 List.HideSelection:=False;
 List.OnSelectItem:=@ListSelect;
 Col('#',40);
 Col(_T('Where (s)'),70);
 Col(_T('Block'),190);
 Col(_T('File'),150);
 Col(_T('Bytes'),60);
 Col(_T('Addresses'),100);
 Col(_T('State'),130);
 Col(_T('Pulses'),70);
 //The buttons at the very bottom, under the graph
 bottom.Top:=Height+100;
 OnShow:=@FormShown;
 Fill;
end;

function TTapeForm.Selected: Integer;
begin
 if List.Selected<>nil then Result:=List.Selected.Index else Result:=-1;
end;

procedure TTapeForm.Reselect(i: Integer);
begin
 if List.Items.Count=0 then exit;
 if i>=List.Items.Count then i:=List.Items.Count-1;
 if i<0 then i:=0;
 List.Items[i].Selected:=True;
 List.ItemFocused:=List.Items[i];
 List.Items[i].MakeVisible(False);
end;

{-------------------------------------------------------------------------------
Fill in the list of blocks
-------------------------------------------------------------------------------}
procedure TTapeForm.Fill;
var
 i,k      : Integer;
 B        : TTapBlock;
 It       : TListItem;
 t,total  : Double;
 st       : String;
 cyc      : TTapCardinals;
 nfiles   : Integer;
begin
 List.Items.BeginUpdate;
 List.Items.Clear;
 SetLength(FStartUs,FImage.TapBlockCount);
 t:=0;
 for i:=0 to FImage.TapBlockCount-1 do
 begin
  B:=FImage.TapBlock(i);
  FStartUs[i]:=t;
  //How long it is
  cyc:=FImage.TapBlockPulses(i);
  total:=0;
  for k:=0 to Length(cyc)-1 do total:=total+cyc[k];
  It:=List.Items.Add;
  It.Caption:=IntToStr(i+1);
  It.SubItems.Add(FormatFloat('0.0',t));
  It.SubItems.Add(KindName(B));
  It.SubItems.Add(FImage.TapBlockName(i));
  if B.kind in[tbRaw,tbPause] then It.SubItems.Add('')
  else It.SubItems.Add(IntToStr(Length(B.data)));
  //Addresses (headers)
  st:='';
  if(B.kind=tbCBMHeader)and(Length(B.data)>=5)and(B.data[0]in[1,3])then
   st:='$'+IntToHex(B.data[1]+B.data[2]*256,4)+'-$'+IntToHex(B.data[3]+B.data[4]*256,4);
  if(B.kind=tbTTHeader)and(Length(B.data)>=5)then
   st:='$'+IntToHex(B.data[1]+B.data[2]*256,4)+'-$'+IntToHex(B.data[3]+B.data[4]*256,4);
  if(B.kind=tbZXHeader)and(Length(B.data)>=17)and(B.data[0]=3)then
   st:=IntToStr(B.data[13]+B.data[14]*256)+'-'
      +IntToStr(B.data[13]+B.data[14]*256+B.data[11]+B.data[12]*256-1);
  if(B.kind=tbZXHeader)and(Length(B.data)>=17)and(B.data[0]=0)then
   st:='LINE '+IntToStr(B.data[13]+B.data[14]*256);
  if(B.kind=tbCPCHeader)and(Length(B.data)>=28)then
   st:='&'+IntToHex(B.data[21]+B.data[22]*256,4)+' #'+IntToStr(B.data[16]);
  It.SubItems.Add(st);
  //State
  st:='';
  if not(B.kind in[tbRaw,tbPause])then
  begin
   if B.good then st:=_T('Good') else st:=_T('Errors');
   if B.kind in[tbCBMHeader,tbCBMData]then
    if B.copies=1 then st:=st+', '+_T('one copy')
                  else st:=st+', '+_T('two copies');
   if(B.fileno<0)and(B.kind in[tbCBMData,tbTTData,tbZXData,tbCPCData])then st:=st+', '+_T('no file');
  end
  else
   st:=FormatFloat('0.00',total/FImage.TapClockHz)+' s';
  It.SubItems.Add(st);
  It.SubItems.Add(IntToStr(B.pn));
  t:=t+total/FImage.TapClockHz;
 end;
 List.Items.EndUpdate;
 nfiles:=0;
 if Length(FImage.Disc)>0 then nfiles:=Length(FImage.Disc[0].Entries);
 Info.Caption:=FImage.TapDescription
              +' - '+FormatFloat('0.0',t)+' s - '
              +IntToStr(FImage.TapBlockCount)+' '+_T('blocks')+', '
              +IntToStr(nfiles)+' '+_T('files');
 if FImage.TapLostBlocks>0 then
  Info.Caption:=Info.Caption+' - '+IntToStr(FImage.TapLostBlocks)+' '
               +_T('blocks with errors or on their own');
 ShowBlock;
end;

{-------------------------------------------------------------------------------
The pulses of the chosen block, for the graph
-------------------------------------------------------------------------------}
procedure TTapeForm.ShowBlock;
var
 i,k: Integer;
 cyc: TTapCardinals;
begin
 FPulses:=nil;
 i:=Selected;
 if i>=0 then
 begin
  cyc:=FImage.TapBlockPulses(i);
  SetLength(FPulses,Length(cyc));
  for k:=0 to Length(cyc)-1 do FPulses[k]:=FImage.TapMicroseconds(cyc[k]);
 end;
 ZoomChange(nil);
 //Start the graph where the leader ends (where there is something to see)
 k:=0;
 if Length(FPulses)>64 then
 begin
  while(k<Length(FPulses))and(FPulses[k]<FPulses[0]*1.25)
    and(FPulses[k]>FPulses[0]*0.75)do inc(k);
  if k>=Length(FPulses) then k:=0;
  k:=Max(0,k-40);
 end;
 Scroll.Position:=Min(k,Scroll.Max);
 Graph.Invalidate;
end;

procedure TTapeForm.ListSelect(Sender: TObject;Item: TListItem;Selected: Boolean);
begin
 if Selected then ShowBlock;
end;

//Pulses in each pixel across: zoom 0 shows each one 4 pixels wide
function TTapeForm.PerPixel: Double;
begin
 Result:=Power(2,Zoom.Position-2);
end;

procedure TTapeForm.ZoomChange(Sender: TObject);
var
 shown: Integer;
begin
 shown:=Round(Graph.Width*PerPixel);
 if shown<1 then shown:=1;
 Scroll.Min:=0;
 if Length(FPulses)>shown then Scroll.Max:=Length(FPulses)-shown else Scroll.Max:=0;
 Scroll.LargeChange:=Max(1,shown div 2);
 Scroll.SmallChange:=Max(1,shown div 20);
 Scroll.Enabled:=Scroll.Max>0;
 Graph.Invalidate;
end;

procedure TTapeForm.ScrollChange(Sender: TObject);
begin
 Graph.Invalidate;
end;

{-------------------------------------------------------------------------------
Draw the pulses: across, one after the other; up, how long each one is. On the
right, how many there are of each length.
-------------------------------------------------------------------------------}
procedure TTapeForm.GraphPaint(Sender: TObject);
const
 HistW = 90;
var
 C        : TCanvas;
 w,h,x,y,
 y2,k,
 a,b,gw   : Integer;
 ymax      : Double;
 pp       : Double;
 lo,hi    : Single;
 hist     : array of Integer;
 hmax     : Integer;
 lines    : array[0..2] of Double;
 g        : TTapCardinals;
 n        : Integer;
 function Yof(u: Double): Integer;
 begin
  if u>ymax then u:=ymax;
  Result:=h-4-Round(u/ymax*(h-20));
 end;
begin
 C:=Graph.Canvas;
 w:=Graph.Width;
 h:=Graph.Height;
 gw:=w-HistW;
 C.Brush.Color:=clWhite;
 C.FillRect(0,0,w,h);
 n:=Length(FPulses);
 if(n=0)or(gw<20)or(h<40)then
 begin
  GraphInfo.Caption:=_T('Choose a block to see its pulses');
  exit;
 end;
 //Up to: a bit more than the ROM's long pulse
 //(in cycles of each machine)
 g:=FImage.TapGuides(Selected);
 for k:=0 to 2 do lines[k]:=FImage.TapMicroseconds(g[k]);
 ymax:=lines[2]*1.6;
 //The ROM's three lengths
 C.Pen.Color:=$E0E0E0;
 C.Font.Color:=clGray;
 C.Font.Size:=7;
 for k:=0 to 2 do
 begin
  y:=Yof(lines[k]);
  C.Line(0,y,gw,y);
  C.TextOut(2,y-12,IntToStr(Round(lines[k]))+' µs');
 end;
 //The pulses
 pp:=PerPixel;
 a:=Scroll.Position;
 if pp>=1 then
  //Several pulses in each pixel: from the shortest to the longest of them
  for x:=0 to gw-1 do
  begin
   k:=a+Round(x*pp);
   b:=a+Round((x+1)*pp);
   if k>=n then break;
   if b>n then b:=n;
   if b<=k then b:=k+1;
   lo:=FPulses[k];
   hi:=FPulses[k];
   while k<b do
   begin
    if FPulses[k]<lo then lo:=FPulses[k];
    if FPulses[k]>hi then hi:=FPulses[k];
    inc(k);
   end;
   if hi>ymax then C.Pen.Color:=clRed else C.Pen.Color:=clNavy;
   y:=Yof(lo);
   y2:=Yof(hi);
   C.Line(x,y+1,x,y2);
  end
 else
 begin
  //Each pulse wider than a pixel: a bar as tall as it is long
  k:=a;
  while k<n do
  begin
   x :=Round((k-a)/pp);
   y2:=Round((k+1-a)/pp);
   if x>=gw then break;
   if y2>gw then y2:=gw;
   y:=Yof(FPulses[k]);
   if FPulses[k]>ymax then C.Brush.Color:=$C0C0FF else C.Brush.Color:=$F0D8C0;
   C.FillRect(x,y,y2-1,h-4);
   if FPulses[k]>ymax then C.Pen.Color:=clRed else C.Pen.Color:=clNavy;
   C.Line(x,y,y2-1,y);
   inc(k);
  end;
  C.Brush.Color:=clWhite;
 end;
 //How many of each length
 SetLength(hist,h);
 for k:=0 to h-1 do hist[k]:=0;
 for k:=0 to n-1 do
 begin
  y:=Yof(FPulses[k]);
  if(y>=0)and(y<h)then inc(hist[y]);
 end;
 hmax:=1;
 for k:=0 to h-1 do if hist[k]>hmax then hmax:=hist[k];
 C.Pen.Color:=clSilver;
 C.Line(gw,0,gw,h);
 C.Pen.Color:=clGreen;
 for k:=0 to h-1 do
  if hist[k]>0 then //(on a log scale: a leader has thousands of one length)
   C.Line(gw+1,k,gw+1+Max(2,Round(Ln(1+hist[k])/Ln(1+hmax)*(HistW-4))),k);
 GraphInfo.Caption:=Format(_T('Pulses %d to %d of %d'),
                    [a+1,Min(n,a+Round(gw*pp)),n])+'  -  '
                    +_T('red: longer than the graph (pauses)');
end;

{-------------------------------------------------------------------------------
Taking out and putting in
-------------------------------------------------------------------------------}
procedure SaveBytes(const name: String;const b: TDIByteArray);
var F: TFileStream;
begin
 F:=TFileStream.Create(name,fmCreate);
 try
  if Length(b)>0 then F.Write(b[0],Length(b));
 finally
  F.Free;
 end;
end;

function LoadBytes(const name: String): TDIByteArray;
var F: TFileStream;
begin
 Result:=nil;
 F:=TFileStream.Create(name,fmOpenRead OR fmShareDenyNone);
 try
  SetLength(Result,F.Size);
  if F.Size>0 then F.Read(Result[0],F.Size);
 finally
  F.Free;
 end;
end;

procedure TTapeForm.ExtractDataClick(Sender: TObject);
var
 i: Integer;
 D: TSaveDialog;
 B: TTapBlock;
begin
 i:=Selected;
 if i<0 then exit;
 B:=FImage.TapBlock(i);
 if Length(B.data)=0 then
 begin
  MessageDlg(_T('This block has no data that could be read: extract its pulses instead.'),
             mtInformation,[mbOK],0);
  exit;
 end;
 D:=TSaveDialog.Create(Self);
 try
  D.Title:=_T('Extract the data...');
  D.Filter:=_T('Binary file')+' (*.bin)|*.bin';
  D.DefaultExt:='bin';
  D.FileName:='block'+IntToStr(i+1)+'.bin';
  D.Options:=D.Options+[ofOverwritePrompt];
  if D.Execute then SaveBytes(D.FileName,B.data);
 finally
  D.Free;
 end;
end;

//The pulses of a block, as a TAP of its own
procedure TTapeForm.ExtractTapClick(Sender: TObject);
var
 ext: String;
 i  : Integer;
 D  : TSaveDialog;
 buf: TDIByteArray;
begin
 i:=Selected;
 if i<0 then exit;
 buf:=FImage.TapBlockAsTap(i);
 D:=TSaveDialog.Create(Self);
 try
  D.Title:=_T('Extract the pulses (TAP)...');
  ext:=FImage.TapFragmentExt;
  D.Filter:=_T('Tape recording')+' (*.'+ext+')|*.'+ext;
  D.DefaultExt:=ext;
  D.FileName:='block'+IntToStr(i+1)+'.'+ext;
  D.Options:=D.Options+[ofOverwritePrompt];
  if D.Execute then SaveBytes(D.FileName,buf);
 finally
  D.Free;
 end;
end;

procedure TTapeForm.InsertDataClick(Sender: TObject);
var
 i  : Integer;
 O  : TOpenDialog;
 b  : TDIByteArray;
 r  : TModalResult;
 hs : String;
 kind: Byte;
begin
 i:=Selected;
 if i<0 then i:=FImage.TapBlockCount;
 O:=TOpenDialog.Create(Self);
 try
  O.Title:=_T('Insert a block of data...');
  O.Filter:=_T('All files')+'|*';
  if not O.Execute then exit;
  b:=LoadBytes(O.FileName);
 finally
  O.Free;
 end;
 if Length(b)=0 then exit;
 if Length(b)>65535 then
 begin
  MessageDlg(_T('A block can hold 64 KB at most.'),mtError,[mbOK],0);
  exit;
 end;
 //As a header or as data
 case FImage.TapFragmentExt of
  'tzx': hs:='17';
  'cdt': hs:='64';
 else if FImage.TapDescription.StartsWith('Spectrum') then hs:='17' else hs:='192';
 end;
 r:=QuestionDlg(_T('Insert a block of data...'),
                StringReplace(_T('The block is recorded as the ROM does, before the one chosen. Is it a header (192 bytes) or data?'),
                              '192',hs,[]),
                mtConfirmation,[mrYes,_T('Header'),mrNo,_T('Data'),mrCancel,_T('Cancel')],0);
 case r of
  mrYes: kind:=tbCBMHeader;
  mrNo : kind:=tbCBMData;
 else exit;
 end;
 if FImage.TapInsertData(i,b,kind) then
 begin
  FChanged:=True;
  Fill;
  Reselect(i);
 end;
end;

procedure TTapeForm.InsertTapClick(Sender: TObject);
var
 i: Integer;
 O: TOpenDialog;
 b: TDIByteArray;
begin
 i:=Selected;
 if i<0 then i:=FImage.TapBlockCount;
 O:=TOpenDialog.Create(Self);
 try
  O.Title:=_T('Insert pulses from a TAP...');
  O.Filter:=_T('Tape recording')+' (*.'+FImage.TapFragmentExt+')|*.'+FImage.TapFragmentExt
           +';*.'+UpperCase(FImage.TapFragmentExt);
  if FImage.TapFragmentExt<>'tap' then O.Filter:=O.Filter+'|TAP, TZX, CDT|*.tap;*.tzx;*.cdt;*.TAP;*.TZX;*.CDT';
  if not O.Execute then exit;
  b:=LoadBytes(O.FileName);
 finally
  O.Free;
 end;
 if FImage.TapInsertTap(i,b) then
 begin
  FChanged:=True;
  Fill;
  Reselect(i);
 end
 else MessageDlg(_T('That is not a TAP file.'),mtError,[mbOK],0);
end;

procedure TTapeForm.DeleteClick(Sender: TObject);
var
 i: Integer;
begin
 i:=Selected;
 if i<0 then exit;
 if MessageDlg(_T('Delete this block?'),mtConfirmation,[mbYes,mbNo],0)<>mrYes then exit;
 if FImage.TapDeleteBlock(i) then
 begin
  FChanged:=True;
  Fill;
  Reselect(i);
 end;
end;

//How long the tape is
function TTapeForm.TapeSeconds: Double;
var
 i,k: Integer;
 c  : TTapCardinals;
begin
 Result:=0;
 for i:=0 to FImage.TapBlockCount-1 do
 begin
  c:=FImage.TapBlockPulses(i);
  for k:=0 to Length(c)-1 do Result:=Result+c[k];
 end;
 Result:=Result/FImage.TapClockHz;
end;

{-------------------------------------------------------------------------------
Compact the tape: what to take out
-------------------------------------------------------------------------------}
procedure TTapeForm.CompactClick(Sender: TObject);
var
 F       : TForm;
 cOrphan,
 cNoise,
 cUnknown,
 cPause  : TCheckBox;
 secs    : TFloatSpinEdit;
 okb,canc: TButton;
 y,n     : Integer;
 before  : Double;
 function Check(const cap: String;on: Boolean): TCheckBox;
 begin
  Result:=TCheckBox.Create(F);
  Result.Parent:=F;
  Result.Caption:=cap;
  Result.Checked:=on;
  Result.Left:=12;
  Result.Top:=y;
  inc(y,28);
 end;
begin
 F:=TForm.CreateNew(Self);
 try
  F.Caption:=_T('Compact the tape');
  F.BorderStyle:=bsDialog;
  F.Position:=poOwnerFormCenter;
  F.Width:=560;
  y:=12;
  cOrphan :=Check(_T('Take out blocks that belong to no file'),True);
  cNoise  :=Check(_T('Take out bursts of noise (under a tenth of a second)'),True);
  cUnknown:=Check(_T('Take out everything that is not understood (other loaders too!)'),False);
  cPause  :=Check(_T('Pauses one after the other become one, at most (seconds):'),True);
  secs:=TFloatSpinEdit.Create(F);
  secs.Parent:=F;
  secs.Left:=40;
  secs.Top:=y;
  secs.Width:=90;
  secs.MinValue:=0.1;
  secs.MaxValue:=60;
  secs.Increment:=0.5;
  secs.DecimalPlaces:=1;
  secs.Value:=2;
  inc(y,40);
  okb:=TButton.Create(F);
  okb.Parent:=F;
  okb.Caption:=_T('Compact');
  okb.ModalResult:=mrOK;
  okb.Default:=True;
  okb.SetBounds(F.Width-200,y,90,30);
  canc:=TButton.Create(F);
  canc.Parent:=F;
  canc.Caption:=_T('Cancel');
  canc.ModalResult:=mrCancel;
  canc.Cancel:=True;
  canc.SetBounds(F.Width-100,y,90,30);
  F.Height:=y+44;
  if F.ShowModal<>mrOK then exit;
  before:=TapeSeconds;
  if cPause.Checked then
   n:=FImage.TapCompact(cOrphan.Checked,cNoise.Checked,cUnknown.Checked,secs.Value)
  else
   n:=FImage.TapCompact(cOrphan.Checked,cNoise.Checked,cUnknown.Checked,0);
 finally
  F.Free;
 end;
 if n>0 then
 begin
  FChanged:=True;
  Fill;
  Reselect(0);
  MessageDlg(Format(_T('%d block(s) taken out or shortened: the tape goes from %s s to %s s.'),
             [n,FormatFloat('0.0',before),FormatFloat('0.0',TapeSeconds)]),mtInformation,[mbOK],0);
 end
 else MessageDlg(_T('There was nothing to take out.'),mtInformation,[mbOK],0);
end;

procedure TTapeForm.UpClick(Sender: TObject);
var
 i: Integer;
begin
 i:=Selected;
 if i<1 then exit;
 if FImage.TapMoveBlock(i,-1) then
 begin
  FChanged:=True;
  Fill;
  Reselect(i-1);
 end;
end;

procedure TTapeForm.DownClick(Sender: TObject);
var
 i: Integer;
begin
 i:=Selected;
 if(i<0)or(i>=FImage.TapBlockCount-1)then exit;
 if FImage.TapMoveBlock(i,1) then
 begin
  FChanged:=True;
  Fill;
  Reselect(i+1);
 end;
end;

//The first block (or the first file's header) chosen, and its pulses shown
procedure TTapeForm.FormShown(Sender: TObject);
var
 i: Integer;
begin
 i:=0;
 while(i<FImage.TapBlockCount-1)and(FImage.TapBlock(i).kind in[tbRaw,tbPause])do inc(i);
 if i>=FImage.TapBlockCount then i:=0;
 Reselect(i);
 List.SetFocus;
 ShowBlock;
end;

procedure TTapeForm.CloseClick(Sender: TObject);
begin
 Close;
end;

{-------------------------------------------------------------------------------
Show the window
-------------------------------------------------------------------------------}
function ShowTapeBlocks(Image: TDiscImage): Boolean;
var
 F: TTapeForm;
begin
 F:=TTapeForm.CreateFor(Image);
 try
  F.ShowModal;
  Result:=F.FChanged;
 finally
  F.Free;
 end;
end;

end.
