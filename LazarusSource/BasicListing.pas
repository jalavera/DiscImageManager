unit BasicListing;
{
 BASIC programs as listings, for the file viewer: Commodore (BASIC 2.0, 3.5 and
 7.0), Sinclair Spectrum, Amstrad CPC (Locomotive BASIC), MSX, GW-BASIC (DOS),
 Dragon and Tandy CoCo. (BBC BASIC is done by the viewer itself.)

 A program is turned into lines of pieces (keywords, line numbers, strings,
 comments and the rest), which the viewer colours, and which make the text of
 the listing when joined. ListBasic is False if the bytes do not follow the
 layout of that BASIC, so that a file is only shown as a listing when it is one.

 Token tables: Commodore and Spectrum from their ROMs; Locomotive BASIC as the
 CPC wiki and the Amstrad documentation list it; MSX from the MSX2 Technical
 Handbook (table 2.20); GW-BASIC from PC-BASIC; Dragon and CoCo from toolshed
 (the Dragon 64 and Dragon DOS 1.0 ROMs, and Color BASIC to Super Extended).
}
{$MODE objFPC}{$H+}

interface

uses SysUtils, Classes, Math, DiscImage;

type
 TBasicDialect = (bdNone,bdCBM2,bdCBM35,bdCBM7,bdSpectrum,bdCPC,bdMSX,bdGW,
                  bdDragon,bdCoCo);
 TBasicSegKind = (skText,skKeyword,skLineNum,skString,skComment);
 TBasicSeg     = record
  Kind: TBasicSegKind;
  Text: String;
 end;
 TBasicLine    = array of TBasicSeg;
 TBasicLines   = array of TBasicLine;

const
 BasicDialectNames: array[TBasicDialect] of String=('',
  'Commodore BASIC 2.0','Commodore BASIC 3.5','Commodore BASIC 7.0',
  'Sinclair BASIC','Locomotive BASIC','MSX BASIC','GW-BASIC',
  'Dragon BASIC','Color BASIC (CoCo)');

function ListBasic(const b: TDIByteArray;d: TBasicDialect;var L: TBasicLines;
                   shifted: Boolean=False): Boolean;
function CBMShiftedProgram(const b: TDIByteArray): Boolean;
function IsCBMDialect(d: TBasicDialect): Boolean;
function GuessBasicDialect(const b: TDIByteArray;major: Word;minor: Byte;msx: Boolean;
                           const filetype: String): TBasicDialect;
function BasicLineText(const line: TBasicLine): String;
function BasicListingText(const L: TBasicLines): TStringList;

type
 //Text formats a listing can be saved in: as shown, or those of the tools that
 //turn text back into a Commodore program
 TBasicTextFormat = (btfShown,btfPetcat,btfTok64,btfBasText,btfBasTextUpper);
const
 BasicTextFormatNames: array[TBasicTextFormat] of String=('',
  'petcat (VICE)','tok64','BasText','BasText -u');
function BasicFormatFits(d: TBasicDialect;f: TBasicTextFormat): Boolean;
function BasicExportText(const b: TDIByteArray;d: TBasicDialect;f: TBasicTextFormat;
                         const name: String;shifted: Boolean=False): String;

implementation

const
 //Commodore BASIC 2.0: $80-$CB
 CBM2: array[$80..$CB] of String=(
  'END','FOR','NEXT','DATA','INPUT#','INPUT','DIM','READ','LET','GOTO','RUN',
  'IF','RESTORE','GOSUB','RETURN','REM','STOP','ON','WAIT','LOAD','SAVE',
  'VERIFY','DEF','POKE','PRINT#','PRINT','CONT','LIST','CLR','CMD','SYS',
  'OPEN','CLOSE','GET','NEW','TAB(','TO','FN','SPC(','THEN','NOT','STEP',
  '+','-','*','/','^','AND','OR','>','=','<','SGN','INT','ABS','USR','FRE',
  'POS','SQR','RND','LOG','EXP','COS','SIN','TAN','ATN','PEEK','LEN','STR$',
  'VAL','ASC','CHR$','LEFT$','RIGHT$','MID$','GO');
 //BASIC 3.5 (C16, Plus/4), and 7.0 (C128) where $CE is a prefix: $CC-$FD
 CBM35: array[$CC..$FD] of String=(
  'RGR','RCLR','RLUM','JOY','RDOT','DEC','HEX$','ERR$','INSTR','ELSE',
  'RESUME','TRAP','TRON','TROFF','SOUND','VOL','AUTO','PUDEF','GRAPHIC',
  'PAINT','CHAR','BOX','CIRCLE','GSHAPE','SSHAPE','DRAW','LOCATE','COLOR',
  'SCNCLR','SCALE','HELP','DO','LOOP','EXIT','DIRECTORY','DSAVE','DLOAD',
  'HEADER','SCRATCH','COLLECT','COPY','RENAME','BACKUP','DELETE','RENUMBER',
  'KEY','MONITOR','USING','UNTIL','WHILE');
 CBM7CE: array[$02..$0A] of String=(
  'POT','BUMP','PEN','RSPPOS','RSPRITE','RSPCOLOR','XOR','RWINDOW','POINTER');
 CBM7FE: array[$02..$26] of String=(
  'BANK','FILTER','PLAY','TEMPO','MOVSPR','SPRITE','SPRCOLOR','RREG',
  'ENVELOPE','SLEEP','CATALOG','DOPEN','APPEND','DCLOSE','BSAVE','BLOAD',
  'RECORD','CONCAT','DVERIFY','DCLEAR','SPRSAV','COLLISION','BEGIN','BEND',
  'WINDOW','BOOT','WIDTH','SPRDEF','QUIT','STASH','','FETCH','','SWAP','OFF',
  'FAST','SLOW');
 //PETSCII control codes in strings, with the names petcat gives them
 CBMCtrl: array[0..31] of String=(
  '','','','','','wht','','','','','','','','','swlc','',
  '','down','rvon','home','del','','','','','','','','red','rght','grn','blu');
 CBMCtrl2: array[$80..$9F] of String=(
  '','orng','','','','f1','f3','f5','f7','f2','f4','f6','f8','','swuc','',
  'blk','up','rvof','clr','inst','brn','lred','gry1','gry2','lgrn','lblu',
  'gry3','pur','left','yel','cyn');
 //Sinclair Spectrum: $A3-$FF (SPECTRUM and PLAY are the 128's)
 ZXTok: array[$A3..$FF] of String=(
  'SPECTRUM','PLAY','RND','INKEY$','PI','FN','POINT','SCREEN$','ATTR','AT',
  'TAB','VAL$','CODE','VAL','LEN','SIN','COS','TAN','ASN','ACS','ATN','LN',
  'EXP','INT','SQR','SGN','ABS','PEEK','IN','USR','STR$','CHR$','NOT','BIN',
  'OR','AND','<=','>=','<>','LINE','THEN','TO','STEP','DEF FN','CAT',
  'FORMAT','MOVE','ERASE','OPEN #','CLOSE #','MERGE','VERIFY','BEEP',
  'CIRCLE','INK','PAPER','FLASH','BRIGHT','INVERSE','OVER','OUT','LPRINT',
  'LLIST','STOP','READ','DATA','RESTORE','NEW','BORDER','CONTINUE','DIM',
  'REM','FOR','GO TO','GO SUB','INPUT','LOAD','LIST','LET','PAUSE','NEXT',
  'POKE','PRINT','PLOT','RUN','SAVE','RANDOMIZE','IF','CLS','DRAW','CLEAR',
  'RETURN','COPY');
 //Amstrad CPC, Locomotive BASIC 1.0 and 1.1: $80-$FE, and after $FF
 CPCTok: array[$80..$FE] of String=(
  'AFTER','AUTO','BORDER','CALL','CAT','CHAIN','CLEAR','CLG','CLOSEIN',
  'CLOSEOUT','CLS','CONT','DATA','DEF','DEFINT','DEFREAL','DEFSTR','DEG',
  'DELETE','DIM','DRAW','DRAWR','EDIT','ELSE','END','ENT','ENV','ERASE',
  'ERROR','EVERY','FOR','GOSUB','GOTO','IF','INK','INPUT','KEY','LET',
  'LINE','LIST','LOAD','LOCATE','MEMORY','MERGE','MID$','MODE','MOVE',
  'MOVER','NEXT','NEW','ON','ON BREAK','ON ERROR GOTO','ON SQ','OPENIN',
  'OPENOUT','ORIGIN','OUT','PAPER','PEN','PLOT','PLOTR','POKE','PRINT','''',
  'RAD','RANDOMIZE','READ','RELEASE','REM','RENUM','RESTORE','RESUME',
  'RETURN','RUN','SAVE','SOUND','SPEED','STOP','SYMBOL','TAG','TAGOFF',
  'TROFF','TRON','WAIT','WEND','WHILE','WIDTH','WINDOW','WRITE','ZONE','DI',
  'EI','FILL','GRAPHICS','MASK','FRAME','CURSOR','','ERL','FN','SPC','STEP',
  'SWAP','','','TAB','THEN','TO','USING','>','=','>=','<','<>','<=','+','-',
  '*','/','^','\','AND','MOD','OR','XOR','NOT');
 CPCFF: array[$00..$7F] of String=(
  'ABS','ASC','ATN','CHR$','CINT','COS','CREAL','EXP',
  'FIX','FRE','INKEY','INP','INT','JOY','LEN','LOG',
  'LOG10','LOWER$','PEEK','REMAIN','SGN','SIN','SPACE$','SQ',
  'SQR','STR$','TAN','UNT','UPPER$','VAL','','',
  '','','','','','','','',
  '','','','','','','','',
  '','','','','','','','',
  '','','','','','','','',
  'EOF','ERR','HIMEM','INKEY$','PI','RND','TIME','XPOS',
  'YPOS','DERR','','','','','','',
  '','','','','','','','',
  '','','','','','','','',
  '','','','','','','','',
  '','','','','','','','',
  '','BIN$','DEC$','HEX$','INSTR','LEFT$','MAX','MIN',
  'POS','RIGHT$','ROUND','STRING$','TEST','TESTR','COPYCHR$','VPOS');
 //Dragon 32/64 and Dragon DOS: $80 on, and functions after $FF
 DgCmd: array[0..103] of String=(
  'FOR','GO','REM','''','ELSE','IF','DATA','PRINT','ON','INPUT','END','NEXT',
  'DIM','READ','LET','RUN','RESTORE','RETURN','STOP','POKE','CONT','LIST',
  'CLEAR','NEW','DEF','CLOAD','CSAVE','OPEN','CLOSE','LLIST','SET','RESET',
  'CLS','MOTOR','SOUND','AUDIO','EXEC','SKIPF','DEL','EDIT','TRON','TROFF',
  'LINE','PCLS','PSET','PRESET','SCREEN','PCLEAR','COLOR','CIRCLE','PAINT',
  'GET','PUT','DRAW','PCOPY','PMODE','PLAY','DLOAD','RENUM','TAB(','TO',
  'SUB','FN','THEN','NOT','STEP','OFF','+','-','*','/','^','AND','OR','>',
  '=','<','USING','AUTO','BACKUP','BEEP','BOOT','CHAIN','COPY','CREATE',
  'DIR','DRIVE','DSKINIT','FREAD','FWRITE','ERROR','KILL','LOAD','MERGE',
  'PROTECT','WAIT','RENAME','SAVE','SREAD','SWRITE','VERIFY','FROM','FLREAD',
  'SWAP');
 DgFn: array[0..40] of String=(
  'SGN','INT','ABS','POS','RND','SQR','LOG','EXP','SIN','COS','TAN','ATN',
  'PEEK','LEN','STR$','VAL','ASC','CHR$','EOF','JOYSTK','FIX','HEX$','LEFT$',
  'RIGHT$','MID$','POINT','INKEY$','MEM','VARPTR','INSTR','TIMER','PPOINT',
  'STRING$','USR','LOF','FREE','ERL','ERR','HIMEM','LOC','FRE$');
 //Tandy CoCo: Color BASIC to Super Extended, and Disk BASIC
 CoCmd: array[0..120] of String=(
  'FOR','GO','REM','''','ELSE','IF','DATA','PRINT','ON','INPUT','END','NEXT',
  'DIM','READ','RUN','RESTORE','RETURN','STOP','POKE','CONT','LIST','CLEAR',
  'NEW','CLOAD','CSAVE','OPEN','CLOSE','LLIST','SET','RESET','CLS','MOTOR',
  'SOUND','AUDIO','EXEC','SKIPF','TAB(','TO','SUB','THEN','NOT','STEP','OFF',
  '+','-','*','/','^','AND','OR','>','=','<','DEL','EDIT','TRON','TROFF',
  'DEF','LET','LINE','PCLS','PSET','PRESET','SCREEN','PCLEAR','COLOR',
  'CIRCLE','PAINT','GET','PUT','DRAW','PCOPY','PMODE','PLAY','DLOAD','RENUM',
  'FN','USING','DIR','DRIVE','FIELD','FILES','KILL','LOAD','LSET','MERGE',
  'RENAME','RSET','SAVE','WRITE','VERIFY','UNLOAD','DSKINI','BACKUP','COPY',
  'DSKI$','DSKO$','DOS','WIDTH','PALETTE','HSCREEN','LPOKE','HCLS','HCOLOR',
  'HPAINT','HCIRCLE','HLINE','HGET','HPUT','HBUFF','HPRINT','ERR','BRK',
  'LOCATE','HSTAT','HSET','HRESET','HDRAW','CMP','RGB','ATTR');
 CoFn: array[0..45] of String=(
  'SGN','INT','ABS','USR','RND','SIN','PEEK','LEN','STR$','VAL','ASC','CHR$',
  'EOF','JOYSTK','LEFT$','RIGHT$','MID$','POINT','INKEY$','MEM','ATN','COS',
  'TAN','EXP','FIX','LOG','POS','SQR','HEX$','VARPTR','INSTR','TIMER',
  'PPOINT','STRING$','CVN','FREE','LOC','LOF','MKN$','AS','','LPEEK',
  'BUTTON','HPOINT','ERNO','ERLIN');
 MSXTok: array[$81..$FC] of String=(
  'END','FOR','NEXT','DATA','INPUT','DIM','READ','LET','GOTO','RUN','IF',
  'RESTORE','GOSUB','RETURN','REM','STOP','PRINT','CLEAR','LIST','NEW',
  'ON','WAIT','DEF','POKE','CONT','CSAVE','CLOAD','OUT','LPRINT','LLIST',
  'CLS','WIDTH','ELSE','TRON','TROFF','SWAP','ERASE','ERROR','RESUME',
  'DELETE','AUTO','RENUM','DEFSTR','DEFINT','DEFSNG','DEFDBL','LINE',
  'OPEN','FIELD','GET','PUT','CLOSE','LOAD','MERGE','FILES','LSET',
  'RSET','SAVE','LFILES','CIRCLE','COLOR','DRAW','PAINT','BEEP','PLAY',
  'PSET','PRESET','SOUND','SCREEN','VPOKE','SPRITE','VDP','BASE','CALL',
  'TIME','KEY','MAX','MOTOR','BLOAD','BSAVE','DSKO$','SET','NAME','KILL',
  'IPL','COPY','CMD','LOCATE','TO','THEN','TAB(','STEP','USR','FN',
  'SPC(','NOT','ERL','ERR','STRING$','USING','INSTR','''','VARPTR',
  'CSRLIN','ATTR$','DSKI$','OFF','INKEY$','POINT','>','=','<','+','-',
  '*','/','^','AND','OR','XOR','EQV','IMP','MOD','\');
 MSXFF: array[$81..$B0] of String=(
  'LEFT$','RIGHT$','MID$','SGN','INT','ABS','SQR','RND','SIN','LOG',
  'EXP','COS','TAN','ATN','FRE','INP','POS','LEN','STR$','VAL','ASC',
  'CHR$','PEEK','VPEEK','SPACE$','OCT$','HEX$','LPOS','BIN$','CINT',
  'CSNG','CDBL','FIX','STICK','STRIG','PDL','PAD','DSKF','FPOS','CVI',
  'CVS','CVD','EOF','LOC','LOF','MKI$','MKS$','MKD$');
 GWTok: array[$81..$F4] of String=(
  'END','FOR','NEXT','DATA','INPUT','DIM','READ','LET','GOTO','RUN','IF',
  'RESTORE','GOSUB','RETURN','REM','STOP','PRINT','CLEAR','LIST','NEW',
  'ON','WAIT','DEF','POKE','CONT','','','OUT','LPRINT','LLIST','',
  'WIDTH','ELSE','TRON','TROFF','SWAP','ERASE','EDIT','ERROR','RESUME',
  'DELETE','AUTO','RENUM','DEFSTR','DEFINT','DEFSNG','DEFDBL','LINE',
  'WHILE','WEND','CALL','','','','WRITE','OPTION','RANDOMIZE','OPEN',
  'CLOSE','LOAD','MERGE','SAVE','COLOR','CLS','MOTOR','BSAVE','BLOAD',
  'SOUND','BEEP','PSET','PRESET','SCREEN','KEY','LOCATE','','TO','THEN',
  'TAB(','STEP','USR','FN','SPC(','NOT','ERL','ERR','STRING$','USING',
  'INSTR','''','VARPTR','CSRLIN','POINT','OFF','INKEY$','','','','','',
  '','','>','=','<','+','-','*','/','^','AND','OR','XOR','EQV','IMP',
  'MOD','\');
 GWFD: array[$81..$8B] of String=(
  'CVI','CVS','CVD','MKI$','MKS$','MKD$','','','','','EXTERR');
 GWFE: array[$81..$A8] of String=(
  'FILES','FIELD','SYSTEM','NAME','LSET','RSET','KILL','PUT','GET',
  'RESET','COMMON','CHAIN','DATE$','TIME$','PAINT','COM','CIRCLE','DRAW',
  'PLAY','TIMER','ERDEV','IOCTL','CHDIR','MKDIR','RMDIR','SHELL',
  'ENVIRON','VIEW','WINDOW','PMAP','PALETTE','LCOPY','CALLS','','','',
  'PCOPY','','LOCK','UNLOCK');
 GWFF: array[$81..$A5] of String=(
  'LEFT$','RIGHT$','MID$','SGN','INT','ABS','SQR','RND','SIN','LOG',
  'EXP','COS','TAN','ATN','FRE','INP','POS','LEN','STR$','VAL','ASC',
  'CHR$','PEEK','SPACE$','OCT$','HEX$','LPOS','CINT','CSNG','CDBL','FIX',
  'PEN','STICK','STRIG','EOF','LOC','LOF');

{-------------------------------------------------------------------------------
Building the lines
-------------------------------------------------------------------------------}
type
 TOut = record
  L   : TBasicLines;
  cur : TBasicLine;
 end;

procedure Put(var O: TOut;k: TBasicSegKind;const s: String);
var n: Integer;
begin
 if s='' then exit;
 n:=Length(O.cur);
 //Joined to the last piece when it is of the same kind
 if(n>0)and(O.cur[n-1].Kind=k)then
 begin
  O.cur[n-1].Text:=O.cur[n-1].Text+s;
  exit;
 end;
 SetLength(O.cur,n+1);
 O.cur[n].Kind:=k;
 O.cur[n].Text:=s;
end;

procedure EndLine(var O: TOut);
begin
 SetLength(O.L,Length(O.L)+1);
 O.L[High(O.L)]:=O.cur;
 O.cur:=nil;
end;

//A character of the 8 bit sets as UTF-8 (Latin-1 for codes from $A0)
function Ch8(c: Byte): String;
begin
 if(c>=32)and(c<127)then Result:=Chr(c)
 else if c>=$A0 then Result:=Chr($C0 or(c shr 6))+Chr($80 or(c and $3F))
 else Result:='{'+IntToHex(c,2)+'}';
end;

function UTF8Of(u: Cardinal): String;
begin
 if u<$80 then Result:=Chr(u) else
 if u<$800 then Result:=Chr($C0 or(u shr 6))+Chr($80 or(u and $3F))
 else Result:=Chr($E0 or(u shr 12))+Chr($80 or((u shr 6)and $3F))+Chr($80 or(u and $3F));
end;

//One PETSCII character as text that every font has
function PetOne(c: Byte): String;
var a: TDIByteArray=nil;
begin
 SetLength(a,1);
 a[0]:=c;
 Result:=PetPlainText(PetToStr(a));
end;

function W16(const b: TDIByteArray;p: Integer): Integer;
begin
 Result:=b[p]+b[p+1]*256;
end;

//A number in as few digits as it needs
function NumStr(v: Double;digits: Integer): String;
begin
 if v=0 then exit('0');
 Result:=FloatToStrF(v,ffGeneral,digits,0,DefaultFormatSettings);
 Result:=StringReplace(Result,',','.',[]);
 if Copy(Result,1,2)='0.' then Delete(Result,1,1);
 if Copy(Result,1,3)='-0.' then Delete(Result,2,1);
end;

{-------------------------------------------------------------------------------
Commodore: load address, then lines of link, number, tokens and 0
-------------------------------------------------------------------------------}
const
{$I BasicPetcat.inc}

var
 //Listing with petcat's names: -1 no, otherwise 0 (2.0), 1 (3.5) or 2 (7.0)
 PetcatVer: Integer=-1;

function PetChar(c: Byte;inquote: Boolean): String;
begin
 if PetcatVer>=0 then
 begin
  if c=0 then exit('');
  if inquote then exit(PetcatQ[PetcatVer,c]) else exit(PetcatR[PetcatVer,c]);
 end;
 if(c<32)then
 begin
  if CBMCtrl[c]<>'' then exit('{'+CBMCtrl[c]+'}');
  exit('{$'+IntToHex(c,2)+'}');
 end;
 if(c>=$80)and(c<=$9F)then
 begin
  if CBMCtrl2[c]<>'' then exit('{'+CBMCtrl2[c]+'}');
  exit('{$'+IntToHex(c,2)+'}');
 end;
 if c=$A0 then exit(' ');
 if c=$FF then exit(PetOne($DE));
 Result:=PetOne(c);
 if Result='' then Result:='{$'+IntToHex(c,2)+'}';
end;

function ListCBM(const b: TDIByteArray;d: TBasicDialect;var O: TOut;shifted: Boolean): Boolean;
var p,load,link,num,n,lines,prevnum: Integer; c: Byte; q,ended: Boolean; kw: String;
 //The keyword of a token ('' if it is not one); 7.0's two byte ones take the next
 function Keyword(c: Byte): String;
 var t: Byte;
 begin
  Result:='';
  if(c>=$80)and(c<=$CB)then Result:=CBM2[c]
  else if(c=$FF)then exit('{pi}')
  else if(d in[bdCBM35,bdCBM7])and(c>=$CC)and(c<=$FD)then
  begin
   if(d=bdCBM7)and(c=$CE)and(p<Length(b))and(b[p]<>0)then
   begin
    t:=b[p]; inc(p);
    if(t>=$02)and(t<=$0A)then Result:=CBM7CE[t] else Result:='{$CE'+IntToHex(t,2)+'}';
   end
   else Result:=CBM35[c];
  end
  else if(d=bdCBM7)and(c=$FE)and(p<Length(b))and(b[p]<>0)then
  begin
   t:=b[p]; inc(p);
   if(t>=$02)and(t<=$26)and(CBM7FE[t]<>'')then Result:=CBM7FE[t] else Result:='{$FE'+IntToHex(t,2)+'}';
  end;
  //In the other set (lower and upper case), and for petcat, in lower case
  if(Result<>'')and(shifted or(PetcatVer>=0))and(Result[1]<>'{')then Result:=LowerCase(Result);
 end;
begin
 Result:=False;
 if Length(b)<6 then exit;
 load:=W16(b,0);
 //Where BASIC programs start: PET/VIC-20 +3K, C64, VIC-20 and C16, VIC-20 +8K,
 //C128 (and with its graphics screen)
 if not((load=$0401)or(load=$0801)or(load=$1001)or(load=$1201)or(load=$1C01)
     or(load=$4001))then exit;
 p:=2; lines:=0; ended:=False;
 while p+1<Length(b) do
 begin
  link:=W16(b,p);
  if link=0 then begin ended:=True; break; end;
  if(link<=load+p-2)or(link-load+2>Length(b)+1)or(p+4>Length(b))then exit;
  num:=W16(b,p+2);
  if(lines>0)and(num<=prevnum)then exit;
  prevnum:=num;
  Put(O,skLineNum,IntToStr(num));
  Put(O,skText,' ');
  inc(p,4);
  q:=False;
  while(p<Length(b))and(b[p]<>0)do
  begin
   c:=b[p]; inc(p);
   if c=$22 then begin q:=not q; Put(O,skString,'"'); continue; end;
   if q then begin Put(O,skString,PetChar(c,True)); continue; end;
   kw:=Keyword(c);
   if kw<>'' then
   begin
    if kw='{pi}' then Put(O,skText,PetChar($FF,False)) else Put(O,skKeyword,kw);
    if c=$8F then //REM: the rest as it is listed (tokens still listed)
    begin
     //A quote stops the listing of tokens until the next one, as LIST does
     q:=False;
     while(p<Length(b))and(b[p]<>0)do
     begin
      c:=b[p]; inc(p);
      if c=$22 then q:=not q;
      if q then kw:='' else kw:=Keyword(c);
      if(kw<>'')and(kw<>'{pi}')then Put(O,skComment,kw)
      else Put(O,skComment,PetChar(c,q or(PetcatVer<0)));
     end;
    end;
    continue;
   end;
   Put(O,skText,PetChar(c,False));
  end;
  inc(p); //The 0
  EndLine(O);
  inc(lines);
  n:=link-load+2;
  if n<>p then p:=n; //Follow the links
 end;
 //The end of the program (two zero bytes), or the file ends with the last line
 Result:=(lines>0)and(ended or(p>=Length(b)));
end;

{-------------------------------------------------------------------------------
Spectrum: lines of number (high byte first), length, text and 13; a number
in the text is followed by 14 and its 5 byte form, which is not listed
-------------------------------------------------------------------------------}
function ListZX(const b: TDIByteArray;var O: TOut): Boolean;
const
 Attr: array[$10..$15] of String=('INK','PAPER','FLASH','BRIGHT','INVERSE','OVER');
 Blocks: array[0..15] of Cardinal=($A0,$259D,$2598,$2580,$2597,$2590,$259A,$259C,
   $2596,$259E,$258C,$259B,$2584,$259F,$2599,$2588);
var p,num,len,e,lines,prevnum: Integer; c: Byte; q,rem: Boolean; prev: Char;
 procedure Tok(k: Byte);
 var s: String;
 begin
  s:=ZXTok[k];
  //As the Spectrum lists them: RND, INKEY$ and PI with no spaces; the others
  //with a space after when they end in a letter or $, and before when they
  //are statements or operators beginning with a letter (and not after a space)
  if(k>=$C5)and(k>$A7)and(s[1]in['A'..'Z'])and(prev<>' ')then Put(O,skText,' ');
  if rem then Put(O,skComment,s) else if q then Put(O,skString,s) else Put(O,skKeyword,s);
  if(k>$A7)and(s[Length(s)]in['A'..'Z','$'])then begin Put(O,skText,' '); prev:=' '; end
  else prev:=s[Length(s)];
 end;
 procedure Chr8(const s: String);
 begin
  if rem then Put(O,skComment,s) else if q then Put(O,skString,s) else Put(O,skText,s);
  if s<>'' then prev:=s[Length(s)];
 end;
begin
 Result:=False;
 p:=0; lines:=0;
 while p+4<=Length(b) do
 begin
  num:=b[p]*256+b[p+1];
  if num>9999 then break; //The variables
  len:=W16(b,p+2);
  if(len<1)or(p+4+len>Length(b))or(b[p+3+len]<>$0D)then exit(lines>0);
  if(lines>0)and(num<=prevnum)then exit(lines>0);
  prevnum:=num;
  Put(O,skLineNum,Format('%4d',[num]));
  prev:=#0;
  q:=False; rem:=False;
  e:=p+4+len-1;
  p:=p+4;
  while p<e do
  begin
   c:=b[p]; inc(p);
   case c of
    $0E      : inc(p,5);                       //The hidden 5 byte number
    $10..$15 : begin                           //Colours: one byte after
                if p<e then Chr8('{'+Attr[c]+' '+IntToStr(b[p])+'}');
                inc(p);
               end;
    $16,$17  : begin                           //AT and TAB: two bytes after
                if c=$16 then Chr8('{AT '+IntToStr(b[p])+','+IntToStr(b[p+1])+'}')
                else Chr8('{TAB '+IntToStr(W16(b,p))+'}');
                inc(p,2);
               end;
    $22      : begin if not rem then q:=not q; Chr8('"'); end;
    $5E      : Chr8('↑');
    $60      : Chr8('£');
    $7F      : Chr8('©');
    $20,$21,$23..$5D,$5F,$61..$7E: Chr8(Chr(c));
    $80..$8F : Chr8(UTF8Of(Blocks[c-$80]));
    $90..$A2 : Chr8('{'+Chr(Ord('A')+c-$90)+'}'); //User defined graphics
    $A3..$FF : begin Tok(c); if c=$EA then rem:=True; end;
   else Chr8('{'+IntToHex(c,2)+'}');
   end;
  end;
  p:=e+1;
  EndLine(O);
  inc(lines);
 end;
 Result:=lines>0;
end;

{-------------------------------------------------------------------------------
Amstrad CPC: lines of length, number, tokens and 0 (all low byte first)
-------------------------------------------------------------------------------}
function CPCFloat(const b: TDIByteArray;p: Integer): String;
var m: QWord; e: Integer; v: Double;
begin
 e:=b[p+4];
 if e=0 then exit('0');
 m:=b[p] or(QWord(b[p+1])shl 8)or(QWord(b[p+2])shl 16)or(QWord(b[p+3]and $7F)shl 24)or $80000000;
 v:=m/4294967296.0*Power(2,e-128);
 if(b[p+3]and $80)<>0 then v:=-v;
 Result:=NumStr(v,9);
 if Copy(Result,1,1)='.' then Result:='0'+Result;
 if Copy(Result,1,2)='-.' then Result:='-0'+Copy(Result,2,Length(Result));
end;

function ListCPC(const b: TDIByteArray;var O: TOut): Boolean;
var p,len,e,num,lines,v,a,prevnum: Integer; c: Byte; s: String; ended: Boolean=False;
 function VarName: String;
 begin
  Result:='';
  inc(p,2); //Offset to the value
  while(p<e)and((b[p]and $80)=0)do begin Result:=Result+Chr(b[p]); inc(p); end;
  if p<e then begin Result:=Result+Chr(b[p]and $7F); inc(p); end;
 end;
begin
 Result:=False;
 p:=0; lines:=0;
 while p+2<=Length(b) do
 begin
  len:=W16(b,p);
  if len=0 then begin ended:=True; break; end;
  if(len<5)or(p+len>Length(b))or(b[p+len-1]<>0)then exit(False);
  num:=W16(b,p+2);
  if(lines>0)and(num<=prevnum)then exit(False);
  prevnum:=num;
  Put(O,skLineNum,IntToStr(num));
  Put(O,skText,' ');
  e:=p+len-1;
  p:=p+4;
  while p<e do
  begin
   c:=b[p]; inc(p);
   case c of
    $01: if(p<e)and(b[p]in[$97,$C0])then else Put(O,skText,':'); //Before ELSE and '
    $02..$0D: begin
               s:=VarName;
               case c of $02: s:=s+'%'; $03: s:=s+'$'; $04: s:=s+'!'; end;
               Put(O,skText,s);
              end;
    $0E..$18: Put(O,skText,IntToStr(c-$0E));
    $19: begin Put(O,skText,IntToStr(b[p])); inc(p); end;
    $1A: begin Put(O,skText,IntToStr(W16(b,p))); inc(p,2); end;
    $1B: begin
          v:=W16(b,p); s:='';
          repeat s:=Chr(Ord('0')+(v and 1))+s; v:=v shr 1; until v=0;
          Put(O,skText,'&X'+s); inc(p,2);
         end;
    $1C: begin Put(O,skText,'&'+IntToHex(W16(b,p),1)); inc(p,2); end;
    $1D: begin //The address of a line: its number is there (BASIC starts at &170)
          a:=W16(b,p)-$170;
          if(a>=0)and(a+3<Length(b))then Put(O,skText,IntToStr(W16(b,a+3)))
          else Put(O,skText,'?');
          inc(p,2);
         end;
    $1E: begin Put(O,skText,IntToStr(W16(b,p))); inc(p,2); end;
    $1F: begin Put(O,skText,CPCFloat(b,p)); inc(p,5); end;
    $22: begin
          s:='"';
          while(p<e)and(b[p]<>$22)do begin s:=s+Ch8(b[p]); inc(p); end;
          if p<e then begin s:=s+'"'; inc(p); end;
          Put(O,skString,s);
         end;
    $7C: begin //An RSX: |NAME
          inc(p); s:='|';
          while(p<e)and((b[p]and $80)=0)do begin s:=s+Chr(b[p]); inc(p); end;
          if p<e then begin s:=s+Chr(b[p]and $7F); inc(p); end;
          Put(O,skKeyword,s);
         end;
    $80..$FE: begin
           Put(O,skKeyword,CPCTok[c]);
           if c in[$C0,$C5] then //REM and ': the rest as it is
           begin
            s:='';
            while p<e do begin s:=s+Ch8(b[p]); inc(p); end;
            Put(O,skComment,s);
           end;
          end;
    $FF: begin
          if(p<e)and(b[p]<=$7F)and(CPCFF[b[p]]<>'')then Put(O,skKeyword,CPCFF[b[p]])
          else if p<e then Put(O,skText,'{FF'+IntToHex(b[p],2)+'}');
          inc(p);
         end;
   else Put(O,skText,Ch8(c));
   end;
  end;
  p:=e+1;
  EndLine(O);
  inc(lines);
 end;
 Result:=(lines>0)and(ended or(p>=Length(b)));
end;

{-------------------------------------------------------------------------------
Microsoft BASIC on the Z80 and 8086 (MSX, GW-BASIC): FF, then lines of link,
number, tokens and 0 (low byte first)
-------------------------------------------------------------------------------}
//A number as Microsoft BASIC lists it: 7 (single) or 16 (double) digits,
//E notation when it does not fit, and the type mark where it is needed
function MSNum(v: Double;dbl,msx: Boolean): String;
var digits,e,k,ex: Integer; t,ds,neg: String;
begin
 if dbl then digits:=16 else digits:=7;
 if v=0 then
 begin
  Result:='0';
  if msx and not dbl then Result:=Result+'!';
  if(not msx)and dbl then Result:=Result+'#';
  exit;
 end;
 neg:='';
 if v<0 then begin neg:='-'; v:=-v; end;
 t:=FloatToStrF(v,ffExponent,digits,3,DefaultFormatSettings); //d.ddddE+xxx
 k:=Pos('E',t);
 ds:=StringReplace(StringReplace(Copy(t,1,k-1),'.','',[]),',','',[]);
 ex:=StrToInt(Copy(t,k+1,Length(t)));
 while(Length(ds)>1)and(ds[Length(ds)]='0')do Delete(ds,Length(ds),1);
 e:=ex;
 if(e>digits-1)or(Length(ds)-e>digits+1)then
 begin
  Result:=ds[1];
  if Length(ds)>1 then Result:=Result+'.'+Copy(ds,2,Length(ds));
  Result:=Result+'E';
  if e<0 then Result:=Result+'-' else Result:=Result+'+';
  Result:=Result+Format('%.2d',[Abs(e)]);
  if dbl and not msx then Result:=Result+'#';
  if msx and not dbl then Result:=Result+'!';
 end
 else
 begin
  if e+1>=Length(ds) then Result:=ds+StringOfChar('0',e+1-Length(ds))
  else if e>=0 then Result:=Copy(ds,1,e+1)+'.'+Copy(ds,e+2,Length(ds))
  else Result:='.'+StringOfChar('0',-e-1)+ds;
  if msx then begin if not dbl then Result:=Result+'!'; end
  else if dbl or(Pos('.',Result)=0)then
   if dbl then Result:=Result+'#' else Result:=Result+'!';
 end;
 Result:=neg+Result;
end;

function OctOf(v: Integer): String;
begin
 Result:='';
 repeat Result:=Chr(Ord('0')+(v and 7))+Result; v:=v shr 3; until v=0;
end;

//MSX numbers: BCD, the exponent first
function MSXBCD(const b: TDIByteArray;p,n: Integer): String;
var e,k,dig: Integer; digits: String; v: Double;
begin
 e:=b[p]and $7F;
 if e=0 then exit(MSNum(0,n=8,True));
 digits:='';
 for k:=1 to n-1 do digits:=digits+IntToHex(b[p+k],2);
 v:=0;
 for k:=1 to Length(digits) do
 begin
  dig:=Ord(digits[k])-48;
  if(dig<0)or(dig>9)then dig:=0;
  v:=v+dig*Power(10,-k);
 end;
 v:=v*Power(10,e-64);
 if(b[p]and $80)<>0 then v:=-v;
 Result:=MSNum(v,n=8,True);
end;

//GW-BASIC numbers: Microsoft Binary Format
function MBF(const b: TDIByteArray;p,n: Integer): String;
var e,k: Integer; m,v: Double;
begin
 e:=b[p+n-1];
 if e=0 then exit(MSNum(0,n=8,False));
 m:=0;
 for k:=0 to n-3 do m:=(m+b[p+k])/256;
 m:=(m+(b[p+n-2]or $80))/256;
 v:=m*Power(2,e-128);
 if(b[p+n-2]and $80)<>0 then v:=-v;
 Result:=MSNum(v,n=8,False);
end;

function ListMS(const b: TDIByteArray;msx: Boolean;var O: TOut): Boolean;
var p,link,num,lines,v,k,base,prevnum: Integer; c,t: Byte; s: String; q,rem,data,ended: Boolean;
 function Kw(c: Byte): String;
 begin
  Result:='';
  if msx then begin if(c>=$81)and(c<=$FC)then Result:=MSXTok[c]; end
  else if(c>=$81)and(c<=$F4)then Result:=GWTok[c];
 end;
begin
 Result:=False;
 if(Length(b)<5)or(b[0]<>$FF)then exit;
 p:=1; lines:=0; ended:=False;
 while p+1<Length(b) do
 begin
  link:=W16(b,p);
  if link=0 then begin ended:=True; break; end;
  if p+4>Length(b) then exit;
  num:=W16(b,p+2);
  Put(O,skLineNum,IntToStr(num));
  Put(O,skText,' ');
  inc(p,4);
  q:=False; rem:=False; data:=False;
  while(p<Length(b))and(b[p]<>0)do
  begin
   c:=b[p]; inc(p);
   if rem then begin Put(O,skComment,Ch8(c)); continue; end;
   if c=$22 then
   begin
    q:=not q; Put(O,skString,'"'); continue;
   end;
   if q or data then
   begin
    if data and(c=$3A)then begin data:=False; Put(O,skText,':'); continue; end;
    if q then Put(O,skString,Ch8(c)) else Put(O,skText,Ch8(c));
    continue;
   end;
   case c of
    $0B: begin Put(O,skText,'&O'+OctOf(W16(b,p))); inc(p,2); end;
    $0C: begin Put(O,skText,'&H'+IntToHex(W16(b,p),1)); inc(p,2); end;
    $0D,$0E: begin Put(O,skText,IntToStr(W16(b,p))); inc(p,2); end;
    $0F: begin Put(O,skText,IntToStr(b[p])); inc(p); end;
    $11..$1B: if msx and(c=$1B)then Put(O,skText,'{1B}') else Put(O,skText,IntToStr(c-$11));
    $1C: begin v:=W16(b,p); if v>32767 then dec(v,65536); Put(O,skText,IntToStr(v)); inc(p,2); end;
    $1D: begin
          if msx then begin Put(O,skText,MSXBCD(b,p,4)); inc(p,4); end
          else begin Put(O,skText,MBF(b,p,4)); inc(p,4); end;
         end;
    $1F: begin
          if msx then begin Put(O,skText,MSXBCD(b,p,8)); inc(p,8); end
          else begin Put(O,skText,MBF(b,p,8)); inc(p,8); end;
         end;
    $3A: begin
          //ELSE and ' are kept after a hidden ':'
          if(p<Length(b))and(b[p]=$A1)then continue;
          if(p+1<Length(b))and(b[p]=$8F)and(b[p+1]=IfThen(msx,$E6,$D9))then continue;
          Put(O,skText,':');
         end;
    $FD,$FE,$FF: if p<Length(b) then
         begin
          t:=b[p]; inc(p); s:='';
          if msx then begin if(c=$FF)and(t>=$81)and(t<=$B0)then s:=MSXFF[t]; end
          else
           case c of
            $FD: if(t>=$81)and(t<=$8B)then s:=GWFD[t];
            $FE: if(t>=$81)and(t<=$A8)then s:=GWFE[t];
            $FF: if(t>=$81)and(t<=$A5)then s:=GWFF[t];
           end;
          if s<>'' then Put(O,skKeyword,s) else Put(O,skText,'{'+IntToHex(c,2)+IntToHex(t,2)+'}');
         end;
    $80..$FC: begin
           s:=Kw(c);
           if s='' then begin Put(O,skText,'{'+IntToHex(c,2)+'}'); continue; end;
           //' is REM and its own token, after a hidden ':'
           if(c=$8F)and(p<Length(b))and(b[p]=IfThen(msx,$E6,$D9))then
           begin
            inc(p); Put(O,skKeyword,'''');
           end
           else Put(O,skKeyword,s);
           //GW-BASIC keeps a '+' after WHILE
           if(not msx)and(c=$B1)and(p<Length(b))and(b[p]=$E9)then inc(p);
           if c=$8F then rem:=True;
           if c=$84 then data:=True;
          end;
   else Put(O,skText,Ch8(c));
   end;
  end;
  inc(p);
  if lines=0 then base:=link-p
  else if(link-p<>base)or(num<=prevnum)then exit(False);
  prevnum:=num;
  EndLine(O);
  inc(lines);
  k:=0; if k=0 then;
 end;
 Result:=(lines>0)and(ended or(p>=Length(b)));
end;

{-------------------------------------------------------------------------------
Dragon and CoCo: (a DragonDOS header), lines of link, number (high byte
first), tokens and 0
-------------------------------------------------------------------------------}
function ListDragon(const b: TDIByteArray;coco: Boolean;var O: TOut): Boolean;
var p,last,link,num,lines,n,base,prevnum: Integer; c,t: Byte; s: String; q,ended: Boolean;
begin
 Result:=False;
 p:=0; last:=Length(b);
 if(Length(b)>=9)and(b[0]=$55)and(b[8]=$AA)then
 begin
  if b[1]<>1 then exit; //Not a BASIC program
  p:=9;
  n:=b[4]*256+b[5];
  if 9+n<last then last:=9+n;
 end;
 lines:=0; ended:=False;
 while p+1<last do
 begin
  link:=b[p]*256+b[p+1];
  if link=0 then begin ended:=True; break; end;
  if p+4>last then exit;
  num:=b[p+2]*256+b[p+3];
  Put(O,skLineNum,IntToStr(num));
  Put(O,skText,' ');
  inc(p,4);
  q:=False;
  while(p<last)and(b[p]<>0)do
  begin
   c:=b[p]; inc(p);
   if c=$22 then begin q:=not q; Put(O,skString,'"'); continue; end;
   if q then begin Put(O,skString,Ch8(c and $7F)); continue; end;
   if c=$FF then
   begin
    if p>=last then break;
    t:=b[p]; inc(p); s:='';
    if coco then begin if(t>=$80)and(t-$80<=High(CoFn))then s:=CoFn[t-$80]; end
    else if(t>=$80)and(t-$80<=High(DgFn))then s:=DgFn[t-$80];
    if s<>'' then Put(O,skKeyword,s) else Put(O,skText,'{FF'+IntToHex(t,2)+'}');
    continue;
   end;
   if c>=$80 then
   begin
    s:='';
    if coco then begin if c-$80<=High(CoCmd)then s:=CoCmd[c-$80]; end
    else if c-$80<=High(DgCmd)then s:=DgCmd[c-$80];
    if s='' then begin Put(O,skText,'{'+IntToHex(c,2)+'}'); continue; end;
    Put(O,skKeyword,s);
    if c in[$82,$83] then //REM and ': the rest as it is
    begin
     s:='';
     while(p<last)and(b[p]<>0)do begin s:=s+Ch8(b[p]and $7F); inc(p); end;
     Put(O,skComment,s);
    end;
    continue;
   end;
   //ELSE and ' come after a hidden ':'
   if(c=$3A)and(p<last)and(b[p]in[$83,$84])then continue;
   Put(O,skText,Ch8(c));
  end;
  inc(p);
  //Each link is where the next line starts (the program's address added),
  //and the numbers go up
  if lines=0 then base:=link-p
  else if(link-p<>base)or(num<=prevnum)then exit(False);
  prevnum:=num;
  EndLine(O);
  inc(lines);
 end;
 Result:=(lines>0)and(ended or(p>=last));
end;

{-------------------------------------------------------------------------------
Public
-------------------------------------------------------------------------------}
function ListBasic(const b: TDIByteArray;d: TBasicDialect;var L: TBasicLines;
                   shifted: Boolean=False): Boolean;
var O: TOut; was: Boolean;
begin
 O.L:=nil; O.cur:=nil;
 Result:=False;
 try
  case d of
   bdCBM2,bdCBM35,bdCBM7:
    begin
     //The characters as in the set chosen (PetPlainText follows PetShifted)
     was:=PetShifted;
     PetShifted:=shifted;
     try
      Result:=ListCBM(b,d,O,shifted);
     finally
      PetShifted:=was;
     end;
    end;
   bdSpectrum : Result:=ListZX(b,O);
   bdCPC      : Result:=ListCPC(b,O);
   bdMSX      : Result:=ListMS(b,True,O);
   bdGW       : Result:=ListMS(b,False,O);
   bdDragon   : Result:=ListDragon(b,False,O);
   bdCoCo     : Result:=ListDragon(b,True,O);
  end;
 except
  //A file that only looked like a program
  on E: ERangeError do Result:=False;
  on E: EAccessViolation do Result:=False;
 end;
 if Length(O.cur)>0 then EndLine(O);
 L:=O.L;
end;

{-------------------------------------------------------------------------------
Saving a Commodore listing as the text of petcat, tok64 or BasText
-------------------------------------------------------------------------------}
function BasicFormatFits(d: TBasicDialect;f: TBasicTextFormat): Boolean;
begin
 case f of
  btfShown : Result:=d<>bdNone;
  btfTok64 : Result:=d=bdCBM2; //tok64 only knows the C64's BASIC
 else Result:=IsCBMDialect(d);
 end;
end;

//The lines of a Commodore program: the number and the bytes (without the 0)
type
 TCBMLine = record
  Num  : Integer;
  Bytes: TDIByteArray;
 end;
 TCBMLines = array of TCBMLine;

function CBMLines(const b: TDIByteArray): TCBMLines;
var p,e,load,link,n: Integer;
begin
 Result:=nil;
 load:=W16(b,0);
 p:=2;
 while p+3<Length(b) do
 begin
  link:=W16(b,p);
  if link=0 then break;
  n:=Length(Result);
  SetLength(Result,n+1);
  Result[n].Num:=W16(b,p+2);
  e:=p+4;
  while(e<Length(b))and(b[e]<>0)do inc(e);
  Result[n].Bytes:=Copy(b,p+4,e-p-4);
  if link-load+2<>e+1 then p:=link-load+2 else p:=e+1;
 end;
end;

//The file name in BasText's header: capitals, '_' for spaces, and .prg
function BasTextTitle(const name: String): String;
var i: Integer; c: Byte;
begin
 Result:=TrimRight(name);
 if Result='' then Result:='NONAME';
 for i:=1 to Length(Result) do
 begin
  c:=Ord(Result[i])and $7F;
  if(c and $60)=$60 then c:=c and not $20 else if c=32 then c:=Ord('_');
  Result[i]:=Chr(c);
 end;
 Result:=Result+'.prg';
end;

//BasText: a line (strict for tok64 compatibility, upper for the upper case set)
function BasTextLine(const L: TCBMLine;d: TBasicDialect;strict,upper: Boolean): String;
var p,i,n: Integer; c: Byte; q,special: Boolean; e,kw: String;
 function At(i: Integer): Integer;
 begin
  if i<n then Result:=L.Bytes[i] else Result:=0;
 end;
begin
 Result:=IntToStr(L.Num)+' ';
 n:=Length(L.Bytes);
 q:=False;
 p:=0;
 while p<n do
 begin
  c:=L.Bytes[p];
  e:=BasTextNames[c];
  //Codes tok64 does not know, as numbers
  if strict and(((c>=1)and(c<=4))or((c>=6)and(c<=16))or((c>=20)and(c<=26))
   or((c>=160)and(c<=192))or(c=92)or(c=95)or((c>=219)and(c<=221))or(c=223))then
   e:=Format('%.3d',[c]);
  if upper and(((c>=65)and(c<=90))or((c>=193)and(c<=218)))then
   if c>=$80 then e:='sh '+Chr(c-128+32) else e:=BasTextNames[c+128];
  if q then
  begin
   if c=34 then begin Result:=Result+'"'; q:=False; end
   else if c=42 then Result:=Result+'*'
   else
   begin
    special:=Length(e)>1;
    //Repeated characters as {name*n}
    if(c=At(p+1))and(special or(c=32)or(c=At(p+2)))
     and(not strict or(c=32)or(Length(e)>1))then
    begin
     i:=2;
     while At(p+i)=c do inc(i);
     if c=32 then Result:=Result+'{space*'+IntToStr(i)+'}'
     else Result:=Result+'{'+e+'*'+IntToStr(i)+'}';
     inc(p,i-1);
    end
    else if special then Result:=Result+'{'+e+'}'
    else Result:=Result+e;
   end;
  end
  else if(c>=128)and(c<=254)then
  begin
   kw:='';
   if c<=203 then kw:=CBM2[c]
   else if(c=$CE)and(d=bdCBM7)and(At(p+1)>=2)and(At(p+1)<=$0A)then
   begin
    inc(p);
    kw:=CBM7CE[L.Bytes[p]];
    if kw='RSPPOS' then kw:='RSPOS'; //As BasText spells it
   end
   else if(c=$FE)and(d=bdCBM7)and(At(p+1)>=2)and(At(p+1)<=$26)then
   begin
    inc(p);
    kw:=CBM7FE[L.Bytes[p]];
   end
   else if(c<=253)and(d in[bdCBM35,bdCBM7])then kw:=CBM35[c]
   else kw:='{'+IntToStr(c)+'}';
   Result:=Result+kw;
  end
  else if((c>=32)and(c<=64))or(c=91)or(c=93)then
  begin
   Result:=Result+Chr(c);
   if c=34 then q:=True;
  end
  else if(c>=65)and(c<=90)then
  begin
   if upper then Result:=Result+Chr(c) else Result:=Result+Chr(c+32);
  end
  else Result:=Result+'{'+e+'}';
  inc(p);
 end;
end;

//tok64's own listing: keywords in lower case, codes by its names or as numbers
function Tok64Line(const L: TCBMLine): String;
const
 Special: array[0..32] of record c: Byte; s: String; end=(
  (c:$93;s:'{clr}'),(c:$13;s:'{home}'),(c:$1D;s:'{rght}'),(c:$9D;s:'{left}'),
  (c:$91;s:'{up}'),(c:$11;s:'{down}'),(c:$12;s:'{rvon}'),(c:$92;s:'{rvof}'),
  (c:$90;s:'{blk}'),(c:$05;s:'{wht}'),(c:$1C;s:'{red}'),(c:$9F;s:'{cyn}'),
  (c:$9C;s:'{pur}'),(c:$1E;s:'{grn}'),(c:$1F;s:'{blu}'),(c:$9E;s:'{yel}'),
  (c:$81;s:'{orna}'),(c:$95;s:'{brn}'),(c:$96;s:'{pin}'),(c:$97;s:'{gry1}'),
  (c:$98;s:'{gry2}'),(c:$99;s:'{lgrn}'),(c:$9A;s:'{lblu}'),(c:$9B;s:'{gry3}'),
  (c:$85;s:'{f1}'),(c:$89;s:'{f2}'),(c:$86;s:'{f3}'),(c:$8A;s:'{f4}'),
  (c:$87;s:'{f5}'),(c:$8B;s:'{f6}'),(c:$88;s:'{f7}'),(c:$8C;s:'{f8}'),
  (c:$20;s:'{space}'));
var p,i,n,k: Integer; c: Byte; q,rem: Boolean; kw: String;
 function Swap(c: Byte): Char;
 begin
  if(c>=97)and(c<=122)then Result:=Chr(c-32)
  else if(c>=65)and(c<=90)then Result:=Chr(c+32)
  else Result:=Chr(c);
 end;
 function Count(c: Byte): Integer;
 begin
  Result:=0;
  while(p+1+Result<n)and(L.Bytes[p+1+Result]=c)do inc(Result);
 end;
begin
 Result:=IntToStr(L.Num)+' ';
 n:=Length(L.Bytes);
 q:=False; rem:=False;
 p:=0;
 while p<n do
 begin
  c:=L.Bytes[p];
  if rem then Result:=Result+Swap(c)
  else
  begin
   kw:='';
   if q then
   begin
    for i:=0 to High(Special) do if Special[i].c=c then kw:=Special[i].s;
    //Spaces by name only when there are five or more
    if(c=32)and(Count(32)<4)then kw:='';
   end
   else if(c>=$80)and(c<=$CB)then kw:=LowerCase(CBM2[c])
   else if c=$FF then kw:='{pi}';
   if kw<>'' then
   begin
    if c=$8F then rem:=True;
    if q then
    begin
     k:=Count(c);
     if k>0 then
     begin
      kw:=Copy(kw,1,Length(kw)-1)+'*'+IntToStr(k+1)+'}';
      inc(p,k);
     end;
    end;
    Result:=Result+kw;
   end
   else
   begin
    if c=34 then q:=not q;
    if q then
    begin
     if(c<32)or(c>126)then
     begin
      kw:='{'+Format('%.3d',[c]);
      k:=Count(c);
      if k>0 then begin kw:=kw+'*'+IntToStr(k+1); inc(p,k); end;
      Result:=Result+kw+'}';
     end
     else Result:=Result+Swap(c);
    end
    else if(c>=65)and(c<=90)then Result:=Result+Chr(c+32)
    else Result:=Result+Chr(c);
   end;
  end;
  inc(p);
 end;
end;

function BasicExportText(const b: TDIByteArray;d: TBasicDialect;f: TBasicTextFormat;
                         const name: String;shifted: Boolean=False): String;
var L: TBasicLines; T: TStringList; C: TCBMLines; i,load: Integer;
    s,num: String;
begin
 Result:='';
 if not BasicFormatFits(d,f) then exit;
 L:=nil;
 case f of
  btfShown:
   if ListBasic(b,d,L,shifted) then
   begin
    T:=BasicListingText(L);
    Result:=T.Text;
    T.Free;
   end;
  btfPetcat:
   begin
    //petcat lists the same, with its names for the characters
    case d of bdCBM35: PetcatVer:=1; bdCBM7: PetcatVer:=2; else PetcatVer:=0; end;
    try
     if not ListBasic(b,d,L,True) then exit;
    finally
     PetcatVer:=-1;
    end;
    for i:=0 to High(L) do
    begin
     s:='';
     num:='';
     if(Length(L[i])>0)and(L[i][0].Kind=skLineNum)then num:=L[i][0].Text;
     s:=BasicLineText(L[i]);
     //The number to the right of five columns, as petcat does
     if num<>'' then s:=Format('%5s',[num])+Copy(s,Length(num)+1,MaxInt);
     Result:=Result+s+#10;
    end;
   end;
  btfTok64,btfBasText,btfBasTextUpper:
   begin
    if not ListBasic(b,d,L) then exit;
    C:=CBMLines(b);
    load:=W16(b,0);
    if f=btfTok64 then
    begin
     Result:='start tok64 '+BasTextTitle(name)+#10;
     for i:=0 to High(C) do Result:=Result+Tok64Line(C[i])+#10;
     Result:=Result+'stop tok64'+#10;
    end
    else
    begin
     if(load<>$0801)and(load<>$1C01)then Result:=#10'start bastext '+IntToStr(load)+' 1.2';
     if d=bdCBM7 then s:='tok128' else s:='tok64';
     Result:=Result+#10'start '+s+' '+BasTextTitle(name)+#10;
     for i:=0 to High(C) do
      Result:=Result+BasTextLine(C[i],d,False,f=btfBasTextUpper)+#10;
     Result:=Result+'stop '+s+#10'(bastext 1.2)'#10;
    end;
   end;
 end;
end;

function IsCBMDialect(d: TBasicDialect): Boolean;
begin
 Result:=d in[bdCBM2,bdCBM35,bdCBM7];
end;

//Does a Commodore program switch to the lower case set? (a {swlc} in a string,
//or CHR$(14))
function CBMShiftedProgram(const b: TDIByteArray): Boolean;
var p: Integer; q: Boolean=False;
begin
 Result:=False;
 for p:=2 to Length(b)-1 do
 begin
  if b[p]=0 then q:=False
  else if b[p]=$22 then q:=not q
  else if q and(b[p]=$0E)then exit(True)
  else if(not q)and(b[p]=$C7)and(p+4<Length(b))   //CHR$(14)
   and(b[p+1]=Ord('('))and(b[p+2]=Ord('1'))and(b[p+3]=Ord('4'))and(b[p+4]=Ord(')'))then
   exit(True);
 end;
end;

//Does a Commodore program use the tokens of 3.5 or 7.0?
function CBMTokens(const b: TDIByteArray): TBasicDialect;
var p,load,link: Integer; q: Boolean; seven: Boolean=False; ext: Boolean=False;
begin
 Result:=bdCBM2;
 load:=W16(b,0);
 p:=2;
 while(p+4<Length(b))do
 begin
  link:=W16(b,p);
  if link=0 then break;
  inc(p,4); q:=False;
  while(p<Length(b))and(b[p]<>0)do
  begin
   if b[p]=$22 then q:=not q
   else if not q then
   begin
    if(b[p]>=$CC)and(b[p]<=$FE)then ext:=True;
    if b[p]=$FE then seven:=True;
    if b[p]=$8F then break; //REM
   end;
   inc(p);
  end;
  p:=link-load+2;
  if(p<=0)or(p>=Length(b))then break;
 end;
 if seven then Result:=bdCBM7 else if ext then Result:=bdCBM35;
end;

function GuessBasicDialect(const b: TDIByteArray;major: Word;minor: Byte;msx: Boolean;
                           const filetype: String): TBasicDialect;
var L: TBasicLines; load: Integer;
 function Fits(d: TBasicDialect): Boolean;
 begin
  Result:=ListBasic(b,d,L);
 end;
begin
 Result:=bdNone;
 if Length(b)<5 then exit;
 case major of
  diCommodore: if Fits(bdCBM2) then
   begin
    load:=W16(b,0);
    case load of
     $1C01: Result:=bdCBM7;
     $1001: begin Result:=CBMTokens(b); if Result=bdCBM7 then Result:=bdCBM35; end;
    else Result:=CBMTokens(b);
    end;
   end;
  diSinclair: //Spectrum tapes and +3 discs, CPC tapes and discs
   if(minor=4)or(Pos('BASIC',filetype)>0)then
   begin
    if Fits(bdCPC) then Result:=bdCPC
   end
   else if Fits(bdSpectrum) then Result:=bdSpectrum
   else if Fits(bdCPC) then Result:=bdCPC;
  diDOSPlus,diMSX:
   if msx or(major=diMSX)then begin if Fits(bdMSX) then Result:=bdMSX; end
   else if Fits(bdGW) then Result:=bdGW;
  diDragon: if Fits(bdDragon) then Result:=bdDragon;
 end;
end;

function BasicLineText(const line: TBasicLine): String;
var k: Integer;
begin
 Result:='';
 for k:=0 to High(line) do Result:=Result+line[k].Text;
end;

function BasicListingText(const L: TBasicLines): TStringList;
var k: Integer;
begin
 Result:=TStringList.Create;
 for k:=0 to High(L) do Result.Add(BasicLineText(L[k]));
end;

end.
