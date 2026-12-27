unit OpticalBuild;

{
Making optical disc images, for Disc Image Manager.
 - Rebuild: a whole new image from a tree of files, with ISO 9660 (level 3,
   multi-extent files over 4 GB), Joliet, Rock Ridge, El Torito (kept from
   the source) and UDF 1.02, 2.01, 2.50 or 2.60 (metadata partition, as on
   Blu-ray); as .iso, or as .bin/.cue with raw sectors (EDC/ECC) and audio
   tracks.
 - Append a session: the files that have not changed stay where they are, and
   the new files and directories go after the end, as on a multisession CD,
   or as growisofs does on a DVD+RW (.iso: the descriptors at sector 16 are
   rewritten, and the previous ones are kept at the start of the new session,
   so DIM can still find the earlier sessions).

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Math, DateUtils, OpticalCore, OpticalFS;

type
 TODBuildOptions = record
  ISO       : Boolean;  //ISO 9660
  Joliet    : Boolean;
  RockRidge : Boolean;
  UDFRev    : Integer;  //0 none, $0102, $0150, $0201, $0250, $0260
  Raw       : Boolean;  //.bin/.cue
  Append    : Boolean;  //As a new session
  VolumeID,
  SystemID,
  PublisherID,
  PreparerID,
  AppID     : String;
 end;

 TODProgress = procedure(done,total: Int64;var cancel: Boolean) of object;

function ODDefaultOptions: TODBuildOptions;
//vol: the volume (its Root is written; its image is the source of the data
//of the files that come from it). audio: audio tracks, in order (raw only).
function ODBuild(vol: TODVolume;audio: TFPList;const opt: TODBuildOptions;
                 outfile: String;progress: TODProgress;var error: String): Boolean;

implementation

const
 SecSize   = 2048;
 MaxExtent = $FFFFF800; //Largest ISO 9660 extent (4 GB - 2 KB)
 MaxUDFExt = $3FFFF800; //Largest UDF extent (1 GB - 2 KB)

type
 TItem = class
  Node     : TODNode;
  Parent   : TItem;
  Kids     : TFPList;
  IsDir    : Boolean;
  ISOName,
  JolName  : String;     //Joliet: UTF-8
  Depth    : Integer;
  //ISO 9660
  DirLBA,DirLen,         //ISO directory
  JDirLBA,JDirLen,       //Joliet directory
  PathNum,JPathNum: Int64;
  CE       : TODBytes;   //Rock Ridge continuation of its record (in its parent)
  CELBA,CEOfs: Int64;
  CEDot    : TODBytes;   //...of its "." record
  CEDotLBA,CEDotOfs: Int64;
  //Data
  DataLBA  : Int64;      //-1 if none, or if it keeps its extents (append)
  Keep     : Boolean;    //Append: the data stays where it is
  //UDF
  FEBlock  : Int64;      //Block of its file entry (in its partition)
  UDirBlock,UDirLen: Int64;
  UniqueID : Int64;
  constructor Create(n: TODNode;p: TItem);
  destructor Destroy; override;
 end;

 TPiece = record
  LBA  : Int64;
  Count: Int64;    //Sectors
  Kind : Integer;  //0 metadata (offset in FMeta), 1 file, 2 zeros
  Ofs  : Int64;
  Item : TItem;
 end;

 { TBuilder }

 TBuilder = class
  Vol      : TODVolume;
  Opt      : TODBuildOptions;
  Top      : TItem;
  Dirs     : TFPList;      //All directories, in path table order
  Files    : TFPList;      //All files (and links)
  Meta     : TMemoryStream;//Everything that is not file data
  Pieces   : array of TPiece;
  Base     : Int64;        //First sector of what is written (append: new session)
  Total    : Int64;        //Sectors of the image (absolute)
  Next     : Int64;        //Next free sector
  PartStart: Int64;        //UDF physical partition
  MetaStart,MetaLen: Int64;//UDF 2.50 metadata extent (physical sector, sectors)
  UseMeta  : Boolean;
  UseEFE   : Boolean;
  TagVer   : Integer;
  PVDLBA,SVDLBA,BootRecLBA,VDSTLBA: Int64;
  LPath,MPath,JLPath,JMPath,PathSize,JPathSize: Int64;
  CatLBA   : Int64;
  UniqueNext: Int64;
  NumFiles,NumDirs: Int64;
  Now0     : TDateTime;
  Progress : TODProgress;
  Done,ToDo: Int64;
  Cancel   : Boolean;
  RawMode  : Integer;      //1 or 2
  FSDBlock : Int64;        //Block of the file set descriptor
  FinalBin : String;       //Name of the .bin in the CUE sheet
  Extra    : TFPList;      //Items in no directory (hidden boot images)
  CESecs   : array of Int64;   //Sectors of Rock Ridge continuation areas
  CEBufs   : array of TODBytes;
  CEFill   : Integer;
  constructor Create;
  destructor Destroy; override;
  procedure Collect(n: TODNode;p: TItem;depth: Integer);
  procedure MakeNames(it: TItem);
  function SUSP(it: TItem;dot: Integer): TODBytes;
  procedure Parts(it: TItem;dot,nlen: Integer;var inl,ce: TODBytes);
  function RecLen(nlen: Integer;const inl,ce: TODBytes): Integer;
  procedure PlaceCE(const ce: TODBytes;var lba,ofs: Int64);
  procedure Layout;
  function Alloc(count: Int64): Int64;
  procedure AddPiece(lba,count: Int64;kind: Integer;ofs: Int64;it: TItem);
  procedure PutMeta(lba: Int64;const b: TODBytes);
  procedure PutMetaAt(lba: Int64;const b; len: Integer);
  procedure WriteISO;
  procedure WriteUDF;
  procedure SortPieces(lo,hi: Integer);
  function Write(outfile: String;audio: TFPList;var error: String): Boolean;
 end;

function ODDefaultOptions: TODBuildOptions;
begin
 Result.ISO:=True; Result.Joliet:=True; Result.RockRidge:=True;
 Result.UDFRev:=0; Result.Raw:=False; Result.Append:=False;
 Result.VolumeID:='CDROM'; Result.SystemID:='';
 Result.PublisherID:=''; Result.PreparerID:='';
 Result.AppID:='DISC IMAGE MANAGER';
end;

{ Little helpers ---------------------------------------------------------------}

procedure P8(var b: TODBytes;at: Integer;v: Int64); begin b[at]:=v and $FF; end;
procedure P16(var b: TODBytes;at: Integer;v: Int64);
begin b[at]:=v and $FF; b[at+1]:=(v shr 8)and $FF; end;
procedure P32(var b: TODBytes;at: Integer;v: Int64);
begin b[at]:=v and $FF; b[at+1]:=(v shr 8)and $FF; b[at+2]:=(v shr 16)and $FF; b[at+3]:=(v shr 24)and $FF; end;
procedure P64(var b: TODBytes;at: Integer;v: Int64);
begin P32(b,at,v and $FFFFFFFF); P32(b,at+4,v shr 32); end;
procedure B16(var b: TODBytes;at: Integer;v: Int64);
begin b[at]:=(v shr 8)and $FF; b[at+1]:=v and $FF; end;
procedure B32(var b: TODBytes;at: Integer;v: Int64);
begin b[at]:=(v shr 24)and $FF; b[at+1]:=(v shr 16)and $FF; b[at+2]:=(v shr 8)and $FF; b[at+3]:=v and $FF; end;
procedure BB16(var b: TODBytes;at: Integer;v: Int64); begin P16(b,at,v); B16(b,at+2,v); end;
procedure BB32(var b: TODBytes;at: Integer;v: Int64); begin P32(b,at,v); B32(b,at+4,v); end;
procedure PS(var b: TODBytes;at,len: Integer;s: String;pad: Char=' ');
var i: Integer;
begin
 for i:=0 to len-1 do
  if i<Length(s) then b[at+i]:=Ord(s[i+1]) else b[at+i]:=Ord(pad);
end;
function Zero(n: Integer): TODBytes; begin Result:=nil; SetLength(Result,n); end;

function Utf8ToUCS2(s: String): UnicodeString;
begin
 Result:=UTF8Decode(s);
end;

procedure PUCS2(var b: TODBytes;at,len: Integer;s: String);
var u: UnicodeString; i: Integer;
begin
 u:=Utf8ToUCS2(s);
 for i:=0 to (len div 2)-1 do
  if i<Length(u) then B16(b,at+i*2,Ord(u[i+1])) else B16(b,at+i*2,$20);
end;

//ISO 9660 date of a directory record (7 bytes)
procedure DirDate(var b: TODBytes;at: Integer;t: TDateTime);
var y,m,d,h,mi,s,ms: Word;
begin
 if t<=1 then t:=Now;
 DecodeDateTime(t,y,m,d,h,mi,s,ms);
 b[at]:=Max(0,Min(255,y-1900)); b[at+1]:=m; b[at+2]:=d;
 b[at+3]:=h; b[at+4]:=mi; b[at+5]:=s; b[at+6]:=0;
end;

//ISO 9660 date of a volume descriptor (17 bytes)
procedure VolDate(var b: TODBytes;at: Integer;t: TDateTime);
var y,m,d,h,mi,s,ms: Word;
begin
 if t<=0 then begin PS(b,at,16,'0000000000000000'); b[at+16]:=0; exit; end;
 DecodeDateTime(t,y,m,d,h,mi,s,ms);
 PS(b,at,16,Format('%.4d%.2d%.2d%.2d%.2d%.2d%.2d',[y,m,d,h,mi,s,ms div 10]));
 b[at+16]:=0;
end;

{ UDF helpers }

function Crc16(const b: TODBytes;ofs,len: Integer): Word;
var i,j: Integer; c: Word;
begin
 c:=0;
 for i:=ofs to ofs+len-1 do
 begin
  c:=c xor (b[i] shl 8);
  for j:=0 to 7 do
   if(c and $8000)<>0 then c:=(c shl 1)xor $1021 else c:=c shl 1;
 end;
 Result:=c;
end;

procedure UDFTag(var b: TODBytes;ofs,ident,ver: Integer;loc: Int64;len: Integer);
var i,s: Integer; c: Word;
begin
 P16(b,ofs,ident); P16(b,ofs+2,ver); b[ofs+5]:=0; P16(b,ofs+6,1);
 c:=Crc16(b,ofs+16,len-16);
 P16(b,ofs+8,c); P16(b,ofs+10,len-16); P32(b,ofs+12,loc);
 s:=0; for i:=0 to 15 do if i<>4 then inc(s,b[ofs+i]);
 b[ofs+4]:=s and $FF;
end;

procedure UDFTime(var b: TODBytes;at: Integer;t: TDateTime);
var y,m,d,h,mi,s,ms: Word;
begin
 if t<=1 then t:=Now;
 DecodeDateTime(t,y,m,d,h,mi,s,ms);
 P16(b,at,$1000 or ($FFF and (-2047))); //Local time, zone not known
 P16(b,at+2,y); b[at+4]:=m; b[at+5]:=d; b[at+6]:=h; b[at+7]:=mi; b[at+8]:=s;
 b[at+9]:=ms div 10; b[at+10]:=0; b[at+11]:=0;
end;

procedure RegID(var b: TODBytes;at: Integer;id: String;suffix: array of Byte);
var i: Integer;
begin
 b[at]:=0;
 PS(b,at+1,23,id,#0);
 for i:=0 to 7 do if i<=High(suffix) then b[at+24+i]:=suffix[i] else b[at+24+i]:=0;
end;

procedure CharSpec(var b: TODBytes;at: Integer);
begin
 b[at]:=0; PS(b,at+1,63,'OSTA Compressed Unicode',#0);
end;

//CS0: 8 bits if every character fits, otherwise 16
function CS0(s: String;maxbytes: Integer): TODBytes;
var u: UnicodeString; i,n: Integer; wide: Boolean=False;
begin
 u:=UTF8Decode(s);
 for i:=1 to Length(u) do if Ord(u[i])>255 then wide:=True;
 Result:=nil;
 if wide then
 begin
  n:=Min(Length(u),(maxbytes-1)div 2);
  SetLength(Result,1+n*2); Result[0]:=16;
  for i:=1 to n do begin Result[i*2-1]:=Ord(u[i]) shr 8; Result[i*2]:=Ord(u[i]) and $FF; end;
 end
 else
 begin
  n:=Min(Length(u),maxbytes-1);
  SetLength(Result,1+n); Result[0]:=8;
  for i:=1 to n do Result[i]:=Ord(u[i]);
 end;
end;

procedure DString(var b: TODBytes;at,len: Integer;s: String);
var c: TODBytes;
begin
 FillChar(b[at],len,0);
 if s='' then exit;
 c:=CS0(s,len-1);
 Move(c[0],b[at],Length(c));
 b[at+len-1]:=Length(c);
end;

function UDFPerm(n: TODNode;dir: Boolean): Cardinal;
var m: Cardinal;
begin
 m:=n.Mode and $1FF;
 if m=0 then if dir then m:=$16D {0555} else m:=$124 {0444};
 if dir then m:=m or $49; //Directories can always be searched
 Result:=(m and 7)or(((m shr 3)and 7)shl 5)or(((m shr 6)and 7)shl 10);
end;

{ TItem }

constructor TItem.Create(n: TODNode;p: TItem);
begin
 Node:=n; Parent:=p;
 Kids:=TFPList.Create;
 IsDir:=n.Kind=nkDir;
 DataLBA:=-1;
 CELBA:=-1; CEDotLBA:=-1;
 if p<>nil then p.Kids.Add(Self);
end;

destructor TItem.Destroy;
var i: Integer;
begin
 for i:=0 to Kids.Count-1 do TItem(Kids[i]).Free;
 Kids.Free;
 inherited Destroy;
end;

{ TBuilder }

constructor TBuilder.Create;
begin
 Dirs:=TFPList.Create;
 Files:=TFPList.Create;
 Meta:=TMemoryStream.Create;
 Extra:=TFPList.Create;
 UniqueNext:=16;
 CEFill:=SecSize;
 Now0:=Now;
end;

destructor TBuilder.Destroy;
var i: Integer;
begin
 if Top<>nil then Top.Free;
 for i:=0 to Extra.Count-1 do TItem(Extra[i]).Free;
 Dirs.Free; Files.Free; Meta.Free; Extra.Free;
 inherited Destroy;
end;

procedure TBuilder.Collect(n: TODNode;p: TItem;depth: Integer);
var i: Integer; it: TItem; c: TODNode;
begin
 it:=TItem.Create(n,p);
 it.IsDir:=True;
 it.Depth:=depth;
 if p=nil then Top:=it;
 inc(NumDirs);
 n.Sort;
 for i:=0 to n.Count-1 do
 begin
  c:=n.Child(i);
  if c.State<>nsNormal then continue;
  if c.Kind=nkAudio then continue;
  if c=Vol.Audio then continue;
  if c.Kind=nkDir then Collect(c,it,depth+1)
  else
  begin
   TItem.Create(c,it).Depth:=depth+1;
   if c.Kind<>nkLink then inc(NumFiles);
  end;
 end;
end;

//ISO 9660 and Joliet names of the entries of a directory
procedure TBuilder.MakeNames(it: TItem);
var
 i,j,k: Integer;
 c: TItem;
 nm,ext,bs,t: String;
 used,jused: TStringList;
 u: UnicodeString;
 function DChars(s: String;max: Integer): String;
 var x: Integer; ch: Char;
 begin
  Result:='';
  for x:=1 to Length(s) do
  begin
   ch:=UpCase(s[x]);
   if ch in['A'..'Z','0'..'9','_'] then Result:=Result+ch
   else if Ord(ch)>=$80 then
   begin
    //Skip the rest of a UTF-8 character
    if(Ord(ch) and $C0)=$C0 then Result:=Result+'_';
   end
   else Result:=Result+'_';
  end;
  Result:=Copy(Result,1,max);
 end;
begin
 used:=TStringList.Create; used.Sorted:=True; used.CaseSensitive:=False;
 jused:=TStringList.Create; jused.Sorted:=True; jused.CaseSensitive:=False;
 try
  for i:=0 to it.Kids.Count-1 do
  begin
   c:=TItem(it.Kids[i]);
   nm:=c.Node.Name;
   if c.IsDir then begin bs:=DChars(nm,31); ext:=''; end
   else
   begin
    k:=LastDelimiter('.',nm);
    if(k>1)then begin bs:=Copy(nm,1,k-1); ext:=Copy(nm,k+1,Length(nm)); end
    else begin bs:=nm; ext:=''; end;
    ext:=DChars(ext,8);
    bs:=DChars(bs,30-Length(ext)-1);
   end;
   if bs='' then bs:='_';
   t:=bs; if ext<>'' then t:=t+'.'+ext;
   j:=1;
   while used.IndexOf(t)>=0 do
   begin
    inc(j);
    t:=Copy(bs,1,Max(1,Length(bs)-Length(IntToStr(j))-1))+'~'+IntToStr(j);
    if ext<>'' then t:=t+'.'+ext;
   end;
   used.Add(t);
   if c.IsDir then c.ISOName:=t else c.ISOName:=t+';1';
   //Joliet: 64 characters
   u:=UTF8Decode(nm);
   if Length(u)>64 then
   begin
    k:=LastDelimiter('.',nm);
    if(k>1)and(Length(nm)-k<10)then
     u:=Copy(u,1,64-Length(UTF8Decode(Copy(nm,k,99))))+UTF8Decode(Copy(nm,k,99))
    else u:=Copy(u,1,64);
   end;
   for k:=1 to Length(u) do if u[k] in[WideChar('*'),WideChar('/'),WideChar(':'),WideChar(';'),WideChar('?'),WideChar('\')] then u[k]:='_';
   t:=UTF8Encode(u);
   j:=1;
   while jused.IndexOf(t)>=0 do
   begin
    inc(j);
    t:=UTF8Encode(Copy(u,1,60))+'~'+IntToStr(j);
   end;
   jused.Add(t);
   c.JolName:=t;
   if c.IsDir then MakeNames(c);
  end;
 finally
  used.Free; jused.Free;
 end;
end;

//Rock Ridge entries of a record: dot 0 = an entry, 1 = ".", 2 = ".."
function TBuilder.SUSP(it: TItem;dot: Integer): TODBytes;
var
 r: TODBytes;
 n: TODNode;
 m: Cardinal;
 nm,comp: String;
 p,l,i: Integer;
 segs: TStringArray;
 procedure Add(const x: TODBytes);
 var o: Integer;
 begin
  o:=Length(r);
  SetLength(r,o+Length(x));
  Move(x[0],r[o],Length(x));
 end;
 function Entry(sig: String;len: Integer): TODBytes;
 begin
  Result:=Zero(len);
  Result[0]:=Ord(sig[1]); Result[1]:=Ord(sig[2]); Result[2]:=len; Result[3]:=1;
 end;
 var e: TODBytes;
begin
 r:=nil;
 if(dot=2)and(it.Parent<>nil)then n:=it.Parent.Node else n:=it.Node;
 //SP in the "." of the root
 if(dot=1)and(it.Parent=nil)then
 begin
  e:=Entry('SP',7); e[4]:=$BE; e[5]:=$EF; e[6]:=0;
  Add(e);
 end;
 //PX
 m:=n.Mode;
 if m=0 then
  if n.Kind=nkDir then m:=$416D {040555} else if n.Kind=nkLink then m:=$A1FF else m:=$8124 {0100444};
 if((m and $F000)=0)then
  if n.Kind=nkDir then m:=m or $4000 else if n.Kind=nkLink then m:=m or $A000 else m:=m or $8000;
 e:=Entry('PX',36);
 BB32(e,4,m);
 if n.Kind=nkDir then BB32(e,12,2) else BB32(e,12,1);
 BB32(e,20,n.UID); BB32(e,28,n.GID);
 Add(e);
 //TF: modification, access, attributes
 e:=Entry('TF',5+21);
 e[4]:=$0E;
 DirDate(e,5,n.MTime);
 if n.ATime>1 then DirDate(e,12,n.ATime) else DirDate(e,12,n.MTime);
 if n.CTime>1 then DirDate(e,19,n.CTime) else DirDate(e,19,n.MTime);
 Add(e);
 if dot=0 then
 begin
  //NM: the name (more entries if it is long)
  nm:=n.Name;
  p:=1;
  repeat
   l:=Min(250,Length(nm)-p+1);
   e:=Entry('NM',5+l);
   if p+l<=Length(nm) then e[4]:=1 else e[4]:=0;
   for i:=0 to l-1 do e[5+i]:=Ord(nm[p+i]);
   Add(e);
   inc(p,l);
  until p>Length(nm);
  //SL: symbolic links
  if(n.Kind=nkLink)and(n.LinkTo<>'')then
  begin
   e:=Entry('SL',5);
   segs:=n.LinkTo.Split('/');
   for i:=0 to High(segs) do
   begin
    comp:=segs[i];
    l:=Length(e);
    if(i=0)and(comp='')then
    begin
     SetLength(e,l+2); e[l]:=8; e[l+1]:=0;
    end
    else if comp='.' then begin SetLength(e,l+2); e[l]:=2; e[l+1]:=0; end
    else if comp='..' then begin SetLength(e,l+2); e[l]:=4; e[l+1]:=0; end
    else if comp<>'' then
    begin
     SetLength(e,l+2+Length(comp));
     e[l]:=0; e[l+1]:=Length(comp);
     Move(comp[1],e[l+2],Length(comp));
    end;
   end;
   e[2]:=Min(255,Length(e));
   SetLength(e,e[2]);
   Add(e);
  end;
 end;
 Result:=r;
end;

{-------------------------------------------------------------------------------
Rock Ridge entries of a record: what goes in it (inl), and what goes to a
continuation area (ce). The root's "." has the ER entry in its area.
-------------------------------------------------------------------------------}
procedure TBuilder.Parts(it: TItem;dot,nlen: Integer;var inl,ce: TODBytes);
const
 Des='THE ROCK RIDGE INTERCHANGE PROTOCOL PROVIDES SUPPORT FOR POSIX FILE SYSTEM SEMANTICS';
 Src='PLEASE CONTACT DISC PUBLISHER FOR SPECIFICATION SOURCE.  SEE PUBLISHER IDENTIFIER IN PRIMARY VOLUME DESCRIPTOR FOR CONTACT INFORMATION.';
var rr: TODBytes; bs,k: Integer; er: String;
begin
 inl:=nil; ce:=nil;
 if not Opt.RockRidge then exit;
 rr:=SUSP(it,dot);
 bs:=33+nlen+((nlen+1)mod 2);
 if(dot=1)and(it.Parent=nil)then
 begin
  inl:=rr;
  er:='ER'+Chr(237)+#1+#10+Chr(Length(Des))+Chr(Length(Src))+#1+'RRIP_1991A'+Des+Src;
  SetLength(ce,Length(er));
  Move(er[1],ce[0],Length(er));
  exit;
 end;
 if bs+Length(rr)<=254 then inl:=rr
 else
 begin
  //PX and TF stay in the record; the rest goes on
  k:=36+26;
  inl:=Copy(rr,0,k);
  ce:=Copy(rr,k,Length(rr)-k);
 end;
end;

function TBuilder.RecLen(nlen: Integer;const inl,ce: TODBytes): Integer;
begin
 Result:=33+nlen+((nlen+1)mod 2)+Length(inl);
 if Length(ce)>0 then inc(Result,28);
 if(Result mod 2)<>0 then inc(Result);
end;

procedure TBuilder.PlaceCE(const ce: TODBytes;var lba,ofs: Int64);
begin
 lba:=-1; ofs:=0;
 if Length(ce)=0 then exit;
 if CEFill+Length(ce)>SecSize then
 begin
  SetLength(CESecs,Length(CESecs)+1);
  SetLength(CEBufs,Length(CEBufs)+1);
  CESecs[High(CESecs)]:=Alloc(1);
  CEBufs[High(CEBufs)]:=Zero(SecSize);
  CEFill:=0;
 end;
 lba:=CESecs[High(CESecs)];
 ofs:=CEFill;
 Move(ce[0],CEBufs[High(CEBufs)][CEFill],Length(ce));
 inc(CEFill,Length(ce));
end;

function TBuilder.Alloc(count: Int64): Int64;
begin
 Result:=Next;
 inc(Next,count);
end;

procedure TBuilder.AddPiece(lba,count: Int64;kind: Integer;ofs: Int64;it: TItem);
begin
 if count<=0 then exit;
 SetLength(Pieces,Length(Pieces)+1);
 Pieces[High(Pieces)].LBA:=lba;
 Pieces[High(Pieces)].Count:=count;
 Pieces[High(Pieces)].Kind:=kind;
 Pieces[High(Pieces)].Ofs:=ofs;
 Pieces[High(Pieces)].Item:=it;
end;

//Metadata sectors: kept in Meta, one piece each run
procedure TBuilder.PutMetaAt(lba: Int64;const b;len: Integer);
var cnt: Int64; pad: TODBytes;
begin
 cnt:=(len+SecSize-1)div SecSize;
 AddPiece(lba,cnt,0,Meta.Size,nil);
 Meta.Position:=Meta.Size;
 if len>0 then Meta.Write(b,len);
 pad:=Zero(cnt*SecSize-len);
 if Length(pad)>0 then Meta.Write(pad[0],Length(pad));
end;

procedure TBuilder.PutMeta(lba: Int64;const b: TODBytes);
begin
 if Length(b)>0 then PutMetaAt(lba,b[0],Length(b));
end;

{-------------------------------------------------------------------------------
Where everything goes
-------------------------------------------------------------------------------}
procedure TBuilder.Layout;
var
 i,k,lvl: Integer;
 it,c: TItem;
 q: TFPList;
 size,nl: Int64;
 inl,ce: TODBytes;
 order: TFPList;
 found: Boolean;
 function DirSize(d: TItem;joliet: Boolean): Int64;
 var x,rl: Integer; pos: Int64; kid: TItem; i2,c2: TODBytes;
 begin
  pos:=0;
  //"." and ".."
  for x:=1 to 2 do
  begin
   if joliet then rl:=34
   else begin Parts(d,x,1,i2,c2); rl:=RecLen(1,i2,c2); end;
   inc(pos,rl);
  end;
  for x:=0 to d.Kids.Count-1 do
  begin
   kid:=TItem(d.Kids[x]);
   if joliet then
   begin
    nl:=Length(UTF8Decode(kid.JolName))*2+IfThen(kid.IsDir,0,4);
    rl:=RecLen(nl,nil,nil);
   end
   else
   begin
    nl:=Length(kid.ISOName);
    Parts(kid,0,nl,i2,c2);
    rl:=RecLen(nl,i2,c2);
   end;
   //Big files: one record for each extent
   if(not kid.IsDir)and(kid.Node.Size>MaxExtent)and(kid.Node.Kind<>nkLink)then
   begin
    size:=(kid.Node.Size+MaxExtent-1)div MaxExtent;
    while size>0 do
    begin
     if(pos mod SecSize)+rl>SecSize then pos:=((pos div SecSize)+1)*SecSize;
     inc(pos,rl);
     dec(size);
    end;
    continue;
   end;
   if(pos mod SecSize)+rl>SecSize then pos:=((pos div SecSize)+1)*SecSize;
   inc(pos,rl);
  end;
  Result:=((pos+SecSize-1)div SecSize)*SecSize;
 end;
 function FIDLen(nm: String): Integer;
 begin
  if nm='' then Result:=40 else Result:=((38+Length(CS0(nm,255))+3)div 4)*4;
 end;
begin
 //Directories in path table order (by level, then parent, then name)
 q:=TFPList.Create;
 q.Add(Top);
 i:=0;
 while i<q.Count do
 begin
  it:=TItem(q[i]);
  Dirs.Add(it);
  it.PathNum:=Dirs.Count;
  for k:=0 to it.Kids.Count-1 do
   if TItem(it.Kids[k]).IsDir then q.Add(it.Kids[k])
   else Files.Add(it.Kids[k]);
  inc(i);
 end;
 q.Free;
 //Boot images that are in no directory
 for k:=0 to Length(Vol.Boots)-1 do
  if(Vol.Boots[k].Node<>nil)and(Vol.Boots[k].Node.State=nsBoot)then
  begin
   found:=False;
   for i:=0 to Extra.Count-1 do if TItem(Extra[i]).Node=Vol.Boots[k].Node then found:=True;
   if found then continue;
   it:=TItem.Create(Vol.Boots[k].Node,nil);
   Extra.Add(it);
   Files.Add(it);
  end;
 //Path tables
 PathSize:=0; JPathSize:=0;
 for i:=0 to Dirs.Count-1 do
 begin
  it:=TItem(Dirs[i]);
  if it.Parent=nil then nl:=1 else nl:=Length(it.ISOName);
  inc(PathSize,8+nl+(nl mod 2));
  if it.Parent=nil then nl:=1 else nl:=Length(UTF8Decode(it.JolName))*2;
  inc(JPathSize,8+nl+(nl mod 2));
 end;
 if Opt.ISO then
 begin
  LPath:=Alloc((PathSize+SecSize-1)div SecSize);
  MPath:=Alloc((PathSize+SecSize-1)div SecSize);
  if Opt.Joliet then
  begin
   JLPath:=Alloc((JPathSize+SecSize-1)div SecSize);
   JMPath:=Alloc((JPathSize+SecSize-1)div SecSize);
  end;
  //Directories
  for i:=0 to Dirs.Count-1 do
  begin
   it:=TItem(Dirs[i]);
   it.DirLen:=DirSize(it,False);
   it.DirLBA:=Alloc(it.DirLen div SecSize);
  end;
  if Opt.Joliet then
   for i:=0 to Dirs.Count-1 do
   begin
    it:=TItem(Dirs[i]);
    it.JDirLen:=DirSize(it,True);
    it.JDirLBA:=Alloc(it.JDirLen div SecSize);
   end;
  //Rock Ridge continuation areas
  if Opt.RockRidge then
   for i:=0 to Dirs.Count-1 do
   begin
    it:=TItem(Dirs[i]);
    Parts(it,1,1,inl,ce);
    it.CEDot:=ce;
    PlaceCE(ce,it.CEDotLBA,it.CEDotOfs);
    for k:=0 to it.Kids.Count-1 do
    begin
     c:=TItem(it.Kids[k]);
     Parts(c,0,Length(c.ISOName),inl,ce);
     c.CE:=ce;
     PlaceCE(ce,c.CELBA,c.CEOfs);
    end;
   end;
 end;
 //Boot catalog: its own sector, unless it is a file
 CatLBA:=-1;
 if Vol.HasBoot and Opt.ISO then
 begin
  found:=False;
  for i:=0 to Files.Count-1 do if TItem(Files[i]).Node=Vol.BootNode then found:=True;
  if not found then CatLBA:=Alloc(1);
 end;
 //UDF: file entries and directories
 if Opt.UDFRev<>0 then
 begin
  if UseMeta then
  begin
   MetaStart:=Next;
   FSDBlock:=0;
   k:=2;
  end
  else FSDBlock:=Alloc(2)-PartStart;
  for i:=0 to Dirs.Count-1 do
  begin
   it:=TItem(Dirs[i]);
   if UseMeta then begin it.FEBlock:=k; inc(k); end
   else it.FEBlock:=Alloc(1)-PartStart;
   size:=FIDLen('');
   //(Symbolic links only in Rock Ridge: many UDF readers refuse them)
   for lvl:=0 to it.Kids.Count-1 do
    if TItem(it.Kids[lvl]).Node.Kind<>nkLink then
     inc(size,FIDLen(TItem(it.Kids[lvl]).Node.Name));
   it.UDirLen:=size;
   if UseMeta then begin it.UDirBlock:=k; inc(k,(size+SecSize-1)div SecSize); end
   else it.UDirBlock:=Alloc((size+SecSize-1)div SecSize)-PartStart;
   if it.Parent=nil then it.UniqueID:=0
   else begin it.UniqueID:=UniqueNext; inc(UniqueNext); end;
   for lvl:=0 to it.Kids.Count-1 do
   begin
    c:=TItem(it.Kids[lvl]);
    if c.IsDir or(c.Node.Kind=nkLink)then continue;
    if UseMeta then begin c.FEBlock:=k; inc(k); end
    else c.FEBlock:=Alloc(1)-PartStart;
    c.UniqueID:=UniqueNext; inc(UniqueNext);
   end;
  end;
  if UseMeta then
  begin
   //Round up to the allocation unit (32 blocks)
   MetaLen:=((k+31)div 32)*32;
   Alloc(MetaLen);
   //Metadata file and its mirror
   Alloc(2);
  end;
 end;
 //File data: files from the source in the order they were on it, then the new
 order:=TFPList.Create;
 for i:=0 to Files.Count-1 do order.Add(Files[i]);
 for i:=1 to order.Count-1 do
 begin
  it:=TItem(order[i]);
  k:=i-1;
  while(k>=0)and((TItem(order[k]).Node.IsNew and not it.Node.IsNew)
    or((TItem(order[k]).Node.IsNew=it.Node.IsNew)and not it.Node.IsNew
       and(TItem(order[k]).Node.FirstLBA>it.Node.FirstLBA)))do
  begin
   order[k+1]:=order[k];
   dec(k);
  end;
  order[k+1]:=it;
 end;
 for i:=0 to order.Count-1 do
 begin
  it:=TItem(order[i]);
  if it.Node.Kind=nkLink then continue;
  if(it.Node=Vol.BootNode)and Vol.HasBoot and Opt.ISO then
  begin
   //The catalog is written new, where the file is
   CatLBA:=Alloc(1);
   it.DataLBA:=CatLBA;
   continue;
  end;
  if it.Node.Size=0 then continue;
  //Append: what has not changed stays where it is
  if Opt.Append and(not it.Node.IsNew)and(Length(it.Node.Extents)>0)
  and not it.Node.HasEmbed and(it.Node.Kind<>nkAudio)then
  begin
   it.Keep:=True;
   continue;
  end;
  it.DataLBA:=Alloc((it.Node.Size+SecSize-1)div SecSize);
  AddPiece(it.DataLBA,(it.Node.Size+SecSize-1)div SecSize,1,0,it);
 end;
 order.Free;
 //The end: the last anchor of UDF
 if Opt.UDFRev<>0 then
 begin
  Total:=Max(Next+1,Int64(257+1));
  Next:=Total;
 end
 else Total:=Next;
end;

{-------------------------------------------------------------------------------
ISO 9660, Joliet and Rock Ridge structures
-------------------------------------------------------------------------------}
procedure TBuilder.WriteISO;
var
 i: Integer;
 pt,b,d: TODBytes;
 pos: Integer;
 procedure PathRec(var t: TODBytes;var p: Integer;dd: TItem;big,joliet: Boolean);
 var n,y: Integer; u: UnicodeString; l: Int64; par: Int64;
 begin
  if dd.Parent=nil then n:=1
  else if joliet then n:=Length(UTF8Decode(dd.JolName))*2
  else n:=Length(dd.ISOName);
  t[p]:=n; t[p+1]:=0;
  if joliet then l:=dd.JDirLBA else l:=dd.DirLBA;
  if dd.Parent=nil then par:=1 else par:=dd.Parent.PathNum;
  if big then begin B32(t,p+2,l); B16(t,p+6,par); end
  else begin P32(t,p+2,l); P16(t,p+6,par); end;
  if dd.Parent=nil then t[p+8]:=0
  else if joliet then
  begin
   u:=UTF8Decode(dd.JolName);
   for y:=1 to Length(u) do B16(t,p+8+(y-1)*2,Ord(u[y]));
  end
  else Move(dd.ISOName[1],t[p+8],n);
  inc(p,8+n+(n mod 2));
 end;
 //A directory record
 function Rec(const nm: TODBytes;lba,len: Int64;flags: Byte;
              const inl,ce: TODBytes;cel,ceo: Int64;tm: TDateTime): TODBytes;
 var l,o: Integer; e: TODBytes;
 begin
  Result:=Zero(RecLen(Length(nm),inl,ce));
  l:=33+Length(nm)+((Length(nm)+1)mod 2);
  Result[0]:=Length(Result);
  BB32(Result,2,lba); BB32(Result,10,len);
  DirDate(Result,18,tm);
  Result[25]:=flags;
  BB16(Result,28,1);
  Result[32]:=Length(nm);
  if Length(nm)>0 then Move(nm[0],Result[33],Length(nm));
  o:=l;
  if Length(inl)>0 then begin Move(inl[0],Result[o],Length(inl)); inc(o,Length(inl)); end;
  if Length(ce)>0 then
  begin
   e:=Zero(28);
   e[0]:=Ord('C'); e[1]:=Ord('E'); e[2]:=28; e[3]:=1;
   BB32(e,4,cel); BB32(e,12,ceo); BB32(e,20,Length(ce));
   Move(e[0],Result[o],28);
  end;
 end;
 function Name8(t: String): TODBytes;
 begin Result:=nil; SetLength(Result,Length(t)); if t<>'' then Move(t[1],Result[0],Length(t)); end;
 function NameJ(t: String;isdir: Boolean): TODBytes;
 var u: UnicodeString; y: Integer;
 begin
  u:=UTF8Decode(t);
  if not isdir then u:=u+';1';
  Result:=Zero(Length(u)*2);
  for y:=1 to Length(u) do B16(Result,(y-1)*2,Ord(u[y]));
 end;
 function DotName(n: Byte): TODBytes;
 begin Result:=Zero(1); Result[0]:=n; end;
 procedure Emit(var dd: TODBytes;var p: Integer;const r: TODBytes);
 begin
  if(p mod SecSize)+Length(r)>SecSize then p:=((p div SecSize)+1)*SecSize;
  Move(r[0],dd[p],Length(r));
  inc(p,Length(r));
 end;
 procedure WriteDir(it: TItem;joliet: Boolean);
 var
  y: Integer; kid: TItem; f: Byte; nm,inl,ce: TODBytes;
  dlba,dlen,plba,plen,lba,rem,elen: Int64;
 begin
  if joliet then begin dlba:=it.JDirLBA; dlen:=it.JDirLen; end
  else begin dlba:=it.DirLBA; dlen:=it.DirLen; end;
  if it.Parent=nil then begin plba:=dlba; plen:=dlen; end
  else if joliet then begin plba:=it.Parent.JDirLBA; plen:=it.Parent.JDirLen; end
  else begin plba:=it.Parent.DirLBA; plen:=it.Parent.DirLen; end;
  d:=Zero(dlen);
  pos:=0;
  //"." and ".."
  inl:=nil; ce:=nil;
  if not joliet then Parts(it,1,1,inl,ce);
  Emit(d,pos,Rec(DotName(0),dlba,dlen,2,inl,ce,it.CEDotLBA,it.CEDotOfs,it.Node.MTime));
  inl:=nil; ce:=nil;
  if not joliet then Parts(it,2,1,inl,ce);
  Emit(d,pos,Rec(DotName(1),plba,plen,2,inl,ce,-1,0,it.Node.MTime));
  for y:=0 to it.Kids.Count-1 do
  begin
   kid:=TItem(it.Kids[y]);
   inl:=nil; ce:=nil;
   if joliet then nm:=NameJ(kid.JolName,kid.IsDir)
   else
   begin
    nm:=Name8(kid.ISOName);
    Parts(kid,0,Length(nm),inl,ce);
   end;
   f:=0;
   if kid.Node.Hidden then f:=f or 1;
   if kid.IsDir then
   begin
    if joliet then Emit(d,pos,Rec(nm,kid.JDirLBA,kid.JDirLen,f or 2,nil,nil,-1,0,kid.Node.MTime))
    else Emit(d,pos,Rec(nm,kid.DirLBA,kid.DirLen,f or 2,inl,ce,kid.CELBA,kid.CEOfs,kid.Node.MTime));
    continue;
   end;
   //Where its data is
   if kid.Keep then lba:=kid.Node.FirstLBA else lba:=kid.DataLBA;
   if lba<0 then lba:=0;
   if kid.Node.Kind=nkLink then rem:=0 else rem:=kid.Node.Size;
   repeat
    elen:=Min(rem,Int64(MaxExtent));
    if rem>MaxExtent then f:=f or $80 else f:=f and $7F;
    Emit(d,pos,Rec(nm,lba,elen,f,inl,ce,kid.CELBA,kid.CEOfs,kid.Node.MTime));
    inc(lba,elen div SecSize);
    dec(rem,elen);
   until rem<=0;
  end;
  PutMeta(dlba,d);
 end;
 procedure VD(at: Int64;typ: Byte;joliet: Boolean);
 var r: TODBytes;
 begin
  b:=Zero(SecSize);
  b[0]:=typ; PS(b,1,5,'CD001'); b[6]:=1;
  if joliet then
  begin
   PUCS2(b,8,32,Opt.SystemID); PUCS2(b,40,32,Opt.VolumeID);
   b[88]:=$25; b[89]:=$2F; b[90]:=$45;
   PUCS2(b,190,128,''); PUCS2(b,318,128,Opt.PublisherID);
   PUCS2(b,446,128,Opt.PreparerID); PUCS2(b,574,128,Opt.AppID);
   PUCS2(b,702,36,''); PUCS2(b,739,36,''); PUCS2(b,776,36,'');
   BB32(b,132,JPathSize); P32(b,140,JLPath); B32(b,148,JMPath);
   r:=Rec(DotName(0),Top.JDirLBA,Top.JDirLen,2,nil,nil,-1,0,Top.Node.MTime);
  end
  else
  begin
   PS(b,8,32,UpperCase(Opt.SystemID)); PS(b,40,32,UpperCase(Opt.VolumeID));
   PS(b,190,128,''); PS(b,318,128,UpperCase(Opt.PublisherID));
   PS(b,446,128,UpperCase(Opt.PreparerID)); PS(b,574,128,UpperCase(Opt.AppID));
   PS(b,702,37,''); PS(b,739,37,''); PS(b,776,37,'');
   BB32(b,132,PathSize); P32(b,140,LPath); B32(b,148,MPath);
   r:=Rec(DotName(0),Top.DirLBA,Top.DirLen,2,nil,nil,-1,0,Top.Node.MTime);
  end;
  Move(r[0],b[156],34);
  BB32(b,80,Total);
  BB16(b,120,1); BB16(b,124,1); BB16(b,128,SecSize);
  VolDate(b,813,Now0); VolDate(b,830,Now0); VolDate(b,847,0); VolDate(b,864,0);
  b[881]:=1;
  PutMeta(at,b);
 end;
begin
 //Path tables
 pt:=Zero(((PathSize+SecSize-1)div SecSize)*SecSize);
 pos:=0;
 for i:=0 to Dirs.Count-1 do PathRec(pt,pos,TItem(Dirs[i]),False,False);
 PutMeta(LPath,pt);
 pt:=Zero(Length(pt)); pos:=0;
 for i:=0 to Dirs.Count-1 do PathRec(pt,pos,TItem(Dirs[i]),True,False);
 PutMeta(MPath,pt);
 if Opt.Joliet then
 begin
  pt:=Zero(((JPathSize+SecSize-1)div SecSize)*SecSize);
  pos:=0;
  for i:=0 to Dirs.Count-1 do PathRec(pt,pos,TItem(Dirs[i]),False,True);
  PutMeta(JLPath,pt);
  pt:=Zero(Length(pt)); pos:=0;
  for i:=0 to Dirs.Count-1 do PathRec(pt,pos,TItem(Dirs[i]),True,True);
  PutMeta(JMPath,pt);
 end;
 //Directories
 for i:=0 to Dirs.Count-1 do WriteDir(TItem(Dirs[i]),False);
 if Opt.Joliet then for i:=0 to Dirs.Count-1 do WriteDir(TItem(Dirs[i]),True);
 //Continuation areas
 for i:=0 to High(CESecs) do PutMeta(CESecs[i],CEBufs[i]);
 //Volume descriptors
 VD(PVDLBA,1,False);
 if Opt.Joliet then VD(SVDLBA,2,True);
 if Vol.HasBoot then
 begin
  b:=Zero(SecSize);
  b[0]:=0; PS(b,1,5,'CD001'); b[6]:=1;
  PS(b,7,32,'EL TORITO SPECIFICATION',#0);
  P32(b,$47,CatLBA);
  PutMeta(BootRecLBA,b);
 end;
 b:=Zero(SecSize);
 b[0]:=255; PS(b,1,5,'CD001'); b[6]:=1;
 PutMeta(VDSTLBA,b);
end;

{-------------------------------------------------------------------------------
UDF structures
-------------------------------------------------------------------------------}
procedure TBuilder.WriteUDF;
var
 b,fe,dd,fid,nmb: TODBytes;
 i,k,o,lad,ftype,flags,mapl: Integer;
 it,c: TItem;
 vds,rvds,lvid: Int64;
 rev: Integer;
 suffix: array[0..1] of Byte;
 metapart: Integer;
 dataPart: Integer;
 rem,pos,elen,blocks: Int64;
 metabuf: TODBytes;
 procedure Out(blk: Int64;const x: TODBytes);
 begin
  if UseMeta then Move(x[0],metabuf[blk*SecSize],Min(Length(x),Length(metabuf)-blk*SecSize))
  else PutMeta(PartStart+blk,x);
 end;
 //Physical sector of a block of the partition where FEs and directories are
 function Abs0(blk: Int64): Int64;
 begin
  if UseMeta then Result:=MetaStart+blk else Result:=PartStart+blk;
 end;
 procedure LongAd(var x: TODBytes;at: Integer;len,blk: Int64;part: Integer;uid: Int64);
 begin
  P32(x,at,len); P32(x,at+4,blk); P16(x,at+8,part);
  P16(x,at+10,0); P32(x,at+12,uid and $FFFFFFFF);
 end;
 function FIDBytes(nm: String;ch: Byte;blk: Int64;uid: Int64;loc: Int64): TODBytes;
 var l: Integer;
 begin
  if nm='' then nmb:=nil else nmb:=CS0(nm,255);
  l:=((38+Length(nmb)+3)div 4)*4;
  Result:=Zero(l);
  P16(Result,16,1);
  Result[18]:=ch;
  Result[19]:=Length(nmb);
  LongAd(Result,20,SecSize,blk,metapart,uid);
  P16(Result,36,0);
  if Length(nmb)>0 then Move(nmb[0],Result[38],Length(nmb));
  UDFTag(Result,0,257,TagVer,loc,l);
 end;
 //A file entry; ads: allocation descriptors
 function MakeFE(it: TItem;blk: Int64;ftype: Integer;size: Int64;const ads: TODBytes;
                 adtype: Integer;links: Integer): TODBytes;
 var bs,l: Integer; n: TODNode;
 begin
  n:=it.Node;
  Result:=Zero(SecSize);
  //ICB tag
  P16(Result,16+4,4); P16(Result,16+8,1);
  Result[16+11]:=ftype;
  P16(Result,16+18,adtype);
  P32(Result,36,$FFFFFFFF); P32(Result,40,$FFFFFFFF); //uid/gid not set
  if n.UID<>0 then P32(Result,36,n.UID);
  if n.GID<>0 then P32(Result,40,n.GID);
  P32(Result,44,UDFPerm(n,ftype=4));
  P16(Result,48,links);
  P64(Result,56,size);
  if UseEFE then
  begin
   P64(Result,64,size);
   if adtype=3 then P64(Result,72,0) else P64(Result,72,(size+SecSize-1)div SecSize);
   UDFTime(Result,80,n.ATime); UDFTime(Result,92,n.MTime);
   if n.CTime>1 then UDFTime(Result,104,n.CTime) else UDFTime(Result,104,n.MTime);
   UDFTime(Result,116,n.MTime);
   P32(Result,128,1);
   RegID(Result,168,'*DIM',[]);
   P64(Result,200,it.UniqueID);
   bs:=216;
   P32(Result,208,0); P32(Result,212,Length(ads));
  end
  else
  begin
   if adtype=3 then P64(Result,64,0) else P64(Result,64,(size+SecSize-1)div SecSize);
   UDFTime(Result,72,n.ATime); UDFTime(Result,84,n.MTime); UDFTime(Result,96,n.MTime);
   P32(Result,108,1);
   RegID(Result,128,'*DIM',[]);
   P64(Result,160,it.UniqueID);
   bs:=176;
   P32(Result,168,0); P32(Result,172,Length(ads));
  end;
  if Length(ads)>0 then Move(ads[0],Result[bs],Length(ads));
  l:=bs+Length(ads);
  if UseEFE then UDFTag(Result,0,266,TagVer,blk,l) else UDFTag(Result,0,261,TagVer,blk,l);
  SetLength(Result,SecSize);
 end;
 //Path components of a symbolic link
 function LinkData(t: String): TODBytes;
 var segs: TStringArray; x,l: Integer; nb: TODBytes;
 begin
  Result:=nil;
  if(t<>'')and(t[1]='/')then
  begin
   SetLength(Result,4); FillChar(Result[0],4,0); Result[0]:=2;
  end;
  segs:=t.Split('/');
  for x:=0 to High(segs) do
  begin
   if segs[x]='' then continue;
   l:=Length(Result);
   if segs[x]='.' then begin SetLength(Result,l+4); FillChar(Result[l],4,0); Result[l]:=4; end
   else if segs[x]='..' then begin SetLength(Result,l+4); FillChar(Result[l],4,0); Result[l]:=3; end
   else
   begin
    nb:=CS0(segs[x],255);
    SetLength(Result,l+4+Length(nb));
    Result[l]:=5; Result[l+1]:=Length(nb); Result[l+2]:=0; Result[l+3]:=0;
    Move(nb[0],Result[l+4],Length(nb));
   end;
  end;
 end;
 function DataADs(it: TItem;var adtype: Integer): TODBytes;
 var p,cnt: Integer; lba,left,l: Int64; e: Integer;
 begin
  Result:=nil;
  if it.Node.Size=0 then begin adtype:=0; exit; end;
  //Long (UDF 2.50, the data is in the physical partition) or short
  if UseMeta then adtype:=1 else adtype:=0;
  if it.Keep then
  begin
   //The extents it had (absolute) in this partition
   for e:=0 to Length(it.Node.Extents)-1 do
   begin
    left:=it.Node.Extents[e].Len; lba:=it.Node.Extents[e].LBA;
    while left>0 do
    begin
     l:=Min(left,Int64(MaxUDFExt));
     p:=Length(Result);
     if adtype=1 then
     begin
      SetLength(Result,p+16); FillChar(Result[p],16,0);
      if lba<0 then P32(Result,p,l or $80000000) else
      begin P32(Result,p,l); P32(Result,p+4,lba-PartStart); P16(Result,p+8,dataPart); end;
     end
     else
     begin
      SetLength(Result,p+8);
      if lba<0 then begin P32(Result,p,l or $80000000); P32(Result,p+4,0); end
      else begin P32(Result,p,l); P32(Result,p+4,lba-PartStart); end;
     end;
     dec(left,l); if lba>=0 then inc(lba,l div SecSize);
    end;
   end;
   exit;
  end;
  left:=it.Node.Size; lba:=it.DataLBA;
  cnt:=0;
  while left>0 do
  begin
   l:=Min(left,Int64(MaxUDFExt));
   p:=Length(Result);
   if adtype=1 then
   begin
    SetLength(Result,p+16); FillChar(Result[p],16,0);
    P32(Result,p,l); P32(Result,p+4,lba-PartStart); P16(Result,p+8,dataPart);
   end
   else
   begin
    SetLength(Result,p+8);
    P32(Result,p,l); P32(Result,p+4,lba-PartStart);
   end;
   dec(left,l); inc(lba,l div SecSize);
   inc(cnt);
  end;
 end;
begin
 rev:=Opt.UDFRev;
 suffix[0]:=rev and $FF; suffix[1]:=rev shr 8;
 if UseMeta then metapart:=1 else metapart:=0;
 dataPart:=0;
 metabuf:=nil;
 if UseMeta then SetLength(metabuf,MetaLen*SecSize);
 //Volume recognition sequence is with the ISO descriptors (see Write)
 //(always at these places: on an appended session they are rewritten)
 vds:=32; rvds:=48; lvid:=64;
 //FSD (block 0) and terminator (block 1)
 b:=Zero(SecSize);
 UDFTime(b,16,Now0);
 P16(b,28,3); P16(b,30,3); P32(b,32,1); P32(b,36,1);
 CharSpec(b,48); DString(b,112,128,Opt.VolumeID);
 CharSpec(b,240); DString(b,304,32,Opt.VolumeID);
 LongAd(b,400,SecSize,Top.FEBlock,metapart,0);
 RegID(b,416,'*OSTA UDF Compliant',[suffix[0],suffix[1],0]);
 UDFTag(b,0,256,TagVer,FSDBlock,512);
 Out(FSDBlock,b);
 b:=Zero(SecSize);
 UDFTag(b,0,8,TagVer,FSDBlock+1,512);
 Out(FSDBlock+1,b);
 //Directories and files
 for i:=0 to Dirs.Count-1 do
 begin
  it:=TItem(Dirs[i]);
  //Directory data: parent, then the entries
  dd:=Zero(((it.UDirLen+SecSize-1)div SecSize)*SecSize);
  o:=0;
  if it.Parent=nil then
   fid:=FIDBytes('',8 or 2,it.FEBlock,it.UniqueID,it.UDirBlock)
  else
   fid:=FIDBytes('',8 or 2,it.Parent.FEBlock,it.Parent.UniqueID,it.UDirBlock);
  Move(fid[0],dd[o],Length(fid)); inc(o,Length(fid));
  k:=1;
  for k:=0 to it.Kids.Count-1 do
  begin
   c:=TItem(it.Kids[k]);
   if c.Node.Kind=nkLink then continue;
   flags:=0;
   if c.IsDir then flags:=flags or 2;
   if c.Node.Hidden then flags:=flags or 1;
   fid:=FIDBytes(c.Node.Name,flags,c.FEBlock,c.UniqueID,it.UDirBlock+o div SecSize);
   Move(fid[0],dd[o],Length(fid)); inc(o,Length(fid));
  end;
  for k:=0 to Length(dd) div SecSize-1 do
   Out(it.UDirBlock+k,Copy(dd,k*SecSize,SecSize));
  //Its file entry
  b:=Zero(8);
  P32(b,0,it.UDirLen); P32(b,4,it.UDirBlock);
  k:=1;
  for o:=0 to it.Kids.Count-1 do if TItem(it.Kids[o]).IsDir then inc(k);
  Out(it.FEBlock,MakeFE(it,it.FEBlock,4,it.UDirLen,b,0,k));
  //The files in it
  for o:=0 to it.Kids.Count-1 do
  begin
   c:=TItem(it.Kids[o]);
   if c.IsDir then continue;
   if c.Node.Kind=nkLink then continue;
   b:=DataADs(c,lad);
   Out(c.FEBlock,MakeFE(c,c.FEBlock,5,c.Node.Size,b,lad,1));
  end;
 end;
 if UseMeta then
 begin
  PutMeta(MetaStart,metabuf);
  //Metadata file and mirror: the same extent
  b:=Zero(8);
  P32(b,0,MetaLen*SecSize); P32(b,4,MetaStart-PartStart);
  it:=TItem.Create(Top.Node,nil);
  it.UniqueID:=0;
  PutMeta(MetaStart+MetaLen,MakeFE(it,MetaStart+MetaLen-PartStart,250,MetaLen*SecSize,b,0,1));
  PutMeta(MetaStart+MetaLen+1,MakeFE(it,MetaStart+MetaLen+1-PartStart,251,MetaLen*SecSize,b,0,1));
  it.Free;
 end;
 //Volume descriptor sequence (main, and reserve)
 for k:=0 to 1 do
 begin
  if k=0 then pos:=vds else pos:=rvds;
  //Primary volume descriptor
  b:=Zero(SecSize);
  P32(b,16,0); P32(b,20,0);
  DString(b,24,32,Opt.VolumeID);
  P16(b,56,1); P16(b,58,1); P16(b,60,2); P16(b,62,3); P32(b,64,1); P32(b,68,1);
  DString(b,72,128,IntToHex(DateTimeToUnix(Now0),8)+'DIM'+Opt.VolumeID);
  CharSpec(b,200); CharSpec(b,264);
  RegID(b,344,'',[]);
  UDFTime(b,376,Now0);
  RegID(b,388,'*DIM',[]);
  UDFTag(b,0,1,TagVer,pos,512);
  PutMeta(pos,b);
  //Implementation use volume descriptor
  b:=Zero(SecSize);
  P32(b,16,1);
  RegID(b,20,'*UDF LV Info',[suffix[0],suffix[1],0,0]);
  CharSpec(b,52); DString(b,116,128,Opt.VolumeID);
  RegID(b,352,'*DIM',[]);
  UDFTag(b,0,4,TagVer,pos+1,512);
  PutMeta(pos+1,b);
  //Partition descriptor
  b:=Zero(SecSize);
  P32(b,16,2); P16(b,20,1); P16(b,22,0);
  if rev<$0200 then RegID(b,24,'+NSR02',[]) else RegID(b,24,'+NSR03',[]);
  P32(b,184,1); //Read only
  P32(b,188,PartStart); P32(b,192,Total-1-PartStart);
  RegID(b,196,'*DIM',[]);
  UDFTag(b,0,5,TagVer,pos+2,512);
  PutMeta(pos+2,b);
  //Logical volume descriptor
  b:=Zero(SecSize);
  P32(b,16,3);
  CharSpec(b,20); DString(b,84,128,Opt.VolumeID);
  P32(b,212,SecSize);
  RegID(b,216,'*OSTA UDF Compliant',[suffix[0],suffix[1],0]);
  LongAd(b,248,SecSize,FSDBlock,metapart,0);
  RegID(b,272,'*DIM',[]);
  P32(b,432,2*SecSize); P32(b,436,lvid);
  //Partition maps
  b[440]:=1; b[441]:=6; P16(b,442,1); P16(b,444,0);
  mapl:=6;
  if UseMeta then
  begin
   b[446]:=2; b[447]:=64;
   RegID(b,446+4,'*UDF Metadata Partition',[suffix[0],suffix[1],0,0]);
   P16(b,446+36,1); P16(b,446+38,0);
   P32(b,446+40,MetaStart+MetaLen-PartStart);
   P32(b,446+44,MetaStart+MetaLen+1-PartStart);
   P32(b,446+48,$FFFFFFFF);
   P32(b,446+52,32); P16(b,446+56,1); b[446+58]:=0;
   inc(mapl,64);
   P32(b,268,2);
  end
  else P32(b,268,1);
  P32(b,264,mapl);
  UDFTag(b,0,6,TagVer,pos+3,440+mapl);
  PutMeta(pos+3,b);
  //Unallocated space descriptor
  b:=Zero(SecSize);
  P32(b,16,4); P32(b,20,0);
  UDFTag(b,0,7,TagVer,pos+4,24);
  PutMeta(pos+4,b);
  //Terminator
  b:=Zero(SecSize);
  UDFTag(b,0,8,TagVer,pos+5,512);
  PutMeta(pos+5,b);
 end;
 //Logical volume integrity descriptor (closed) and terminator
 b:=Zero(SecSize);
 UDFTime(b,16,Now0);
 P32(b,28,1);
 P64(b,40,UniqueNext);
 if UseMeta then k:=2 else k:=1;
 P32(b,72,k);
 P32(b,76,46);
 for i:=0 to k-1 do P32(b,80+i*4,0);
 for i:=0 to k-1 do
  if i=0 then P32(b,80+k*4+i*4,Total-1-PartStart) else P32(b,80+k*4+i*4,MetaLen);
 o:=80+k*8;
 RegID(b,o,'*DIM',[]);
 P32(b,o+32,NumFiles); P32(b,o+36,NumDirs);
 P16(b,o+40,rev); P16(b,o+42,rev); P16(b,o+44,rev);
 UDFTag(b,0,9,TagVer,lvid,o+46);
 PutMeta(lvid,b);
 b:=Zero(SecSize);
 UDFTag(b,0,8,TagVer,lvid+1,512);
 PutMeta(lvid+1,b);
 //Anchors: at 256 and at the end
 for k:=0 to 1 do
 begin
  if k=0 then pos:=256 else pos:=Total-1;
  b:=Zero(SecSize);
  P32(b,16,16*SecSize); P32(b,20,vds);
  P32(b,24,16*SecSize); P32(b,28,rvds);
  UDFTag(b,0,2,TagVer,pos,512);
  PutMeta(pos,b);
 end;
end;


procedure TBuilder.SortPieces(lo,hi: Integer);
var i,j: Integer; pv: Int64; t: TPiece;
begin
 while lo<hi do
 begin
  pv:=Pieces[(lo+hi)div 2].LBA;
  i:=lo; j:=hi;
  repeat
   while Pieces[i].LBA<pv do inc(i);
   while Pieces[j].LBA>pv do dec(j);
   if i<=j then
   begin
    t:=Pieces[i]; Pieces[i]:=Pieces[j]; Pieces[j]:=t;
    inc(i); dec(j);
   end;
  until i>j;
  if j-lo<hi-i then begin SortPieces(lo,j); lo:=i; end
  else begin SortPieces(i,hi); hi:=j; end;
 end;
end;

{-------------------------------------------------------------------------------
Write the image
-------------------------------------------------------------------------------}
function TBuilder.Write(outfile: String;audio: TFPList;var error: String): Boolean;
var
 F: TFileStream=nil;
 i,j,k,t: Integer;
 p: TPiece;
 buf,raw,b: TODBytes;
 cur,got,n: Int64;
 lba: LongInt; //(a sector: fits, and for loops need it on 32 bit builds)
 tmp: TPiece;
 tracks: TODTracks;
 binname: String;
 node: TODNode;
 wavofs,wavlen,a: Int64;
 G: TFileStream;
 boot: TODBoot;
 cat,img: TODBytes;
 sum: Cardinal;
 mode: Integer;
 secs: Int64;
 procedure OutSector(const s; absl: Int64);
 begin
  if Opt.Raw then
  begin
   FillChar(raw[0],2352,0);
   if RawMode=2 then
   begin
    //Mode 2 form 1: subheader, then data
    raw[18]:=8; raw[22]:=8;
    Move(s,raw[24],2048);
   end
   else Move(s,raw[16],2048);
   ODMakeSector(raw,absl,RawMode);
   F.Write(raw[0],2352);
  end
  else F.Write(s,2048);
 end;
 procedure Tick(cnt: Int64);
 begin
  inc(Done,cnt);
  if Assigned(Progress) and((Done mod 512)<cnt)then Progress(Done,ToDo,Cancel);
 end;
begin
 Result:=False;
 raw:=nil; SetLength(raw,2352);
 buf:=nil; SetLength(buf,64*SecSize);
 //Sort the pieces
 SortPieces(0,High(Pieces));
 //Boot catalog, with the new sectors of the boot images
 if Vol.HasBoot and Opt.ISO and(CatLBA>=0)then
 begin
  cat:=Copy(Vol.BootCat,0,SecSize);
  for i:=0 to Length(Vol.Boots)-1 do
  begin
   boot:=Vol.Boots[i];
   lba:=-1;
   for j:=0 to Files.Count-1 do
    if TItem(Files[j]).Node=boot.Node then
    begin
     if TItem(Files[j]).Keep then lba:=boot.Node.FirstLBA else lba:=TItem(Files[j]).DataLBA;
    end;
   if(lba<0)and(boot.Node<>nil)and(boot.Node.State=nsBoot)then lba:=boot.LBA;
   if lba>=0 then P32(cat,boot.CatOfs,lba);
  end;
  //If the catalog is a file, its data is the new catalog
  k:=-1;
  for i:=0 to High(Pieces) do
   if(Pieces[i].Kind=1)and(Pieces[i].Item.Node=Vol.BootNode)then k:=i;
  if k>=0 then Pieces[k].Kind:=3 //Written from cat
  else
  begin
   //Its own sector: insert it in order
   SetLength(Pieces,Length(Pieces)+1);
   j:=High(Pieces);
   while(j>0)and(Pieces[j-1].LBA>CatLBA)do begin Pieces[j]:=Pieces[j-1]; dec(j); end;
   Pieces[j].LBA:=CatLBA; Pieces[j].Count:=1; Pieces[j].Kind:=3; Pieces[j].Item:=nil;
  end;
 end;
 ToDo:=Total-Base; Done:=0;
 try
  if Opt.Append and not Opt.Raw then
  begin
   //Grow the .iso: write after the end, then the descriptors at the start
   F:=TFileStream.Create(outfile,fmOpenReadWrite or fmShareDenyNone);
   F.Position:=Base*SecSize;
  end
  else if Opt.Append and Opt.Raw then
  begin
   F:=TFileStream.Create(outfile,fmOpenReadWrite or fmShareDenyNone);
   F.Position:=F.Size;
  end
  else F:=TFileStream.Create(outfile,fmCreate);
  binname:=outfile;
  if FinalBin<>'' then binname:=FinalBin;
  cur:=Base;
  i:=0;
  if not Opt.Raw then RawMode:=1;
  while cur<Total do
  begin
   if Cancel then begin error:='Cancelled'; exit; end;
   //Next piece
   while(i<=High(Pieces))and(Pieces[i].LBA+Pieces[i].Count<=cur)do inc(i);
   if(i>High(Pieces))or(Pieces[i].LBA>cur)then
   begin
    //Zeros to the next piece
    if i>High(Pieces) then n:=Total-cur else n:=Pieces[i].LBA-cur;
    //In append mode, before Base nothing is written
    FillChar(buf[0],SecSize,0);
    while n>0 do
    begin
     //Append to an .iso: the descriptors of sector 16 are written later
     OutSector(buf[0],cur);
     inc(cur); dec(n); Tick(1);
    end;
    continue;
   end;
   p:=Pieces[i];
   case p.Kind of
    0: begin
        Meta.Position:=p.Ofs+(cur-p.LBA)*SecSize;
        for lba:=cur to p.LBA+p.Count-1 do
        begin
         Meta.Read(buf[0],SecSize);
         OutSector(buf[0],lba);
         Tick(1);
        end;
       end;
    1: begin
        node:=p.Item.Node;
        a:=(cur-p.LBA)*SecSize;
        //Boot info table (isolinux): where the image and the PVD are
        for lba:=cur to p.LBA+p.Count-1 do
        begin
         FillChar(buf[0],SecSize,0);
         got:=Vol.ReadNode(node,a,SecSize,buf[0]);
         if(a=0)then
          for k:=0 to Length(Vol.Boots)-1 do
           if(Vol.Boots[k].Node=node)and Vol.Boots[k].InfoTable then
           begin
            //Checksum of the image from byte 64 (32 bit words)
            img:=nil; SetLength(img,node.Size+4);
            Vol.ReadNode(node,0,node.Size,img[0]);
            sum:=0;
            j:=64;
            while j+3<node.Size do
            begin
             sum:=sum+(img[j] or(img[j+1] shl 8)or(img[j+2] shl 16)or(Cardinal(img[j+3]) shl 24));
             inc(j,4);
            end;
            b:=Zero(16);
            P32(b,0,PVDLBA); P32(b,4,p.LBA); P32(b,8,node.Size); P32(b,12,sum);
            Move(b[0],buf[8],16);
           end;
         OutSector(buf[0],lba);
         inc(a,SecSize);
         Tick(1);
        end;
       end;
    3: begin
        for lba:=cur to p.LBA+p.Count-1 do
        begin
         OutSector(cat[0],lba);
         Tick(1);
        end;
       end;
   end;
   cur:=p.LBA+p.Count;
   inc(i);
  end;
  //Append to an .iso: the new descriptors at 16, and the UDF ones in place
  if Opt.Append and not Opt.Raw then
  begin
   for i:=0 to High(Pieces) do
    if(Pieces[i].Kind=0)and(Pieces[i].LBA<Base)then
    begin
     Meta.Position:=Pieces[i].Ofs;
     for lba:=0 to Pieces[i].Count-1 do
     begin
      Meta.Read(buf[0],SecSize);
      F.Position:=(Pieces[i].LBA+lba)*SecSize;
      F.Write(buf[0],SecSize);
     end;
    end;
   for i:=0 to High(Pieces) do
    if(Pieces[i].Kind=0)and(Pieces[i].LBA>=Base+16)and(Pieces[i].LBA<Base+32)then
    begin
     Meta.Position:=Pieces[i].Ofs;
     for lba:=0 to Pieces[i].Count-1 do
     begin
      Meta.Read(buf[0],SecSize);
      F.Position:=(Pieces[i].LBA-Base+lba)*SecSize;
      F.Write(buf[0],SecSize);
     end;
    end;
  end;
  //Audio tracks (raw only)
  SetLength(tracks,0);
  if Opt.Raw then
  begin
   SetLength(tracks,1);
   with tracks[0] do
   begin
    Number:=1; Session:=1; Mode:=RawMode; SecSize:=2352; FileName:=binname;
    FileOfs:=0; Start:=0; Length:=Total; PregapFile:=0; Pregap:=0; Postgap:=0;
    Title:=''; Performer:=''; Isrc:=''; Flags:='';
   end;
   if Total=0 then SetLength(tracks,0);
   if audio<>nil then
    for t:=0 to audio.Count-1 do
    begin
     node:=TODNode(audio[t]);
     SetLength(tracks,Length(tracks)+1);
     k:=Length(tracks);
     with tracks[High(tracks)] do
     begin
      Number:=k; Session:=1; Mode:=0; SecSize:=2352; FileName:=binname;
      FileOfs:=F.Position;
      Start:=0; Length:=0; PregapFile:=0; Postgap:=0; Isrc:=''; Flags:='';
      if Number>1 then Pregap:=150 else Pregap:=0;
      Title:=''; Performer:='';
      if(node.Track>=0)and(node.HostFile='')then
      begin
       Title:=Vol.Image.Tracks[node.Track].Title;
       Performer:=Vol.Image.Tracks[node.Track].Performer;
       Isrc:=Vol.Image.Tracks[node.Track].Isrc;
       Flags:=Vol.Image.Tracks[node.Track].Flags;
      end;
     end;
     secs:=0;
     if node.HostFile<>'' then
     begin
      //From a WAV file
      if ODWavData(node.HostFile,wavofs,wavlen) then
      begin
       G:=TFileStream.Create(node.HostFile,fmOpenRead or fmShareDenyNone);
       try
        G.Position:=wavofs;
        while wavlen>0 do
        begin
         n:=Min(wavlen,Int64(Length(buf)));
         n:=G.Read(buf[0],n);
         if n<=0 then break;
         F.Write(buf[0],n);
         dec(wavlen,n);
         inc(secs,n);
        end;
       finally
        G.Free;
       end;
       //Whole sectors
       if(secs mod 2352)<>0 then
       begin
        FillChar(buf[0],2352,0);
        F.Write(buf[0],2352-(secs mod 2352));
        secs:=secs+2352-(secs mod 2352);
       end;
      end;
      secs:=secs div 2352;
     end
     else if node.Track>=0 then
     begin
      a:=0;
      SetLength(b,32*2352);
      while a<Vol.Image.Tracks[node.Track].Length do
      begin
       n:=Vol.Image.ReadAudio(node.Track,a,32,b[0]);
       if n<=0 then break;
       F.Write(b[0],n*2352);
       inc(a,n); inc(secs,n);
      end;
     end;
     tracks[High(tracks)].Length:=secs;
    end;
   //Pregaps are not in the file: work out where each track starts
   lba:=0;
   for t:=0 to High(tracks) do
   begin
    inc(lba,tracks[t].Pregap);
    tracks[t].Start:=lba;
    inc(lba,tracks[t].Length);
   end;
  end;
  FreeAndNil(F);
  //CUE sheet
  if Opt.Raw and not Opt.Append then
   ODWriteCue(ChangeFileExt(outfile,'.cue'),tracks,Opt.VolumeID,'','');
  Result:=True;
 except
  on E: Exception do
  begin
   error:=E.Message;
   if F<>nil then F.Free;
  end;
 end;
end;

{-------------------------------------------------------------------------------
Build an image
-------------------------------------------------------------------------------}
function ODBuild(vol: TODVolume;audio: TFPList;const opt: TODBuildOptions;
                 outfile: String;progress: TODProgress;var error: String): Boolean;
var
 B: TBuilder;
 lba,start: Int64;
 t,k: Integer;
 sa: TODBytes;
 o: TODBuildOptions;
 tracks: TODTracks;
 cue,binfile,target: String;
 same: Boolean;
begin
 Result:=False;
 error:='';
 o:=opt;
 if(not o.ISO)and(o.UDFRev=0)then o.ISO:=True;
 if not o.ISO then begin o.Joliet:=False; o.RockRidge:=False; end;
 if o.Raw then binfile:=ChangeFileExt(outfile,'.bin') else binfile:=outfile;
 //Is the source the same file?
 same:=(vol.Image<>nil)and(vol.Image.ImageName<>'')and
       ((ExpandFileName(binfile)=ExpandFileName(vol.Image.ImageName))
        or((vol.Image.CueName<>'')and(ExpandFileName(ChangeFileExt(outfile,'.cue'))=ExpandFileName(vol.Image.CueName))));
 B:=TBuilder.Create;
 try
  B.Vol:=vol;
  B.Progress:=progress;
  B.RawMode:=1;
  //Append: only onto the same image, of the same kind, that has a file system
  if o.Append then
  begin
   if(not same)or(vol.Image.SectorCount=0)or not(vol.HasISO or(vol.UDFRev<>0))
   or(o.Raw<>vol.Image.IsRaw)then o.Append:=False;
  end;
  if o.Append then
  begin
   if o.Raw then
   begin
    //A new session on a CD: no UDF (as on real CDs), the mode of the last data track
    o.UDFRev:=0;
    k:=vol.Image.FirstDataTrack(vol.Session);
    if vol.Image.Tracks[k].Mode=2 then B.RawMode:=2;
   end
   else
    //UDF only if it was there, with its partition where it was
    if(vol.UDFRev=0)or(vol.UDFPartStart<0)then o.UDFRev:=0;
  end;
  B.Opt:=o;
  B.Collect(vol.Root,nil,0);
  B.MakeNames(B.Top);
  B.UseMeta:=o.UDFRev>=$0250;
  B.UseEFE:=o.UDFRev>=$0250;
  if o.UDFRev>=$0200 then B.TagVer:=3 else B.TagVer:=2;
  //Where the new part starts
  if o.Append then
  begin
   if o.Raw then
   begin
    //New session: after the lead-out and lead-in
    start:=vol.Image.SectorCount;
    if vol.Image.LastSession=1 then inc(start,ODGapFirst) else inc(start,ODGapNext);
    inc(start,ODPregap);
   end
   else start:=((vol.Image.SectorCount+15)div 16)*16;
   B.Base:=start;
  end
  else B.Base:=0;
  //Descriptors: after the system area
  B.Next:=B.Base+16;
  if o.ISO then
  begin
   B.PVDLBA:=B.Alloc(1);
   if vol.HasBoot then B.BootRecLBA:=B.Alloc(1);
   if o.Joliet then B.SVDLBA:=B.Alloc(1);
   B.VDSTLBA:=B.Alloc(1);
  end;
  //UDF recognition sequence (3 sectors)
  if o.UDFRev<>0 then B.Alloc(3);
  if o.UDFRev<>0 then
  begin
   if o.Append then
   begin
    B.PartStart:=vol.UDFPartStart;
    B.Next:=B.Base+32;
   end
   else
   begin
    //Volume descriptors at 32-65, anchor at 256, partition after it
    B.PartStart:=257;
    B.Next:=257;
   end;
  end
  else B.Next:=Max(B.Next,B.Base+32);
  B.Layout;
  //System area
  if o.Append and not o.Raw then
  begin
   //The descriptors being replaced are kept at the start of the new session
   sa:=nil; SetLength(sa,16*SecSize);
   vol.Image.ReadData(16,sa[0],16);
   B.PutMeta(B.Base,sa);
  end
  else if(not o.Append)and(Length(vol.SystemArea)>0)then B.PutMeta(0,vol.SystemArea);
  if o.ISO then B.WriteISO;
  if o.UDFRev<>0 then
  begin
   //Volume recognition sequence after the ISO descriptors
   if o.ISO then lba:=B.VDSTLBA+1 else lba:=B.Base+16;
   sa:=Zero(SecSize); PS(sa,1,5,'BEA01'); sa[6]:=1; B.PutMeta(lba,sa);
   sa:=Zero(SecSize);
   if o.UDFRev<$0200 then PS(sa,1,5,'NSR02') else PS(sa,1,5,'NSR03'); sa[6]:=1;
   B.PutMeta(lba+1,sa);
   sa:=Zero(SecSize); PS(sa,1,5,'TEA01'); sa[6]:=1; B.PutMeta(lba+2,sa);
   B.WriteUDF;
  end;
  if o.Append then
  begin
   //Written onto the image itself: it must be closed meanwhile
   if o.Raw then target:=vol.Image.Tracks[High(vol.Image.Tracks)].FileName
   else target:=vol.Image.ImageName;
   tracks:=Copy(vol.Image.Tracks);
   cue:=vol.Image.CueName;
   vol.Image.Close;
   Result:=B.Write(target,nil,error);
   if Result and o.Raw then
   begin
    //The new session in the CUE sheet
    k:=Length(tracks);
    SetLength(tracks,k+1);
    with tracks[k] do
    begin
     Number:=tracks[k-1].Number+1;
     Session:=tracks[k-1].Session+1;
     Mode:=B.RawMode; SecSize:=2352; FileName:=target;
     FileOfs:=0; Start:=B.Base; Length:=B.Total-B.Base;
     PregapFile:=0; Pregap:=0; Postgap:=0; Title:=''; Performer:=''; Isrc:=''; Flags:='';
    end;
    for t:=0 to k-1 do
     if tracks[t].FileName=target then
      tracks[k].FileOfs:=Max(tracks[k].FileOfs,tracks[t].FileOfs+tracks[t].Length*tracks[t].SecSize);
    if cue='' then cue:=ChangeFileExt(target,'.cue');
    ODWriteCue(cue,tracks,'','','');
   end;
  end
  else if same then
  begin
   //A new image over its source: to a temporary file, then in its place
   B.FinalBin:=binfile;
   Result:=B.Write(binfile+'.tmp',audio,error);
   if Result then
   begin
    vol.Image.Close;
    DeleteFile(binfile);
    Result:=RenameFile(binfile+'.tmp',binfile);
    if o.Raw and FileExists(ChangeFileExt(binfile+'.tmp','.cue')) then
    begin
     DeleteFile(ChangeFileExt(outfile,'.cue'));
     RenameFile(ChangeFileExt(binfile+'.tmp','.cue'),ChangeFileExt(outfile,'.cue'));
    end;
    if not Result then error:='Could not replace the image';
   end;
  end
  else Result:=B.Write(binfile,audio,error);
 finally
  B.Free;
 end;
end;

end.
