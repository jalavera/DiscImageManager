unit PetsciiDraw;

{-------------------------------------------------------------------------------
Draws Commodore names that hold PETSCII graphics. Fonts rarely have all of them
(none on macOS or Windows has the Unicode 13 ones), so DIM draws each graphic
itself, from an 8x8 drawing scaled to the size of the text, and draws the rest
of the name as normal text.
-------------------------------------------------------------------------------}

{$MODE objFPC}{$H+}

interface

uses
 Classes, SysUtils, Graphics, Types, DiscImage;

function PetHasGraphics(const s: String): Boolean;
function PetTextWidth(C: TCanvas; const s: String): Integer;
procedure PetTextRect(C: TCanvas; R: TRect; x,y: Integer; const s: String);

implementation

const
 PetVS = $FE0E; //Invisible variation selector after the second copy of a graphic
{$I PetsciiGlyphs.inc}

//Does the name hold any PETSCII graphic?
function PetHasGraphics(const s: String): Boolean;
var
 i: Integer=1;
 u: Cardinal=0;
begin
 Result:=False;
 while i<=Length(s) do
 begin
  u:=PetNextChar(s,i);
  if(u=PetVS)or(PetGraphic(u)>=0)then exit(True);
 end;
end;

//A row of the drawing of a graphic ($100: the tick of the shifted set)
function Glyph(g,row: Integer): Byte;
const
 Tick: array[0..7] of Byte=($00,$01,$03,$06,$8C,$D8,$70,$20);
begin
 if g=$100 then Result:=Tick[row] else Result:=PetGlyph[g,row];
end;

//Width of one graphic: a wide letter, as the C64 characters are square
function CellWidth(C: TCanvas): Integer;
begin
 Result:=C.TextWidth('M');
 if Result<8 then Result:=8;
end;

//Splits the name into runs of text and graphics, drawing them or just measuring
function DoText(C: TCanvas; R: TRect; x,y: Integer; const s: String;
                draw: Boolean): Integer;
var
 i     : Integer=1;
 j     : Integer=0;
 g     : Integer=0;
 u     : Cardinal=0;
 run   : String='';
 x0    : Integer=0;
 w     : Integer=0;
 h     : Integer=0;
 row   : Integer=0;
 col   : Integer=0;
 px0   : Integer=0;
 px1   : Integer=0;
 py0   : Integer=0;
 py1   : Integer=0;
 bcol  : TColor;
 bstyle: TBrushStyle;
 procedure Flush;
 begin
  if run='' then exit;
  if draw and(x<R.Right)then C.TextRect(Rect(x,R.Top,R.Right,R.Bottom),x,y,run);
  inc(x,C.TextWidth(run));
  run:='';
 end;
begin
 x0:=x;
 w:=CellWidth(C);
 h:=C.TextHeight('Ag');
 bcol:=C.Brush.Color;
 bstyle:=C.Brush.Style;
 while i<=Length(s) do
 begin
  j:=i;
  u:=PetNextChar(s,i);
  if u=PetVS then continue; //Nothing to see
  g:=PetGraphic(u);
  if PetShifted then
  begin
   //Shifted set: A-Z are lower case, the graphics $C1-$DA are the capitals,
   //$BA is a tick
   if(u>=Ord('A'))and(u<=Ord('Z'))then begin run:=run+Chr(u+32); continue; end;
   if(g>=$C1)and(g<=$DA)then begin run:=run+Chr(g-$80); continue; end;
   if g=$BA then g:=$100;
  end;
  if g<0 then run:=run+Copy(s,j,i-j)
  else
  begin
   Flush;
   if draw then
   begin
    C.Brush.Style:=bsSolid;
    C.Brush.Color:=C.Font.Color;
    for row:=0 to 7 do
     for col:=0 to 7 do
      if(Glyph(g,row)and($80 shr col))<>0 then
      begin
       px0:=x+(col*w)div 8;
       px1:=x+((col+1)*w)div 8;
       py0:=y+(row*h)div 8;
       py1:=y+((row+1)*h)div 8;
       if px1>R.Right then px1:=R.Right;
       if py1>R.Bottom then py1:=R.Bottom;
       if(px1>px0)and(py1>py0)then C.FillRect(px0,py0,px1,py1);
      end;
    C.Brush.Color:=bcol;
    C.Brush.Style:=bstyle;
   end;
   inc(x,w);
  end;
 end;
 Flush;
 Result:=x-x0;
end;

function PetTextWidth(C: TCanvas; const s: String): Integer;
begin
 Result:=DoText(C,Rect(0,0,MaxInt div 2,MaxInt div 2),0,0,s,False);
end;

procedure PetTextRect(C: TCanvas; R: TRect; x,y: Integer; const s: String);
begin
 DoText(C,R,x,y,s,True);
end;

end.
