unit OpticalFS;

{
File systems of optical discs, for Disc Image Manager:
 ISO 9660 (levels 1-3, multi-extent files), Joliet, Rock Ridge, El Torito,
 UDF 1.02 to 2.60 (physical, sparable, virtual (VAT) and metadata partitions),
 so CD, DVD, Blu-ray and Ultra HD Blu-ray.
What can be found besides the files:
 - the files of earlier sessions (multisession CDs, and DVD+RW or images
   grown like them), hidden by the last one;
 - files deleted from UDF discs (DVD+-RW, BD-RE), still on the disc;
 - sectors with data that belong to no file.

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}

interface

uses Classes, SysUtils, Math, DateUtils, OpticalCore;

type
 TODNodeKind  = (nkFile, nkDir, nkAudio, nkLink);
 TODNodeState = (nsNormal,   //A file of the disc
                 nsSession,  //A file of an earlier session
                 nsDeleted,  //Deleted (UDF)
                 nsOrphan,   //A UDF file entry no directory points to
                 nsUnalloc,  //Sectors with data, of no file
                 nsBoot);    //A boot image (El Torito) not in any directory

 TODExtent = record
  LBA: Int64;  //Absolute sector, or -1 for zeros (sparse)
  Len: Int64;  //Bytes
 end;
 TODExtents = array of TODExtent;

 TODNode = class;

 { TODNode }

 TODNode = class
 public
  Name      : String;      //UTF-8
  Kind      : TODNodeKind;
  State     : TODNodeState;
  Size      : Int64;
  Extents   : TODExtents;  //Where the data is in the source image
  Embedded  : TODBytes;    //Data kept in the UDF file entry
  HasEmbed  : Boolean;
  HostFile  : String;      //New: data from a file of the computer
  HostOfs   : Int64;       //...from this offset (WAV data)
  Mem       : TODBytes;    //New: data in memory
  HasMem    : Boolean;
  Track     : Integer;     //Audio: index of the track
  MTime,
  CTime,
  ATime     : TDateTime;
  Mode      : Cardinal;    //POSIX mode (0 if not known)
  UID,GID   : Cardinal;
  Hidden    : Boolean;     //Hidden (ISO 9660 / UDF)
  LinkTo    : String;      //Symbolic link
  Damaged   : Int64;       //Sectors of it that could not be read
  Session   : Integer;     //For earlier sessions
  Tag       : Integer;     //Used while reading
  Parent    : TODNode;
  Children  : TFPList;
  constructor Create(AName: String;AKind: TODNodeKind;AParent: TODNode);
  destructor Destroy; override;
  function Child(i: Integer): TODNode;
  function Count: Integer;
  function Find(AName: String): TODNode;
  function Path: String;
  function IsNew: Boolean;
  function FirstLBA: Int64;
  procedure Sort;
  procedure Clear;
 end;

 //El Torito boot entry
 TODBoot = record
  Platform  : Byte;
  Media     : Byte;     //0 no emulation, 1-3 floppy, 4 hard disc
  LoadSeg   : Word;
  SysType   : Byte;
  Count     : Word;     //512-byte sectors loaded
  LBA       : Int64;    //Where the image was
  Node      : TODNode;  //Its file
  Bootable  : Boolean;
  InfoTable : Boolean;  //Has a boot info table (isolinux) to patch
  Header    : Boolean;  //Starts a section (platform header)
  IDString  : String;
  CatOfs    : Integer;  //Where its sector number is in the catalog
 end;
 TODBoots = array of TODBoot;

 { TODVolume }

 TODVolume = class
 private
  FImg     : TODImage;
  FUsed    : array of Cardinal;   //Bitmap of sectors used by the file system
  FNameDS  : Integer;             //Path of the ISO tree being read: Joliet?
  //UDF
  FUDFBlock: Integer;
  FParts   : array of record
              Kind     : Integer;   //1 physical, 2 sparable, 3 virtual, 4 metadata
              Number   : Integer;   //Partition number
              Start,Len: Int64;     //Of the partition descriptor
              Map      : array of Int64; //VAT, or metadata blocks -> physical
              Spare    : array of array[0..1] of Int64; //Sparing table
              PacketLen: Integer;
              Under    : Integer;   //Physical partition under it
              MetaFile,
              MetaMirror: Int64;    //Metadata file and its mirror
             end;
  FUDFVisited: TFPList;
  procedure MarkUsed(lba,count: Int64);
  function ReadSec(lba: Int64;var buf;count: Integer=1): Boolean;
  //ISO 9660
  function ScanVDS(base: Int64;var pvd,svd,boot,vdst: Int64;var udf: Boolean): Boolean;
  procedure ReadISOTree(root: TODNode;dirlba,dirlen: Int64;joliet,rr: Boolean;
                        depth: Integer;skip: Integer);
  function ISOName(const r: TODBytes;ofs,len: Integer;joliet: Boolean): String;
  procedure ReadRR(const r: TODBytes;ofs,len: Integer;node: TODNode;
                   var altname: String;var reloc,child: Int64;skip: Integer);
  procedure ReadBoot(bootlba: Int64);
  //UDF
  function HasRRAt(lba: Int64): Boolean;
  function ReadUDF: Boolean;
  function UDFToAbs(part: Integer;block: Int64): Int64;
  function UDFRead(part: Integer;block: Int64;var buf;count: Integer=1): Boolean;
  function UDFTagOK(const b: TODBytes;ident: Integer;loc: Int64): Boolean;
  function UDFReadFE(part: Integer;block: Int64;node: TODNode;var ftype: Integer;
                     var dirdata: TODExtents;var dirpart: Integer): Boolean;
  procedure UDFReadDir(node: TODNode;part: Integer;const ext: TODExtents;
                       depth: Integer;deleted: TODNode);
  function UDFString(const b: TODBytes;ofs,len: Integer): String;
  function UDFTime(const b: TODBytes;ofs: Integer): TDateTime;
  procedure UDFSetup(lvd,lvdlen: Int64;const pds: array of Int64);
 public
  Root      : TODNode;
  Sessions  : TODNode;     //[Earlier sessions] (children: one per session)
  Deleted   : TODNode;     //[Deleted]
  Unalloc   : TODNode;     //[Unallocated data]
  Audio     : TODNode;     //Audio tracks (in Root if the disc is only audio)
  VolumeID,
  SystemID,
  VolSetID,
  PublisherID,
  PreparerID,
  AppID,
  CopyrightID,
  AbstractID,
  BiblioID  : String;
  Created,
  Modified  : TDateTime;
  HasISO,
  HasJoliet,
  HasRR,
  HasBoot   : Boolean;
  UDFRev    : Integer;     //0 if no UDF, otherwise $0102, $0150, $0201, $0250, $0260
  UDFVolume : String;
  ISOLevel  : Integer;
  Boots     : TODBoots;
  BootCatLBA: Int64;
  BootNode  : TODNode;     //The boot catalog
  BootCat   : TODBytes;    //...and what it holds
  UDFPartStart: Int64;     //Start of the UDF partition (physical)
  UDFPhysOnly : Boolean;   //UDF with only a physical partition
  SystemArea: TODBytes;    //Sectors 0-15 (hybrid boot, partition tables)
  Session   : Integer;     //The session that is shown
  SessStart : Int64;
  Labels    : array[0..4] of String; //Names of the folders for what is hidden
  constructor Create(img: TODImage);
  destructor Destroy; override;
  function Read: Boolean;
  //Look in all the sectors no file uses, for earlier sessions, UDF files and data
  function DeepScan(progress: TNotifyEvent=nil): Integer;
  function ReadNode(node: TODNode;ofs: Int64;count: Integer;var buf): Integer;
  procedure CountDamage(node: TODNode);
  function Description: String;
  function UsedSectors: Int64;
  function IsUsed(lba: Int64): Boolean;
  property Image: TODImage read FImg;
 end;

var
 ODScanPos, ODScanTotal: Int64; //Progress of DeepScan
 ODScanCancel: Boolean;

function ODCompareNames(a,b: Pointer): Integer;
function UCS2ToUTF8(const b: TODBytes;ofs,len: Integer): String;

implementation

//True if the text is UTF-8 with some character beyond ASCII
function ODIsUTF8(const t: String): Boolean;
var i,n: Integer; c: Byte; multi: Boolean=False;
begin
 Result:=False;
 i:=1;
 while i<=Length(t) do
 begin
  c:=Ord(t[i]);
  if c<$80 then n:=0
  else if(c and $E0)=$C0 then n:=1
  else if(c and $F0)=$E0 then n:=2
  else if(c and $F8)=$F0 then n:=3
  else exit;
  if i+n>Length(t) then exit;
  while n>0 do
  begin
   inc(i);
   if(Ord(t[i]) and $C0)<>$80 then exit;
   multi:=True;
   dec(n);
  end;
  inc(i);
 end;
 Result:=multi;
end;

function ODCompareNames(a,b: Pointer): Integer;
begin
 Result:=CompareText(TODNode(a).Name,TODNode(b).Name);
 if Result=0 then Result:=CompareStr(TODNode(a).Name,TODNode(b).Name);
end;

function UCS2ToUTF8(const b: TODBytes;ofs,len: Integer): String;
var
 u: UnicodeString;
 i: Integer;
begin
 u:='';
 SetLength(u,len div 2);
 for i:=1 to len div 2 do
  u[i]:=WideChar((b[ofs+(i-1)*2] shl 8) or b[ofs+(i-1)*2+1]);
 Result:=UTF8Encode(u);
end;

{ TODNode }

constructor TODNode.Create(AName: String;AKind: TODNodeKind;AParent: TODNode);
begin
 inherited Create;
 Name:=AName; Kind:=AKind; Parent:=AParent;
 Children:=TFPList.Create;
 Track:=-1;
 MTime:=0; CTime:=0; ATime:=0;
 if AParent<>nil then AParent.Children.Add(Self);
end;

destructor TODNode.Destroy;
begin
 Clear;
 Children.Free;
 inherited Destroy;
end;

procedure TODNode.Clear;
var i: Integer;
begin
 for i:=0 to Children.Count-1 do TODNode(Children[i]).Free;
 Children.Clear;
end;

function TODNode.Child(i: Integer): TODNode;
begin
 Result:=TODNode(Children[i]);
end;

function TODNode.Count: Integer;
begin
 Result:=Children.Count;
end;

function TODNode.Find(AName: String): TODNode;
var i: Integer;
begin
 Result:=nil;
 for i:=0 to Children.Count-1 do
  if TODNode(Children[i]).Name=AName then exit(TODNode(Children[i]));
 for i:=0 to Children.Count-1 do
  if UpperCase(TODNode(Children[i]).Name)=UpperCase(AName) then exit(TODNode(Children[i]));
end;

function TODNode.Path: String;
var n: TODNode;
begin
 Result:=Name;
 n:=Parent;
 while(n<>nil)and(n.Parent<>nil)do
 begin
  Result:=n.Name+'/'+Result;
  n:=n.Parent;
 end;
end;

function TODNode.IsNew: Boolean;
begin
 Result:=HasMem or(HostFile<>'');
end;

function TODNode.FirstLBA: Int64;
begin
 if Length(Extents)>0 then Result:=Extents[0].LBA else Result:=-1;
end;

procedure TODNode.Sort;
begin
 Children.Sort(@ODCompareNames);
end;

{ TODVolume }

procedure MarkState(node: TODNode;st: TODNodeState);
var i: Integer;
begin
 node.State:=st;
 for i:=0 to node.Count-1 do MarkState(node.Child(i),st);
end;

constructor TODVolume.Create(img: TODImage);
begin
 inherited Create;
 FImg:=img;
 Root:=TODNode.Create('',nkDir,nil);
 Labels[0]:='[Earlier sessions]';
 Labels[1]:='[Deleted]';
 Labels[2]:='[Unallocated data]';
 Labels[3]:='[Audio tracks]';
 Labels[4]:='Session';
 FUDFVisited:=TFPList.Create;
end;

destructor TODVolume.Destroy;
begin
 Root.Free;
 if Sessions<>nil then Sessions.Free;
 if Deleted<>nil then Deleted.Free;
 if Unalloc<>nil then Unalloc.Free;
 if(Audio<>nil)and(Audio.Parent=nil)then Audio.Free;
 FUDFVisited.Free;
 inherited Destroy;
end;

procedure TODVolume.MarkUsed(lba,count: Int64);
var i: LongInt;
begin
 if(lba<0)or(count<=0)then exit;
 if lba+count>Int64(Length(FUsed))*32 then exit;
 for i:=lba to lba+count-1 do
  FUsed[i shr 5]:=FUsed[i shr 5] or (Cardinal(1) shl (i and 31));
end;

function TODVolume.IsUsed(lba: Int64): Boolean;
begin
 Result:=(lba>=0)and(lba<Int64(Length(FUsed))*32)
         and((FUsed[lba shr 5] and(Cardinal(1) shl(lba and 31)))<>0);
end;

function TODVolume.UsedSectors: Int64;
var i: Integer; c: Cardinal;
begin
 Result:=0;
 for i:=0 to Length(FUsed)-1 do
 begin
  c:=FUsed[i];
  while c<>0 do begin inc(Result,c and 1); c:=c shr 1; end;
 end;
end;

function TODVolume.ReadSec(lba: Int64;var buf;count: Integer=1): Boolean;
begin
 Result:=FImg.ReadData(lba,buf,count);
end;

{-------------------------------------------------------------------------------
Does the root directory at lba have Rock Ridge entries?
-------------------------------------------------------------------------------}
function TODVolume.HasRRAt(lba: Int64): Boolean;
var v: TODBytes; o,l,nl: Integer;
begin
 Result:=False;
 v:=nil; SetLength(v,2048);
 if not ReadSec(lba,v[0]) then exit;
 //The "." entry: SUSP "SP", then RR entries
 l:=v[0];
 if l<34 then exit;
 nl:=v[32];
 o:=33+nl+((nl+1) mod 2);
 while o+4<=l do
 begin
  if(Chr(v[o])+Chr(v[o+1])='SP')or(Chr(v[o])+Chr(v[o+1])='RR')
  or(Chr(v[o])+Chr(v[o+1])='PX')then exit(True);
  if v[o+2]=0 then break;
  inc(o,v[o+2]);
 end;
end;

{-------------------------------------------------------------------------------
Read the disc
-------------------------------------------------------------------------------}
function TODVolume.Read: Boolean;
var
 pvd,svd,boot,vdst: Int64;
 udf,useJ,useRR: Boolean;
 b: TODBytes;
 t,s: Integer;
 rootlba,rootlen: Int64;
 n: TODNode;
 tmp: String;
 rl,ch: Int64;
 sroot: TODNode;
 procedure ReadPVDInfo(lba: Int64);
 var v: TODBytes;
  function S(o,l: Integer): String;
  begin Result:=Trim(Copy(PChar(@v[o]),1,l)); SetLength(Result,Min(Length(Result),l)); Result:=Trim(Result); end;
  function D(o: Integer): TDateTime;
  var y,m,dd,h,mi,se: Integer;
  begin
   y:=StrToIntDef(Chr(v[o])+Chr(v[o+1])+Chr(v[o+2])+Chr(v[o+3]),0);
   m:=StrToIntDef(Chr(v[o+4])+Chr(v[o+5]),0); dd:=StrToIntDef(Chr(v[o+6])+Chr(v[o+7]),0);
   h:=StrToIntDef(Chr(v[o+8])+Chr(v[o+9]),0); mi:=StrToIntDef(Chr(v[o+10])+Chr(v[o+11]),0);
   se:=StrToIntDef(Chr(v[o+12])+Chr(v[o+13]),0);
   if not TryEncodeDateTime(y,m,dd,h,mi,se,0,Result) then Result:=0;
  end;
 begin
  v:=nil; SetLength(v,2049);
  ReadSec(lba,v[0]); v[2048]:=0;
  SystemID:=Trim(StringReplace(Copy(PChar(@v[8]),1,32),#0,'',[rfReplaceAll]));
  SystemID:=Trim(Copy(SystemID,1,32));
  VolumeID:=Trim(Copy(StringReplace(Copy(PChar(@v[40]),1,32),#0,' ',[rfReplaceAll]),1,32));
  VolSetID:=S(190,128); PublisherID:=S(318,128); PreparerID:=S(446,128);
  AppID:=S(574,128); CopyrightID:=S(702,37); AbstractID:=S(739,37); BiblioID:=S(776,37);
  Created:=D(813); Modified:=D(830);
 end;
 function JolietLabel(lba: Int64): String;
 var v: TODBytes;
 begin
  v:=nil; SetLength(v,2048);
  ReadSec(lba,v[0]);
  Result:=Trim(UCS2ToUTF8(v,40,32));
 end;
begin
 Result:=False;
 Root.Clear;
 SetLength(Boots,0);
 HasISO:=False; HasJoliet:=False; HasRR:=False; HasBoot:=False; UDFRev:=0;
 //Bitmap of the sectors used
 SetLength(FUsed,0);
 SetLength(FUsed,(FImg.SectorCount+31) div 32+1);
 //Audio tracks
 for t:=0 to Length(FImg.Tracks)-1 do
  if FImg.Tracks[t].Mode=0 then
  begin
   if Audio=nil then Audio:=TODNode.Create(Labels[3],nkDir,nil);
   tmp:=Format('Track %.2d',[FImg.Tracks[t].Number]);
   if FImg.Tracks[t].Title<>'' then tmp:=tmp+' - '+FImg.Tracks[t].Title;
   n:=TODNode.Create(tmp+'.wav',nkAudio,Audio);
   n.Track:=t;
   n.Size:=FImg.Tracks[t].Length*2352+44;
  end;
 //The data of the last session
 Session:=FImg.LastSession;
 while(Session>0)and(FImg.FirstDataTrack(Session)<0)do dec(Session);
 if Session=0 then
 begin
  //Only audio
  if Audio<>nil then
  begin
   while Audio.Count>0 do
   begin
    n:=Audio.Child(0);
    Audio.Children.Delete(0);
    n.Parent:=Root;
    Root.Children.Add(n);
   end;
   FreeAndNil(Audio);
   Result:=True;
  end;
  exit;
 end;
 SessStart:=FImg.Tracks[FImg.FirstDataTrack(Session)].Start;
 b:=nil; SetLength(b,2048);
 //System area (16 sectors)
 SetLength(SystemArea,16*2048);
 ReadSec(SessStart,SystemArea[0],16);
 MarkUsed(SessStart,16);
 pvd:=-1; svd:=-1; boot:=-1; vdst:=-1;
 udf:=False;
 ScanVDS(SessStart,pvd,svd,boot,vdst,udf);
 if pvd>=0 then
 begin
  HasISO:=True;
  ReadPVDInfo(pvd);
  HasJoliet:=svd>=0;
  ReadSec(pvd,b[0]);
  rootlba:=b[156+2] or(b[156+3] shl 8)or(b[156+4] shl 16)or(Int64(b[156+5]) shl 24);
  rootlen:=b[156+10] or(b[156+11] shl 8)or(b[156+12] shl 16)or(Int64(b[156+13]) shl 24);
  HasRR:=HasRRAt(rootlba);
  if HasJoliet and(VolumeID='')then VolumeID:=JolietLabel(svd);
 end;
 //Rock Ridge first (links, permissions), then UDF (Unicode names, as on
 //DVD-Video and Blu-ray), Joliet, ISO 9660. UDF is read even when it is not
 //shown, for its deleted files and the sectors it uses.
 if udf then
 begin
  if HasRR then
  begin
   sroot:=Root;
   Root:=TODNode.Create('',nkDir,nil);
   if ReadUDF then
    if UDFVolume<>'' then if VolumeID='' then VolumeID:=UDFVolume;
   Root.Free;
   Root:=sroot;
  end
  else if ReadUDF then
  begin
   Result:=True;
   if UDFVolume<>'' then
    if(VolumeID='')or(not HasISO)then VolumeID:=UDFVolume;
  end;
 end;
 if(not Result)and HasISO then
 begin
  useRR:=HasRR;
  useJ:=HasJoliet and not useRR;
  if useJ then
  begin
   ReadSec(svd,b[0]);
   rootlba:=b[156+2] or(b[156+3] shl 8)or(b[156+4] shl 16)or(Int64(b[156+5]) shl 24);
   rootlen:=b[156+10] or(b[156+11] shl 8)or(b[156+12] shl 16)or(Int64(b[156+13]) shl 24);
  end;
  FUDFVisited.Clear;
  ReadISOTree(Root,rootlba,rootlen,useJ,useRR,0,0);
  Result:=True;
 end
 else if HasISO and not HasRR then
 begin
  //Mark the ISO 9660 tree as used too (it shares the files with UDF)
  sroot:=TODNode.Create('',nkDir,nil);
  FUDFVisited.Clear;
  ReadISOTree(sroot,rootlba,rootlen,False,False,0,0);
  if HasJoliet then
  begin
   ReadSec(svd,b[0]);
   rl:=b[156+2] or(b[156+3] shl 8)or(b[156+4] shl 16)or(Int64(b[156+5]) shl 24);
   ch:=b[156+10] or(b[156+11] shl 8)or(b[156+12] shl 16)or(Int64(b[156+13]) shl 24);
   sroot.Clear;
   FUDFVisited.Clear;
   ReadISOTree(sroot,rl,ch,True,False,0,0);
  end;
  sroot.Free;
 end;
 if boot>=0 then ReadBoot(boot);
 //Audio tracks of a mixed disc go in their own folder
 if Audio<>nil then
 begin
  Audio.Parent:=Root;
  Root.Children.Add(Audio);
 end;
 //Earlier sessions of a multisession CD
 for s:=1 to Session-1 do
  if FImg.FirstDataTrack(s)>=0 then
  begin
   t:=FImg.FirstDataTrack(s);
   pvd:=-1; svd:=-1; boot:=-1; vdst:=-1; udf:=False;
   if ScanVDS(FImg.Tracks[t].Start,pvd,svd,boot,vdst,udf) and(pvd>=0)then
   begin
    if Sessions=nil then Sessions:=TODNode.Create(Labels[0],nkDir,nil);
    sroot:=TODNode.Create(Labels[4]+' '+IntToStr(s),nkDir,Sessions);
    sroot.State:=nsSession; sroot.Session:=s;
    ReadSec(pvd,b[0]);
    rootlba:=b[156+2] or(b[156+3] shl 8)or(b[156+4] shl 16)or(Int64(b[156+5]) shl 24);
    rootlen:=b[156+10] or(b[156+11] shl 8)or(b[156+12] shl 16)or(Int64(b[156+13]) shl 24);
    useRR:=HasRRAt(rootlba);
    if(svd>=0)and not useRR then
    begin
     ReadSec(svd,b[0]);
     rootlba:=b[156+2] or(b[156+3] shl 8)or(b[156+4] shl 16)or(Int64(b[156+5]) shl 24);
     rootlen:=b[156+10] or(b[156+11] shl 8)or(b[156+12] shl 16)or(Int64(b[156+13]) shl 24);
    end;
    FUDFVisited.Clear;
    ReadISOTree(sroot,rootlba,rootlen,(svd>=0)and not useRR,useRR,0,0);
    MarkState(sroot,nsSession);
   end;
  end;
 //Audio tracks: their sectors are used
 for t:=0 to Length(FImg.Tracks)-1 do
  if FImg.Tracks[t].Mode=0 then MarkUsed(FImg.Tracks[t].Start,FImg.Tracks[t].Length);
 CountDamage(Root);
end;

{-------------------------------------------------------------------------------
The volume descriptors from a session start: ISO 9660, Joliet, El Torito, and
the UDF recognition sequence
-------------------------------------------------------------------------------}
function TODVolume.ScanVDS(base: Int64;var pvd,svd,boot,vdst: Int64;var udf: Boolean): Boolean;
var
 b: TODBytes;
 lba: Int64;
 id: String;
 n: Integer;
begin
 Result:=False;
 b:=nil; SetLength(b,2048);
 lba:=base+16;
 for n:=0 to 63 do
 begin
  if not ReadSec(lba,b[0]) then break;
  id:=Chr(b[1])+Chr(b[2])+Chr(b[3])+Chr(b[4])+Chr(b[5]);
  if id='CD001' then
  begin
   MarkUsed(lba,1);
   Result:=True;
   case b[0] of
    0: if Copy(PChar(@b[7]),1,23)='EL TORITO SPECIFICATION' then
        boot:=b[$47] or(b[$48] shl 8)or(b[$49] shl 16)or(Int64(b[$4A]) shl 24);
    1: if pvd<0 then pvd:=lba;
    2: if(svd<0)and(b[88]=$25)and(b[89]=$2F)and(b[90] in[$40,$43,$45])then svd:=lba;
    255: vdst:=lba;
   end;
  end
  else if(id='BEA01')or(id='NSR02')or(id='NSR03')or(id='TEA01')
       or(id='BOOT2')or(id='CDW02')then
  begin
   MarkUsed(lba,1);
   if(id='NSR02')or(id='NSR03')then udf:=True;
   Result:=True;
   if id='TEA01' then break;
  end
  else break; //The sequence has ended
  inc(lba);
 end;
end;

function DirTime(const r: TODBytes;o: Integer): TDateTime;
begin
 if not TryEncodeDateTime(1900+r[o],Max(1,r[o+1]),Max(1,r[o+2]),r[o+3] mod 24,
                          r[o+4] mod 60,r[o+5] mod 60,0,Result) then Result:=0;
end;

function TODVolume.ISOName(const r: TODBytes;ofs,len: Integer;joliet: Boolean): String;
var i: Integer;
begin
 if joliet then Result:=UCS2ToUTF8(r,ofs,len)
 else
 begin
  Result:='';
  SetLength(Result,len);
  for i:=1 to len do Result[i]:=Chr(r[ofs+i-1]);
 end;
 //Version number
 i:=LastDelimiter(';',Result);
 if i>0 then Result:=Copy(Result,1,i-1);
 //An empty extension
 if(Length(Result)>1)and(Result[Length(Result)]='.')then SetLength(Result,Length(Result)-1);
end;

{-------------------------------------------------------------------------------
Rock Ridge entries of a directory record (and of continuation areas)
-------------------------------------------------------------------------------}
procedure TODVolume.ReadRR(const r: TODBytes;ofs,len: Integer;node: TODNode;
                           var altname: String;var reloc,child: Int64;skip: Integer);
var
 o,l,f,i,p,cl: Integer;
 sig: String;
 ce: TODBytes;
 celba,ceofs,celen: Int64;
 comp: String;
 function L32(at: Integer): Int64;
 begin Result:=r[at] or(r[at+1] shl 8)or(r[at+2] shl 16)or(Int64(r[at+3]) shl 24); end;
 function TFTime(at: Integer;long: Boolean): TDateTime;
 var y,m,d,h,mi,s: Integer;
 begin
  Result:=0;
  if long then
  begin
   y:=StrToIntDef(Chr(r[at])+Chr(r[at+1])+Chr(r[at+2])+Chr(r[at+3]),0);
   m:=StrToIntDef(Chr(r[at+4])+Chr(r[at+5]),1); d:=StrToIntDef(Chr(r[at+6])+Chr(r[at+7]),1);
   h:=StrToIntDef(Chr(r[at+8])+Chr(r[at+9]),0); mi:=StrToIntDef(Chr(r[at+10])+Chr(r[at+11]),0);
   s:=StrToIntDef(Chr(r[at+12])+Chr(r[at+13]),0);
   if not TryEncodeDateTime(y,m,d,h,mi,s,0,Result) then Result:=0;
  end
  else Result:=DirTime(r,at);
 end;
begin
 o:=ofs+skip;
 celba:=-1; ceofs:=0; celen:=0;
 while o+4<=ofs+len do
 begin
  sig:=Chr(r[o])+Chr(r[o+1]);
  l:=r[o+2];
  if(l<4)or(o+l>ofs+len)then break;
  if sig='NM' then
  begin
   f:=r[o+4];
   if(f and 6)=0 then
    for i:=o+5 to o+l-1 do altname:=altname+Chr(r[i]);
  end
  else if sig='PX' then
  begin
   if node<>nil then
   begin
    node.Mode:=L32(o+4);
    if l>=36 then begin node.UID:=L32(o+20); node.GID:=L32(o+28); end;
   end;
  end
  else if sig='TF' then
  begin
   if node<>nil then
   begin
    f:=r[o+4];
    p:=o+5;
    if(f and 1)<>0 then begin node.CTime:=TFTime(p,(f and $80)<>0); inc(p,IfThen((f and $80)<>0,17,7)); end;
    if(f and 2)<>0 then begin node.MTime:=TFTime(p,(f and $80)<>0); inc(p,IfThen((f and $80)<>0,17,7)); end;
    if(f and 4)<>0 then begin node.ATime:=TFTime(p,(f and $80)<>0); inc(p,IfThen((f and $80)<>0,17,7)); end;
   end;
  end
  else if sig='SL' then
  begin
   if node<>nil then
   begin
    p:=o+5;
    while p+2<=o+l do
    begin
     f:=r[p]; cl:=r[p+1];
     comp:='';
     if(f and 2)<>0 then comp:='.'
     else if(f and 4)<>0 then comp:='..'
     else if(f and 8)<>0 then comp:=''
     else for i:=p+2 to Min(p+1+cl,o+l-1) do comp:=comp+Chr(r[i]);
     if(f and 8)<>0 then node.LinkTo:='/'
     else
     begin
      if(node.LinkTo<>'')and(node.LinkTo[Length(node.LinkTo)]<>'/')then node.LinkTo:=node.LinkTo+'/';
      node.LinkTo:=node.LinkTo+comp;
     end;
     inc(p,2+cl);
    end;
    node.Kind:=nkLink;
   end;
  end
  else if sig='CL' then child:=L32(o+4)
  else if sig='RE' then reloc:=1
  else if sig='CE' then
  begin
   celba:=L32(o+4); ceofs:=L32(o+12); celen:=L32(o+20);
  end
  else if sig='ST' then break;
  inc(o,l);
 end;
 //Continuation area
 if(celba>0)and(celen>0)and(celen<=2048*4)then
 begin
  ce:=nil; SetLength(ce,((ceofs+celen+2047)div 2048)*2048);
  if ReadSec(SessStart*0+celba,ce[0],Length(ce) div 2048) then
  begin
   MarkUsed(celba,Length(ce) div 2048);
   ReadRR(ce,ceofs,celen,node,altname,reloc,child,0);
  end;
 end;
end;

{-------------------------------------------------------------------------------
A directory of ISO 9660 (or Joliet), and its subdirectories
-------------------------------------------------------------------------------}
procedure TODVolume.ReadISOTree(root: TODNode;dirlba,dirlen: Int64;joliet,rr: Boolean;
                                depth: Integer;skip: Integer);
var
 d: TODBytes;
 p,l,nl,su: Integer;
 flags: Byte;
 name,alt: String;
 lba,len,reloc,child: Int64;
 n,last: TODNode;
 susp: Integer;
 extents: array of record lba,len: Int64; end;
 i: Integer;
 function L32(at: Integer): Int64;
 begin Result:=d[at] or(d[at+1] shl 8)or(d[at+2] shl 16)or(Int64(d[at+3]) shl 24); end;
begin
 if(depth>64)or(dirlen<=0)or(dirlen>64*1024*1024)then exit;
 if FUDFVisited.IndexOf(Pointer(PtrInt(dirlba)))>=0 then exit;
 FUDFVisited.Add(Pointer(PtrInt(dirlba)));
 d:=nil; SetLength(d,((dirlen+2047)div 2048)*2048);
 if not ReadSec(dirlba,d[0],Length(d) div 2048) then ;
 MarkUsed(dirlba,Length(d) div 2048);
 susp:=skip;
 p:=0;
 last:=nil;
 extents:=nil;
 while p<dirlen do
 begin
  l:=d[p];
  if l=0 then
  begin
   //To the next sector
   p:=((p div 2048)+1)*2048;
   continue;
  end;
  if(l<34)or(p+l>Length(d))then break;
  flags:=d[p+25];
  nl:=d[p+32];
  lba:=L32(p+2);
  len:=L32(p+10);
  //"." and ".."
  if(nl=1)and(d[p+33] in[0,1])then
  begin
   //The SP entry in "." says how much to skip in the others
   if rr and(d[p+33]=0)and(depth=0)then
   begin
    su:=33+nl+((nl+1)mod 2);
    if(p+su+7<=p+l)and(Chr(d[p+su])+Chr(d[p+su+1])='SP')then susp:=d[p+su+6];
   end;
   inc(p,l);
   continue;
  end;
  name:=ISOName(d,p+33,nl,joliet);
  alt:=''; reloc:=0; child:=0;
  n:=TODNode.Create(name,nkFile,nil);
  n.MTime:=DirTime(d,p+18);
  n.Hidden:=(flags and 1)<>0;
  if rr then
  begin
   su:=33+nl+((nl+1)mod 2);
   if su<l then ReadRR(d,p+su,l-su,n,alt,reloc,child,susp);
   if alt<>'' then n.Name:=alt;
   if n.MTime=0 then n.MTime:=DirTime(d,p+18);
  end;
  if reloc<>0 then begin n.Free; inc(p,l); continue; end; //Relocated: shown where it belongs
  if child<>0 then
  begin
   //A relocated directory: read it from where it is
   n.Kind:=nkDir;
   n.Parent:=root; root.Children.Add(n);
   lba:=child;
   d[0]:=d[0]; //(nothing)
   //Its length is in its "." entry
   len:=0;
   begin
    SetLength(extents,0);
   end;
   ReadISOTree(n,lba,2048,joliet,rr,depth+1,susp);
   inc(p,l);
   continue;
  end;
  if(flags and 2)<>0 then
  begin
   n.Kind:=nkDir;
   n.Parent:=root; root.Children.Add(n);
   ReadISOTree(n,lba,len,joliet,rr,depth+1,susp);
   last:=nil;
  end
  else
  begin
   //Multi-extent: the same file goes on in the next record
   if(last<>nil)and(last.Name=n.Name)and((last.Mode=0)or True)
   and(Length(last.Extents)>0)and(last.Tag=1)then
   begin
    SetLength(last.Extents,Length(last.Extents)+1);
    last.Extents[High(last.Extents)].LBA:=lba;
    last.Extents[High(last.Extents)].Len:=len;
    inc(last.Size,len);
    MarkUsed(lba,(len+2047)div 2048);
    if(flags and $80)=0 then last.Tag:=0;
    n.Free;
    inc(p,l);
    continue;
   end;
   if n.Kind<>nkLink then n.Kind:=nkFile;
   n.Size:=len;
   SetLength(n.Extents,1);
   n.Extents[0].LBA:=lba; n.Extents[0].Len:=len;
   if len=0 then n.Extents[0].LBA:=-1;
   MarkUsed(lba,(len+2047)div 2048);
   if(flags and $80)<>0 then n.Tag:=1 else n.Tag:=0;
   if(flags and 4)<>0 then n.Hidden:=True; //Associated file
   n.Parent:=root; root.Children.Add(n);
   last:=n;
  end;
  inc(p,l);
 end;
 root.Sort;
 //(Tag is only used while reading)
 for i:=0 to root.Count-1 do root.Child(i).Tag:=0;
end;

{-------------------------------------------------------------------------------
El Torito boot catalog
-------------------------------------------------------------------------------}
procedure TODVolume.ReadBoot(bootlba: Int64);
var
 c,img: TODBytes;
 p,i,k: Integer;
 e: TODBoot;
 n: TODNode;
 size: Int64;
 function FindByLBA(node: TODNode;lba: Int64): TODNode;
 var j: Integer;
 begin
  Result:=nil;
  for j:=0 to node.Count-1 do
  begin
   if(node.Child(j).Kind=nkFile)and(node.Child(j).FirstLBA=lba)then exit(node.Child(j));
   if node.Child(j).Kind=nkDir then
   begin
    Result:=FindByLBA(node.Child(j),lba);
    if Result<>nil then exit;
   end;
  end;
 end;
begin
 c:=nil; SetLength(c,2048);
 if not ReadSec(bootlba,c[0]) then exit;
 if(c[0]<>1)or(c[$1E]<>$55)or(c[$1F]<>$AA)then exit;
 HasBoot:=True;
 BootCatLBA:=bootlba;
 BootCat:=Copy(c,0,2048);
 MarkUsed(bootlba,1);
 BootNode:=FindByLBA(Root,bootlba);
 p:=0;
 i:=0;
 while p<2048-32 do
 begin
  if i=0 then
  begin
   //Validation entry: platform
   e.Platform:=c[1];
   inc(p,32); inc(i);
   continue;
  end;
  if(c[p]=$88)or(c[p]=$00)and(i=1)then
  begin
   if c[p]=0 then begin inc(p,32); inc(i); continue; end;
  end;
  if(c[p] in[$88,$00])and(i>=1)and((c[p]=$88)or(c[p+1]<>0)or(c[p+8]<>0))then
  begin
   e.Bootable:=c[p]=$88;
   e.Media:=c[p+1] and $0F;
   e.LoadSeg:=c[p+2] or(c[p+3] shl 8);
   e.SysType:=c[p+4];
   e.Count:=c[p+6] or(c[p+7] shl 8);
   e.LBA:=c[p+8] or(c[p+9] shl 8)or(c[p+10] shl 16)or(Int64(c[p+11]) shl 24);
   e.Header:=False;
   e.IDString:='';
   e.CatOfs:=p+8;
   e.Node:=FindByLBA(Root,e.LBA);
   if e.Node=nil then
   begin
    //Not a file: a hidden boot image
    case e.Media of
     1: size:=1228800;
     2: size:=1474560;
     3: size:=2949120;
    else size:=Int64(e.Count)*512;
    end;
    if size=0 then size:=2048;
    n:=TODNode.Create(Format('[BOOT-%d.img]',[Length(Boots)]),nkFile,nil);
    n.State:=nsBoot; n.Hidden:=True;
    n.Size:=size;
    SetLength(n.Extents,1); n.Extents[0].LBA:=e.LBA; n.Extents[0].Len:=size;
    MarkUsed(e.LBA,(size+2047)div 2048);
    e.Node:=n;
   end;
   //A boot info table (isolinux, GRUB): bytes 8-23 say where it is
   e.InfoTable:=False;
   if e.Media=0 then
   begin
    img:=nil; SetLength(img,2048);
    if ReadSec(e.LBA,img[0]) then
     e.InfoTable:=((img[8] or(img[9] shl 8)or(img[10] shl 16)or(img[11] shl 24))=16)
                and((img[12] or(img[13] shl 8)or(img[14] shl 16)or(Int64(img[15]) shl 24))=e.LBA);
   end;
   SetLength(Boots,Length(Boots)+1);
   Boots[High(Boots)]:=e;
  end
  else if c[p] in[$90,$91] then
  begin
   //Section header: platform for the entries after it
   e.Platform:=c[p+1];
   k:=0;
  end
  else if(c[p]=0)and(i>1)then break;
  inc(p,32); inc(i);
 end;
end;

{-------------------------------------------------------------------------------
UDF
-------------------------------------------------------------------------------}
function TODVolume.UDFTagOK(const b: TODBytes;ident: Integer;loc: Int64): Boolean;
var s,i: Integer;
begin
 Result:=False;
 if Length(b)<16 then exit;
 s:=0;
 for i:=0 to 15 do if i<>4 then inc(s,b[i]);
 if(s and $FF)<>b[4] then exit;
 if(ident>=0)and((b[0] or(b[1] shl 8))<>ident)then exit;
 if(loc>=0)and((b[12] or(b[13] shl 8)or(b[14] shl 16)or(Int64(b[15]) shl 24))<>(loc and $FFFFFFFF))then exit;
 Result:=True;
end;

function TODVolume.UDFString(const b: TODBytes;ofs,len: Integer): String;
var i: Integer; u: UnicodeString;
begin
 Result:='';
 if len<=0 then exit;
 case b[ofs] of
  8: begin
      //8-bit: Latin-1, but some programs put UTF-8 there
      for i:=ofs+1 to ofs+len-1 do Result:=Result+Chr(b[i]);
      if not ODIsUTF8(Result) then
      begin
       u:='';
       for i:=ofs+1 to ofs+len-1 do u:=u+WideChar(b[i]);
       Result:=UTF8Encode(u);
      end;
     end;
  16:
   begin
    u:='';
    i:=ofs+1;
    while i+1<ofs+len do
    begin
     u:=u+WideChar((b[i] shl 8)or b[i+1]);
     inc(i,2);
    end;
    Result:=UTF8Encode(u);
   end;
 end;
end;

function TODVolume.UDFTime(const b: TODBytes;ofs: Integer): TDateTime;
begin
 if not TryEncodeDateTime(b[ofs+2] or(b[ofs+3] shl 8),Max(1,b[ofs+4]),Max(1,b[ofs+5]),
                          b[ofs+6] mod 24,b[ofs+7] mod 60,b[ofs+8] mod 60,
                          Min(999,b[ofs+9]*10),Result) then Result:=0;
end;

function TODVolume.UDFToAbs(part: Integer;block: Int64): Int64;
var p,i: Integer; pkt: Int64;
begin
 Result:=-1;
 if(part<0)or(part>=Length(FParts))then exit;
 case FParts[part].Kind of
  1: Result:=FParts[part].Start+block;
  2: begin
      Result:=FParts[part].Start+block;
      //Packets that have been moved to the spare area
      if FParts[part].PacketLen>0 then
      begin
       pkt:=(block div FParts[part].PacketLen)*FParts[part].PacketLen;
       for i:=0 to Length(FParts[part].Spare)-1 do
        if FParts[part].Spare[i][0]=pkt then
         exit(FParts[part].Spare[i][1]+(block-pkt));
      end;
     end;
  3,4:
     begin
      if(block<0)or(block>=Length(FParts[part].Map))then exit;
      p:=FParts[part].Under;
      if FParts[part].Map[block]<0 then exit;
      Result:=UDFToAbs(p,FParts[part].Map[block]);
     end;
 end;
end;

function TODVolume.UDFRead(part: Integer;block: Int64;var buf;count: Integer=1): Boolean;
var i: Integer; a: Int64; pb: PByte;
begin
 Result:=True;
 pb:=@buf;
 for i:=0 to count-1 do
 begin
  a:=UDFToAbs(part,block+i);
  if a<0 then begin FillChar(pb[i*2048],2048,0); Result:=False; continue; end;
  if not ReadSec(a,pb[i*2048]) then Result:=False;
  MarkUsed(a,1);
 end;
end;

//Partition maps, from the logical volume descriptor and the partition descriptors
procedure TODVolume.UDFSetup(lvd,lvdlen: Int64;const pds: array of Int64);
var
 b,pd,t: TODBytes;
 nmaps,i,j,o,ml,mtype,pnum: Integer;
 id: String;
 loc,size: Int64;
 blk: LongInt;
 n: TODNode;
 ft,dp: Integer;
 de: TODExtents;
 function L32(const x: TODBytes;at: Integer): Int64;
 begin Result:=x[at] or(x[at+1] shl 8)or(x[at+2] shl 16)or(Int64(x[at+3]) shl 24); end;
 function L16(const x: TODBytes;at: Integer): Integer;
 begin Result:=x[at] or(x[at+1] shl 8); end;
 function PDStart(num: Integer;var len: Int64): Int64;
 var k: Integer;
 begin
  Result:=-1;
  for k:=0 to High(pds) do
  begin
   ReadSec(pds[k],pd[0]);
   if L16(pd,22)=num then begin len:=L32(pd,192); exit(L32(pd,188)); end;
  end;
 end;
begin
 b:=nil; pd:=nil; t:=nil;
 SetLength(b,2048*((lvdlen+2047)div 2048)); SetLength(pd,2048);
 ReadSec(lvd,b[0],Length(b) div 2048);
 nmaps:=L32(b,268);
 SetLength(FParts,nmaps);
 o:=440;
 for i:=0 to nmaps-1 do
 begin
  mtype:=b[o]; ml:=b[o+1];
  FParts[i].Kind:=1; FParts[i].Under:=-1;
  SetLength(FParts[i].Map,0); SetLength(FParts[i].Spare,0); FParts[i].PacketLen:=0;
  if mtype=1 then
  begin
   pnum:=L16(b,o+4);
   FParts[i].Number:=pnum;
   FParts[i].Start:=PDStart(pnum,FParts[i].Len);
  end
  else if mtype=2 then
  begin
   id:=Copy(PChar(@b[o+5]),1,23);
   pnum:=L16(b,o+38);
   FParts[i].Number:=pnum;
   FParts[i].Start:=PDStart(pnum,FParts[i].Len);
   if Pos('Sparable',id)>0 then
   begin
    FParts[i].Kind:=2;
    FParts[i].PacketLen:=L16(b,o+40);
    //First sparing table
    if b[o+42]>0 then
    begin
     loc:=L32(b,o+48);
     SetLength(t,2048*8);
     if ReadSec(loc,t[0],8) and(Copy(PChar(@t[17]),1,19)='*UDF Sparing Table')then
     begin
      MarkUsed(loc,8);
      for j:=0 to L16(t,56)-1 do
       if 64+j*8+8<=Length(t) then
        if L32(t,64+j*8)<$FFFFFFF0 then
        begin
         SetLength(FParts[i].Spare,Length(FParts[i].Spare)+1);
         FParts[i].Spare[High(FParts[i].Spare)][0]:=L32(t,64+j*8);
         FParts[i].Spare[High(FParts[i].Spare)][1]:=L32(t,64+j*8+4);
        end;
     end;
    end;
   end
   else if Pos('Virtual',id)>0 then FParts[i].Kind:=3
   else if Pos('Metadata',id)>0 then
   begin
    FParts[i].Kind:=4;
    FParts[i].MetaFile:=L32(b,o+40); //Metadata file location (in the physical partition)
    FParts[i].MetaMirror:=L32(b,o+44);//Mirror
   end;
  end;
  inc(o,ml);
 end;
 //Virtual and metadata partitions sit on a physical one
 for i:=0 to nmaps-1 do
  if FParts[i].Kind in[3,4] then
   for j:=0 to nmaps-1 do
    if(FParts[j].Kind in[1,2])and(FParts[j].Number=FParts[i].Number)then FParts[i].Under:=j;
 //Metadata partition: its blocks are the extents of the metadata file
 for i:=0 to nmaps-1 do
  if(FParts[i].Kind=4)and(FParts[i].Under>=0)then
  begin
   n:=TODNode.Create('',nkFile,nil);
   ft:=0;
   de:=nil;
   if not UDFReadFE(FParts[i].Under,FParts[i].MetaFile,n,ft,de,dp) then
    UDFReadFE(FParts[i].Under,FParts[i].MetaMirror,n,ft,de,dp);
   size:=0;
   for j:=0 to Length(n.Extents)-1 do inc(size,(n.Extents[j].Len+2047)div 2048);
   SetLength(FParts[i].Map,size);
   size:=0;
   for j:=0 to Length(n.Extents)-1 do
    for blk:=0 to (n.Extents[j].Len+2047)div 2048-1 do
    begin
     //The extents of the metadata FE are absolute here: back to the partition
     if n.Extents[j].LBA<0 then FParts[i].Map[size]:=-1
     else FParts[i].Map[size]:=n.Extents[j].LBA+blk-FParts[FParts[i].Under].Start;
     inc(size);
    end;
   n.Free;
  end;
 //Virtual partition: the VAT is the last file entry written
 for i:=0 to nmaps-1 do
  if(FParts[i].Kind=3)and(FParts[i].Under>=0)then
  begin
   SetLength(t,2048);
   loc:=FImg.SectorCount-1;
   while loc>Max(0,FImg.SectorCount-300) do
   begin
    if ReadSec(loc,t[0]) and UDFTagOK(t,-1,-1) and((L16(t,0)=261)or(L16(t,0)=266))
    and(t[16+11] in[0,248])then
    begin
     n:=TODNode.Create('',nkFile,nil);
     ft:=0; de:=nil;
     //Absolute: read it as physical
     if UDFReadFE(FParts[i].Under,loc-FParts[FParts[i].Under].Start,n,ft,de,dp) then
     begin
      SetLength(t,n.Size);
      ReadNode(n,0,n.Size,t[0]);
      if ft=248 then
      begin
       //VAT 2.00: header, then the entries
       j:=L16(t,0);
       SetLength(FParts[i].Map,(n.Size-j) div 4);
       for blk:=0 to Length(FParts[i].Map)-1 do FParts[i].Map[blk]:=L32(t,j+blk*4);
      end
      else
      begin
       //VAT 1.50: the entries, then a regid and the previous VAT
       SetLength(FParts[i].Map,(n.Size-36) div 4);
       for blk:=0 to Length(FParts[i].Map)-1 do FParts[i].Map[blk]:=L32(t,blk*4);
      end;
      for blk:=0 to Length(FParts[i].Map)-1 do
       if FParts[i].Map[blk]=$FFFFFFFF then FParts[i].Map[blk]:=-1;
      n.Free;
      break;
     end;
     n.Free;
     SetLength(t,2048);
    end;
    dec(loc);
   end;
  end;
end;

//A file entry: what it is, and where its data is
function TODVolume.UDFReadFE(part: Integer;block: Int64;node: TODNode;var ftype: Integer;
                             var dirdata: TODExtents;var dirpart: Integer): Boolean;
var
 b: TODBytes;
 tag,flags,adtype,lea,lad,base,o,ext: Integer;
 len,pos,a: Int64;
 elen: Cardinal;
 pref: Integer;
 more: Boolean;
 cont: Int64;
 contpart,guard: Integer;
 function L32(at: Integer): Int64;
 begin Result:=b[at] or(b[at+1] shl 8)or(b[at+2] shl 16)or(Int64(b[at+3]) shl 24); end;
 function L64(at: Integer): Int64;
 begin Result:=L32(at) or (L32(at+4) shl 32); end;
 function L16(at: Integer): Integer;
 begin Result:=b[at] or(b[at+1] shl 8); end;
 procedure AddExt(apart: Integer;ablock,alen: Int64;atype: Integer);
 var x: Int64; k: Integer; ab,run: Int64;
 begin
  if alen<=0 then exit;
  if atype=3 then exit;
  if atype in[1,2] then
  begin
   //Allocated but not recorded, or not allocated: zeros
   SetLength(node.Extents,Length(node.Extents)+1);
   node.Extents[High(node.Extents)].LBA:=-1;
   node.Extents[High(node.Extents)].Len:=alen;
   exit;
  end;
  //One extent for every run of sectors that are next to each other
  x:=0;
  while x<alen do
  begin
   ab:=UDFToAbs(apart,ablock+x div 2048);
   run:=Min(Int64(2048),alen-x);
   k:=1;
   while(x+run<alen)and(UDFToAbs(apart,ablock+(x+run)div 2048)=ab+k)and(k<16384)do
   begin
    inc(run,Min(Int64(2048),alen-x-run));
    inc(k);
   end;
   SetLength(node.Extents,Length(node.Extents)+1);
   node.Extents[High(node.Extents)].LBA:=ab;
   node.Extents[High(node.Extents)].Len:=run;
   if ab>=0 then MarkUsed(ab,(run+2047)div 2048);
   inc(x,run);
  end;
 end;
begin
 Result:=False;
 b:=nil; SetLength(b,2048);
 if not UDFRead(part,block,b[0]) then exit;
 tag:=L16(0);
 if not((tag=261)or(tag=266))then exit;
 if not UDFTagOK(b,tag,-1) then exit;
 ftype:=b[16+11];
 flags:=L16(16+18);
 adtype:=flags and 7;
 node.UID:=L32(36); node.GID:=L32(40);
 if node.UID=$FFFFFFFF then node.UID:=0;
 if node.GID=$FFFFFFFF then node.GID:=0;
 //UDF permissions (other, group, owner: x w r chattr delete) to POSIX
 a:=L32(44);
 node.Mode:=(a and 7)or(((a shr 5)and 7)shl 3)or(((a shr 10)and 7)shl 6);
 case b[16+11] of
  4 : node.Mode:=node.Mode or $4000;
  12: node.Mode:=node.Mode or $A000;
 else node.Mode:=node.Mode or $8000;
 end;
 node.Hidden:=False;
 node.Size:=L64(56);
 if tag=261 then
 begin
  node.ATime:=UDFTime(b,72); node.MTime:=UDFTime(b,84);
  lea:=L32(168); lad:=L32(172); base:=176;
 end
 else
 begin
  node.ATime:=UDFTime(b,80); node.MTime:=UDFTime(b,92); node.CTime:=UDFTime(b,104);
  lea:=L32(208); lad:=L32(212); base:=216;
 end;
 SetLength(node.Extents,0);
 node.HasEmbed:=False;
 if base+lea+lad>2048 then exit;
 o:=base+lea;
 if adtype=3 then
 begin
  //Data in the entry itself
  SetLength(node.Embedded,lad);
  if lad>0 then Move(b[o],node.Embedded[0],lad);
  node.HasEmbed:=True;
 end
 else
 begin
  guard:=0;
  repeat
   more:=False;
   ext:=o;
   while ext<o+lad do
   begin
    case adtype of
     0: begin //short_ad
         elen:=L32(ext); pos:=L32(ext+4); pref:=part; inc(ext,8);
        end;
     1: begin //long_ad
         elen:=L32(ext); pos:=L32(ext+4); pref:=L16(ext+8); inc(ext,16);
        end;
     2: begin //ext_ad
         elen:=L32(ext); pos:=L32(ext+12); pref:=L16(ext+16); inc(ext,20);
        end;
    else exit;
    end;
    len:=elen and $3FFFFFFF;
    if len=0 then break;
    if(elen shr 30)=3 then
    begin
     //The descriptors go on in another sector (allocation extent descriptor)
     cont:=pos; contpart:=pref;
     if not UDFRead(contpart,cont,b[0]) then break;
     if L16(0)<>258 then break;
     lad:=L32(20); o:=24;
     more:=True;
     break;
    end;
    AddExt(pref,pos,len,elen shr 30);
   end;
   inc(guard);
  until(not more)or(guard>10000);
 end;
 //Directories: where their data is (to read the FIDs)
 dirdata:=node.Extents;
 dirpart:=part;
 a:=UDFToAbs(part,block);
 if a>=0 then MarkUsed(a,1);
 Result:=True;
end;

procedure TODVolume.UDFReadDir(node: TODNode;part: Integer;const ext: TODExtents;
                               depth: Integer;deleted: TODNode);
var
 d: TODBytes;
 total,p: Int64;
 i,lfi,liu,ch,tag,ft,dp,pref: Integer;
 blk: Int64;
 name: String;
 n,dn: TODNode;
 de: TODExtents;
 function L32(at: Int64): Int64;
 begin Result:=d[at] or(d[at+1] shl 8)or(d[at+2] shl 16)or(Int64(d[at+3]) shl 24); end;
 function L16(at: Int64): Integer;
 begin Result:=d[at] or(d[at+1] shl 8); end;
begin
 if depth>64 then exit;
 //All of the directory in memory
 total:=0;
 if node.HasEmbed then total:=Length(node.Embedded)
 else for i:=0 to Length(ext)-1 do inc(total,ext[i].Len);
 if(total<=0)or(total>256*1024*1024)then exit;
 d:=nil; SetLength(d,total+2048);
 if node.HasEmbed then Move(node.Embedded[0],d[0],total)
 else ReadNode(node,0,total,d[0]);
 p:=0;
 while p+38<=total do
 begin
  tag:=L16(p);
  if tag<>257 then
  begin
   //Padding to the next sector?
   p:=((p div 2048)+1)*2048;
   continue;
  end;
  ch:=d[p+18];
  lfi:=d[p+19];
  blk:=L32(p+24);
  pref:=L16(p+28);
  liu:=L16(p+36);
  name:=UDFString(d,p+38+liu,lfi);
  if(ch and 8)=0 then //Not the parent
  begin
   if(ch and 4)<>0 then
   begin
    //Deleted: kept if its file entry is still there
    if deleted<>nil then
    begin
     n:=TODNode.Create(name,nkFile,nil);
     de:=nil;
     if(lfi>0)and(blk<>0)and UDFReadFE(pref,blk,n,ft,de,dp) then
     begin
      if name='' then n.Name:='#'+IntToStr(blk);
      n.State:=nsDeleted;
      if ft=4 then n.Kind:=nkDir;
      //Under the path it had
      dn:=deleted;
      n.Parent:=dn; dn.Children.Add(n);
      if n.Kind=nkDir then
      begin
       n.Kind:=nkDir;
       UDFReadDir(n,dp,de,depth+1,nil);
       for i:=0 to n.Count-1 do n.Child(i).State:=nsDeleted;
      end;
     end
     else n.Free;
    end;
   end
   else if FUDFVisited.IndexOf(Pointer(PtrInt(UDFToAbs(pref,blk))))<0 then
   begin
    FUDFVisited.Add(Pointer(PtrInt(UDFToAbs(pref,blk))));
    n:=TODNode.Create(name,nkFile,node);
    de:=nil;
    if UDFReadFE(pref,blk,n,ft,de,dp) then
    begin
     n.Hidden:=(ch and 1)<>0;
     case ft of
      4: begin
          n.Kind:=nkDir;
          UDFReadDir(n,dp,de,depth+1,deleted);
         end;
      12: begin
           n.Kind:=nkLink;
          end;
     end;
    end
    else
    begin
     //Its entry cannot be read
     n.Damaged:=1;
    end;
   end;
  end;
  p:=p+((38+liu+lfi+3)div 4)*4;
 end;
 node.Sort;
end;

function TODVolume.ReadUDF: Boolean;
var
 b: TODBytes;
 avdp,vds,vdslen,lba,lvd,lvdlen: Int64;
 pds: array of Int64;
 tag,i,fsdpart,rootpart,ft,dp: Integer;
 fsd,rootblk: Int64;
 cands: array[0..3] of Int64;
 de: TODExtents;
 delnode: TODNode;
 function L32(at: Integer): Int64;
 begin Result:=b[at] or(b[at+1] shl 8)or(b[at+2] shl 16)or(Int64(b[at+3]) shl 24); end;
 function L16(at: Integer): Integer;
 begin Result:=b[at] or(b[at+1] shl 8); end;
begin
 Result:=False;
 b:=nil; SetLength(b,2048);
 //Anchor: at 256, or at the end
 cands[0]:=SessStart+256; cands[1]:=FImg.SectorCount-1;
 cands[2]:=FImg.SectorCount-257; cands[3]:=SessStart+512;
 avdp:=-1;
 for i:=0 to 3 do
  if(cands[i]>0)and ReadSec(cands[i],b[0]) and UDFTagOK(b,2,-1) then
  begin avdp:=cands[i]; break; end;
 if avdp<0 then exit;
 MarkUsed(avdp,1);
 if(FImg.SectorCount-1>avdp)then
 begin
  //The other anchor, at the end
  if ReadSec(FImg.SectorCount-1,b[0]) and UDFTagOK(b,2,-1) then MarkUsed(FImg.SectorCount-1,1);
  if ReadSec(FImg.SectorCount-257,b[0]) and UDFTagOK(b,2,-1) then MarkUsed(FImg.SectorCount-257,1);
  ReadSec(avdp,b[0]);
 end;
 vdslen:=L32(16); vds:=L32(20);
 //The reserve sequence is used too
 MarkUsed(L32(28),Max(1,L32(24) div 2048));
 //Volume descriptor sequence
 lvd:=-1; lvdlen:=0;
 pds:=nil;
 lba:=vds;
 i:=0;
 while(i<Max(16,vdslen div 2048))and(i<256)do
 begin
  if not ReadSec(lba,b[0]) then break;
  if not UDFTagOK(b,-1,-1) then break;
  MarkUsed(lba,1);
  tag:=L16(0);
  case tag of
   1: begin
       UDFVolume:=Trim(UDFString(b,24,b[24+31]));
      end;
   5: begin SetLength(pds,Length(pds)+1); pds[High(pds)]:=lba; end;
   6: begin
       lvd:=lba; lvdlen:=440+L32(264);
       FUDFBlock:=L32(212);
       //Domain identifier: the revision of UDF
       UDFRev:=L16(216+24);
       if Trim(UDFString(b,84,b[84+127]))<>'' then UDFVolume:=Trim(UDFString(b,84,b[84+127]));
      end;
   7: MarkUsed(L32(16+4+4),0);
   8: break; //Terminator
  end;
  if tag=6 then inc(lba,(lvdlen+2047)div 2048) else inc(lba);
  inc(i);
 end;
 if(lvd<0)or(Length(pds)=0)or(FUDFBlock<>2048)then exit;
 UDFPartStart:=-1;
 if UDFRev=0 then UDFRev:=$0102;
 //Integrity sequence
 ReadSec(lvd,b[0]);
 MarkUsed(L32(436),Max(1,L32(432) div 2048));
 UDFSetup(lvd,lvdlen,pds);
 UDFPhysOnly:=True;
 for i:=0 to Length(FParts)-1 do
 begin
  if(FParts[i].Kind=1)and(UDFPartStart<0)then UDFPartStart:=FParts[i].Start;
  if FParts[i].Kind<>1 then UDFPhysOnly:=False;
 end;
 //File set descriptor
 ReadSec(lvd,b[0]);
 fsd:=L32(248+4); fsdpart:=L16(248+8);
 SetLength(b,2048);
 if not UDFRead(fsdpart,fsd,b[0]) then exit;
 if L16(0)<>256 then exit;
 rootblk:=L32(400+4); rootpart:=L16(400+8);
 Root.Clear;
 FUDFVisited.Clear;
 de:=nil;
 if not UDFReadFE(rootpart,rootblk,Root,ft,de,dp) then exit;
 Root.Kind:=nkDir; Root.Name:='';
 if Deleted=nil then Deleted:=TODNode.Create(Labels[1],nkDir,nil);
 delnode:=Deleted;
 UDFReadDir(Root,dp,de,0,delnode);
 if Deleted.Count=0 then FreeAndNil(Deleted);
 Result:=True;
end;

{-------------------------------------------------------------------------------
Read data of a node
-------------------------------------------------------------------------------}
function TODVolume.ReadNode(node: TODNode;ofs: Int64;count: Integer;var buf): Integer;
var
 pb: PByte;
 e: Integer;
 epos,inext,take,secofs: Int64;
 s: array[0..2047] of Byte;
 F: TFileStream;
 h: TODBytes;
 a: array of Byte;
 first: Int64;
 n,got: Integer;
begin
 Result:=0;
 pb:=@buf;
 if ofs>=node.Size then exit;
 count:=Min(Int64(count),node.Size-ofs);
 if count<=0 then exit;
 //New data
 if node.HasMem then
 begin
  Move(node.Mem[ofs],buf,count);
  exit(count);
 end;
 if node.HostFile<>'' then
 begin
  try
   F:=TFileStream.Create(node.HostFile,fmOpenRead or fmShareDenyNone);
   try
    F.Position:=node.HostOfs+ofs;
    Result:=F.Read(buf,count);
   finally
    F.Free;
   end;
  except
   Result:=0;
  end;
  exit;
 end;
 if node.HasEmbed then
 begin
  n:=Min(count,Length(node.Embedded)-ofs);
  if n>0 then Move(node.Embedded[ofs],buf,n);
  if n<count then FillChar(pb[Max(0,n)],count-Max(0,n),0);
  exit(count);
 end;
 //Audio: WAV header, then the samples
 if node.Kind=nkAudio then
 begin
  h:=ODWavHeader(node.Size-44);
  while(count>0)and(ofs<44)do
  begin
   pb[0]:=h[ofs]; inc(pb); inc(ofs); dec(count); inc(Result);
  end;
  a:=nil;
  while count>0 do
  begin
   first:=(ofs-44) div 2352;
   secofs:=(ofs-44) mod 2352;
   n:=Min(64,(count+secofs+2351)div 2352);
   SetLength(a,n*2352);
   got:=FImg.ReadAudio(node.Track,first,n,a[0]);
   if got<=0 then break;
   take:=Min(Int64(count),Int64(got)*2352-secofs);
   Move(a[secofs],pb[0],take);
   inc(pb,take); inc(ofs,take); dec(count,take); inc(Result,take);
  end;
  exit;
 end;
 //From the extents
 epos:=0;
 for e:=0 to Length(node.Extents)-1 do
 begin
  inext:=epos+node.Extents[e].Len;
  while(count>0)and(ofs>=epos)and(ofs<inext)do
  begin
   if node.Extents[e].LBA<0 then
   begin
    take:=Min(Int64(count),inext-ofs);
    FillChar(pb[0],take,0);
   end
   else
   begin
    secofs:=(ofs-epos) mod 2048;
    if(secofs=0)and(count>=2048)and(inext-ofs>=2048)then
    begin
     //Whole sectors straight into the buffer
     n:=Min(count div 2048,(inext-ofs)div 2048);
     n:=Min(n,1024);
     FImg.ReadData(node.Extents[e].LBA+(ofs-epos)div 2048,pb[0],n);
     take:=Int64(n)*2048;
    end
    else
    begin
     FImg.ReadData(node.Extents[e].LBA+(ofs-epos)div 2048,s[0],1);
     take:=Min(Min(Int64(count),2048-secofs),inext-ofs);
     Move(s[secofs],pb[0],take);
    end;
   end;
   inc(pb,take); inc(ofs,take); dec(count,take); inc(Result,take);
  end;
  epos:=inext;
  if count<=0 then break;
 end;
end;

//Bad sectors (from the map file) in the files
procedure TODVolume.CountDamage(node: TODNode);
var i,e: Integer; s: LongInt;
begin
 if FImg.BadCount=0 then exit;
 for i:=0 to node.Count-1 do
 begin
  if node.Child(i).Kind=nkDir then CountDamage(node.Child(i))
  else
   for e:=0 to Length(node.Child(i).Extents)-1 do
    if node.Child(i).Extents[e].LBA>=0 then
     for s:=0 to (node.Child(i).Extents[e].Len+2047)div 2048-1 do
      if FImg.IsBad(node.Child(i).Extents[e].LBA+s) then inc(node.Child(i).Damaged);
 end;
end;

function TODVolume.Description: String;
 function Rev(r: Integer): String;
 begin Result:=Format('%x.%.2x',[r shr 8,r and $FF]); end;
begin
 Result:='';
 if HasISO then Result:='ISO 9660';
 if HasJoliet then Result:=Result+' + Joliet';
 if HasRR then Result:=Result+' + Rock Ridge';
 if UDFRev<>0 then
 begin
  if Result<>'' then Result:=Result+' + ';
  Result:=Result+'UDF '+Rev(UDFRev);
 end;
 if HasBoot then Result:=Result+' + El Torito';
 if(Result='')and(Root.Count>0)then Result:='CD-DA';
end;

{-------------------------------------------------------------------------------
Look through the sectors no file uses:
 - volume descriptors of earlier sessions (ISO 9660);
 - UDF file entries no directory points to;
 - runs of sectors that are not empty.
Returns how many things were found.
-------------------------------------------------------------------------------}
function TODVolume.DeepScan(progress: TNotifyEvent=nil): Integer;
 //An old entry of a file that is still there?
 function AllUsed(x: TODNode): Boolean;
 var e: Integer; q: LongInt;
 begin
  Result:=Length(x.Extents)>0;
  for e:=0 to Length(x.Extents)-1 do
   if x.Extents[e].LBA>=0 then
    for q:=0 to (x.Extents[e].Len+2047)div 2048-1 do
     if not IsUsed(x.Extents[e].LBA+q) then exit(False);
 end;
var
 total,runstart: Int64;
 lba: LongInt;
 b,v: TODBytes;
 i,k,s: Integer;
 id: String;
 empty: Boolean;
 sn,n: TODNode;
 rootlba,rootlen: Int64;
 ft,dp: Integer;
 de: TODExtents;
 found: Integer=0;
 pvds: array of Int64;
 data: array of Cardinal; //Sectors not used and not empty
 roots: TFPList;
 procedure EndRun(upto: Int64);
 var r: TODNode;
 begin
  if runstart<0 then exit;
  if Unalloc=nil then Unalloc:=TODNode.Create(Labels[2],nkDir,nil);
  r:=TODNode.Create(Format('sectors_%d-%d.bin',[runstart,upto-1]),nkFile,Unalloc);
  r.State:=nsUnalloc;
  r.Size:=(upto-runstart)*2048;
  SetLength(r.Extents,1); r.Extents[0].LBA:=runstart; r.Extents[0].Len:=r.Size;
  runstart:=-1;
  inc(found);
 end;
 function L32(const x: TODBytes;at: Integer): Int64;
 begin Result:=x[at] or(x[at+1] shl 8)or(x[at+2] shl 16)or(Int64(x[at+3]) shl 24); end;
 procedure MarkPathTables(const x: TODBytes);
 var sz: Int64;
 begin
  sz:=(L32(x,132)+2047)div 2048;
  if L32(x,140)>0 then MarkUsed(L32(x,140),sz);
  if L32(x,144)>0 then MarkUsed(L32(x,144),sz);
  if(x[148] shl 24 or x[149] shl 16 or x[150] shl 8 or x[151])>0 then
   MarkUsed(Int64(x[148]) shl 24 or x[149] shl 16 or x[150] shl 8 or x[151],sz);
 end;
begin
 Result:=0;
 ODScanCancel:=False;
 if Unalloc<>nil then FreeAndNil(Unalloc);
 total:=FImg.SectorCount;
 ODScanTotal:=total*2;
 b:=nil; SetLength(b,2048);
 v:=nil; SetLength(v,2048);
 pvds:=nil;
 data:=nil; SetLength(data,(total+31)div 32+1);
 //The root of what is already shown: copies of its descriptors are not new
 roots:=TFPList.Create;
 if HasISO then
 begin
  i:=0;
  while i<64 do
  begin
   if not FImg.ReadData(SessStart+16+i,b[0],1) then break;
   if(Chr(b[1])+Chr(b[2])+Chr(b[3])+Chr(b[4])+Chr(b[5])<>'CD001')then break;
   if b[0] in[1,2] then
   begin
    roots.Add(Pointer(PtrInt(L32(b,158))));
    MarkPathTables(b);
   end;
   if b[0]=255 then break;
   inc(i);
  end;
 end;
 //First: what is there
 lba:=0;
 while lba<total do
 begin
  ODScanPos:=lba;
  if Assigned(progress) and((lba mod 4096)=0) then progress(Self);
  if ODScanCancel then break;
  if IsUsed(lba) then begin inc(lba); continue; end;
  k:=FImg.TrackOf(lba);
  if(k<0)or(FImg.Tracks[k].Mode=0)then begin inc(lba); continue; end;
  FImg.ReadData(lba,b[0],1);
  id:=Chr(b[1])+Chr(b[2])+Chr(b[3])+Chr(b[4])+Chr(b[5]);
  if(id='CD001')and(b[0]=1)and(lba>16)then
  begin
   //An earlier session (or an older copy of the descriptors)
   if roots.IndexOf(Pointer(PtrInt(L32(b,158))))<0 then
   begin
    roots.Add(Pointer(PtrInt(L32(b,158))));
    SetLength(pvds,Length(pvds)+1);
    pvds[High(pvds)]:=lba;
   end;
   MarkPathTables(b);
   MarkUsed(lba,1);
  end
  else if(id='CD001')then MarkUsed(lba,1)
  else if UDFTagOK(b,-1,-1) and(((b[0] or(b[1] shl 8))=261)or((b[0] or(b[1] shl 8))=266))then
  begin
   //A UDF file entry: is it of a file nobody points to?
   if Length(FParts)>0 then
   begin
    n:=TODNode.Create('',nkFile,nil);
    de:=nil;
    for s:=0 to Length(FParts)-1 do
     if(FParts[s].Kind in[1,2])and(lba>=FParts[s].Start)and(lba<FParts[s].Start+FParts[s].Len)
     and(L32(b,12)=lba-FParts[s].Start)then
     begin
      if UDFReadFE(s,lba-FParts[s].Start,n,ft,de,dp) and(ft=5) and not AllUsed(n) then
      begin
       if Deleted=nil then Deleted:=TODNode.Create(Labels[1],nkDir,nil);
       n.Name:=Format('entry_%d.bin',[lba]);
       n.State:=nsOrphan;
       n.Parent:=Deleted; Deleted.Children.Add(n);
       inc(found);
       n:=nil;
      end;
      break;
     end;
    if n<>nil then n.Free;
   end;
  end;
  empty:=True;
  for i:=0 to 2047 do if b[i]<>0 then begin empty:=False; break; end;
  if not empty then data[lba shr 5]:=data[lba shr 5] or(Cardinal(1) shl(lba and 31));
  inc(lba);
 end;
 //The earlier sessions found (their files are then used)
 for i:=0 to Length(pvds)-1 do
 begin
  FImg.ReadData(pvds[i],b[0],1);
  rootlba:=L32(b,156+2); rootlen:=L32(b,156+10);
  if(rootlba<=0)or(rootlba>=total)then continue;
  //A Joliet one beside it?
  k:=0;
  while k<8 do
  begin
   if not FImg.ReadData(pvds[i]+1+k,v[0],1) then break;
   if Chr(v[1])+Chr(v[2])+Chr(v[3])+Chr(v[4])+Chr(v[5])<>'CD001' then break;
   MarkUsed(pvds[i]+1+k,1);
   if(v[0]=2)and(v[88]=$25)and(v[89]=$2F)then
   begin
    rootlba:=L32(v,156+2); rootlen:=L32(v,156+10);
    MarkPathTables(v);
    break;
   end;
   if v[0]=255 then break;
   inc(k);
  end;
  if Sessions=nil then Sessions:=TODNode.Create(Labels[0],nkDir,nil);
  sn:=TODNode.Create(Format('%s %d (%d)',[Labels[4],Sessions.Count+1,pvds[i]-16]),nkDir,Sessions);
  sn.State:=nsSession; sn.Session:=Sessions.Count;
  FUDFVisited.Clear;
  if HasRRAt(L32(b,156+2)) then
   ReadISOTree(sn,L32(b,156+2),L32(b,156+10),False,True,0,0)
  else
   ReadISOTree(sn,rootlba,rootlen,(v[0]=2)and(v[88]=$25),False,0,0);
  MarkState(sn,nsSession);
  inc(found);
 end;
 roots.Free;
 //Then: the data no file has
 runstart:=-1;
 for lba:=0 to total-1 do
 begin
  if(lba mod 65536)=0 then
  begin
   ODScanPos:=total+lba;
   if Assigned(progress) then progress(Self);
   if ODScanCancel then break;
  end;
  if((data[lba shr 5] and(Cardinal(1) shl(lba and 31)))<>0)and not IsUsed(lba) then
  begin
   if runstart<0 then runstart:=lba;
  end
  else EndRun(lba);
 end;
 EndRun(total);
 ODScanPos:=ODScanTotal;
 Result:=found;
end;

end.
