unit OpticalDrive;

{
Reading CD, DVD and Blu-ray drives into images, for Disc Image Manager.
 - Linux: SCSI commands through SG_IO (/dev/sr0...).
 - Windows: SCSI pass-through (\\.\D:).
 - macOS: the raw device (/dev/rdiskN), opened with the user's authorisation
   (authopen) when needed; CD sectors with DKIOCCDREAD, the TOC from the
   I/O Registry.
Images: .iso (2048-byte sectors; CD, DVD, Blu-ray) or .bin/.cue (raw 2352-byte
CD sectors, audio tracks too, several sessions).
Read errors are handled as ddrescue does: first everything that reads well
(skipping ahead after errors), then the areas skipped, then sector by sector,
then retries at low speed. Raw CD sectors are checked with their EDC and
corrected with their ECC. The state of every sector is kept in a map file
(ddrescue's format, image.map), so a reading can be stopped and resumed later,
and DIM can show which files are damaged.
Discs protected against copying (CSS, AACS) are not decrypted.

Copyright (C) 2026 for this fork.
Released under the GNU General Public License v3 (as Disc Image Manager).
}

{$mode objfpc}{$H+}
{$IFDEF ODCHECKWIN}{$DEFINE ODWIN}{$ENDIF}
{$IFDEF WINDOWS}{$DEFINE ODWIN}{$ENDIF}
{$IFDEF ODCHECKMAC}{$DEFINE ODMAC}{$ENDIF}
{$IFDEF DARWIN}{$DEFINE ODMAC}{$ENDIF}
{$IFNDEF ODWIN}{$IFNDEF ODMAC}{$IFDEF LINUX}{$DEFINE ODLINUX}{$ENDIF}{$ENDIF}{$ENDIF}

interface

uses Classes, SysUtils, Math, DateUtils, OpticalCore
     {$IFDEF UNIX},BaseUnix,Unix{$ENDIF}
     {$IFDEF ODMAC},Sockets,Process,base64{$ENDIF};

type
 TODSense = record
  Key,ASC,ASCQ: Byte;
  OK          : Boolean; //Command done
  Transport   : Boolean; //Could not even be sent
 end;

 TODTOCEntry = record
  Session,Track: Integer;
  Data         : Boolean;
  Start        : Int64;  //LBA
 end;

 { TODDrive }

 TODDrive = class
 protected
  FLastError: String;
  FMode2    : array of Boolean; //Tracks in mode 2 (for macOS reads)
 public
  Device,
  Vendor,
  Model    : String;
  IsCD     : Boolean;
  Profile  : Integer;   //Current MMC profile
  TOC      : array of TODTOCEntry;
  LeadOut  : array of Int64; //Per session
  Capacity : Int64;     //Sectors
  Protection: String;   //Copy protection found (CSS, CPRM, AACS), if any
  constructor Create(dev: String); virtual;
  destructor Destroy; override;
  function Open: Boolean; virtual; abstract;
  procedure Close; virtual; abstract;
  //SCSI command (not on macOS)
  function Cmd(const cdb: array of Byte;var buf;len: Integer;dirin: Boolean;
               var sense: TODSense;timeout: Integer=30): Boolean; virtual;
  //count sectors of 2048 bytes of user data
  function ReadData(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean; virtual;
  //count raw sectors of 2352 bytes (CD only)
  function ReadRaw(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean; virtual;
  function ReadInfo: Boolean; virtual;
  procedure SetSpeed(kbs: Integer); virtual;
  function Description: String;
  function MediaName: String;
  property LastError: String read FLastError;
 end;

 TODDriveClass = class of TODDrive;

 { TODDriveSim: a drive made of an image, with errors where they are wanted (tests) }

 TODDriveSim = class(TODDrive)
 private
  FImg: TODImage;
  FTries: TStringList; //Flaky sectors: LBA=tries left
 public
  Bad   : array of Int64;   //Always unreadable
  Flaky : array of Int64;   //Read on the third try
  Noisy : array of Int64;   //Raw: some bytes wrong (ECC corrects them)
  constructor Create(dev: String); override;
  destructor Destroy; override;
  function Open: Boolean; override;
  procedure Close; override;
  function ReadData(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean; override;
  function ReadRaw(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean; override;
  function ReadInfo: Boolean; override;
 end;

 TODDumpOptions = record
  Raw      : Boolean;  //.bin/.cue (CD)
  Retries  : Integer;  //Extra tries of each bad sector, at low speed...
  SlowDown : Boolean;  //...only if this is set (off by default: on a CD-R with
                       //holes in its dye, trying again is no use)
  Skip     : Boolean;  //Skip ahead after an error, and come back later
  Repair   : Boolean;  //Correct raw sectors with ECC
  BlockSize: Integer;  //Sectors per read
 end;

 TODDumpState = record
  Phase    : Integer;  //1 reading, 2 skipped areas, 3 sector by sector, 4 retries, 5 done
  Pos,Total: Int64;    //Sectors
  Good,Bad,
  Untried  : Int64;
  Corrected: Int64;
  Speed    : Double;   //KB/s
  Message  : String;
 end;

 TODDumpProgress = procedure(const st: TODDumpState;var cancel: Boolean) of object;

 { TODDumper }

 TODDumper = class
 private
  FDrive   : TODDrive;
  FOpt     : TODDumpOptions;
  FOut     : TFileStream;
  FState   : array of Char;  //Per sector of the image: + - ? * /
  FRegions : array of record LBA,Count,FileSec: Int64; Data,NextAudio: Boolean; end;
  FSecSize : Integer;
  FMapFile : String;
  FSt      : TODDumpState;
  FCancel  : Boolean;
  FLastMap,
  FLastTick: TDateTime;
  FBytes   : Int64;
  FLastSense: TODSense;
  procedure Plan;
  function LBAOf(idx: Int64;var data: Boolean;var region: Integer): Int64;
  function ReadBlock(idx: Int64;count: Integer;single: Boolean): Integer;
  procedure SaveMap(force: Boolean);
  procedure LoadMap;
  procedure Tell(force: Boolean);
  procedure Mark(idx,count: Int64;c: Char);
 public
  OnProgress: TODDumpProgress;
  Tracks    : TODTracks;
  constructor Create(drive: TODDrive);
  function Run(outfile: String;const opt: TODDumpOptions;var error: String): Boolean;
  property State: TODDumpState read FSt;
 end;

//Optical drives of the computer: device, a tab, and its description
function ODListDrives: TStringList;
function ODNewDrive(dev: String): TODDrive;
function ODDefaultDump: TODDumpOptions;

var
 ODSimSpec: String; //'image|bad=lba,lba|flaky=...|noisy=...' (tests)

implementation

{$IFDEF ODWIN}
{$PACKRECORDS C}
type
 TSPTD = record
  Length: Word;
  ScsiStatus,PathId,TargetId,Lun,CdbLength,SenseInfoLength,DataIn: Byte;
  DataTransferLength: Cardinal;
  TimeOutValue: Cardinal;
  DataBuffer: Pointer;
  SenseInfoOffset: Cardinal;
  Cdb: array[0..15] of Byte;
 end;
 TSPTDSense = record
  sptd: TSPTD;
  Filler: Cardinal;
  Sense: array[0..31] of Byte;
 end;
{$PACKRECORDS DEFAULT}
const
 IOCTL_SCSI_PASS_THROUGH_DIRECT = $4D014;
 INVALID_HANDLE = PtrInt(-1);
function CreateFileW(lpFileName: PWideChar;dwDesiredAccess,dwShareMode: Cardinal;
 lpSecurityAttributes: Pointer;dwCreationDisposition,dwFlagsAndAttributes: Cardinal;
 hTemplateFile: PtrInt): PtrInt; stdcall; external 'kernel32' name 'CreateFileW';
function CloseHandle(h: PtrInt): LongBool; stdcall; external 'kernel32' name 'CloseHandle';
function DeviceIoControl(h: PtrInt;code: Cardinal;inb: Pointer;insize: Cardinal;
 outb: Pointer;outsize: Cardinal;var returned: Cardinal;ov: Pointer): LongBool;
 stdcall; external 'kernel32' name 'DeviceIoControl';
function GetLogicalDrives: Cardinal; stdcall; external 'kernel32' name 'GetLogicalDrives';
function GetDriveTypeW(root: PWideChar): Cardinal; stdcall; external 'kernel32' name 'GetDriveTypeW';
function GetLastError: Cardinal; stdcall; external 'kernel32' name 'GetLastError';

type
 TODDriveWin = class(TODDrive)
 private
  FH: PtrInt;
  FBuf: Pointer;
  FBufRaw: Pointer;
 public
  function Open: Boolean; override;
  procedure Close; override;
  function Cmd(const cdb: array of Byte;var buf;len: Integer;dirin: Boolean;
               var sense: TODSense;timeout: Integer=30): Boolean; override;
 end;
{$ENDIF}

{$IFDEF ODLINUX}
{$PACKRECORDS C}
type
 TSgIoHdr = record
  interface_id: Integer;
  dxfer_direction: Integer;
  cmd_len: Byte;
  mx_sb_len: Byte;
  iovec_count: Word;
  dxfer_len: Cardinal;
  dxferp: Pointer;
  cmdp: Pointer;
  sbp: Pointer;
  timeout: Cardinal;
  flags: Cardinal;
  pack_id: Integer;
  usr_ptr: Pointer;
  status: Byte;
  masked_status: Byte;
  msg_status: Byte;
  sb_len_wr: Byte;
  host_status: Word;
  driver_status: Word;
  resid: Integer;
  duration: Cardinal;
  info: Cardinal;
 end;
{$PACKRECORDS DEFAULT}
const
 SG_IO = $2285;
 SG_DXFER_NONE = -1;
 SG_DXFER_FROM_DEV = -3;

type
 TODDriveLinux = class(TODDrive)
 private
  FFd: cint;
 public
  function Open: Boolean; override;
  procedure Close; override;
  function Cmd(const cdb: array of Byte;var buf;len: Integer;dirin: Boolean;
               var sense: TODSense;timeout: Integer=30): Boolean; override;
 end;
{$ENDIF}

{$IFDEF ODMAC}
{$PACKRECORDS C}
type
 Tdk_cd_read = record
  offset: QWord;
  sectorArea: Byte;
  sectorType: Byte;
  reserved: array[0..9] of Byte;
  bufferLength: Cardinal;
  buffer: Pointer;
 end;
 Tiovec = record base: Pointer; len: PtrUInt; end;
 Tmsghdr = record
  msg_name: Pointer;
  msg_namelen: Cardinal;
  msg_iov: Pointer;
  msg_iovlen: Integer;
  msg_control: Pointer;
  msg_controllen: Cardinal;
  msg_flags: Integer;
 end;
{$PACKRECORDS DEFAULT}
const
 DKIOCCDREAD        = $C0206460;
 DKIOCCDSETSPEED    = $8002646B;
 DKIOCDVDSETSPEED   = $80026483;
 DKIOCGETBLOCKSIZE  = $40046418;
 DKIOCGETBLOCKCOUNT = $40086419;
 kCDSectorAreaUser  = $10;
 kCDSectorAreaRaw   = $F8; //Sync, header, subheader, user, auxiliary
 kCDSectorTypeMode1 = 2;
 kCDSectorTypeMode2Form1 = 4;

function c_recvmsg(s: cint;msg: Pointer;flags: cint): PtrInt; cdecl; external 'c' name 'recvmsg';

type
 TODDriveMac = class(TODDrive)
 private
  FFd: cint;
  function Tool(exe: String;args: array of String): String;
 public
  function Open: Boolean; override;
  procedure Close; override;
  function ReadData(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean; override;
  function ReadRaw(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean; override;
  function ReadInfo: Boolean; override;
  procedure SetSpeed(kbs: Integer); override;
 end;
{$ENDIF}

function ODDefaultDump: TODDumpOptions;
begin
 Result.Raw:=False;
 Result.Retries:=4;
 Result.SlowDown:=False;
 Result.Skip:=True;
 Result.Repair:=True;
 Result.BlockSize:=32;
end;

procedure ClearSense(var s: TODSense);
begin
 s.Key:=0; s.ASC:=0; s.ASCQ:=0; s.OK:=False; s.Transport:=False;
end;

procedure ParseSense(const b: array of Byte;var s: TODSense);
begin
 if(b[0] and $7F) in[$72,$73] then begin s.Key:=b[1] and $F; s.ASC:=b[2]; s.ASCQ:=b[3]; end
 else begin s.Key:=b[2] and $F; s.ASC:=b[12]; s.ASCQ:=b[13]; end;
end;

{ TODDrive }

constructor TODDrive.Create(dev: String);
begin
 inherited Create;
 Device:=dev;
end;

destructor TODDrive.Destroy;
begin
 Close;
 inherited Destroy;
end;

function TODDrive.Cmd(const cdb: array of Byte;var buf;len: Integer;dirin: Boolean;
                      var sense: TODSense;timeout: Integer=30): Boolean;
begin
 ClearSense(sense);
 sense.Transport:=True;
 Result:=False;
end;

function TODDrive.ReadData(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean;
var c: array[0..11] of Byte;
begin
 FillChar(c,12,0);
 if IsCD then
 begin
  //READ CD: user data of any data sector (mode 1 or mode 2 form 1)
  c[0]:=$BE; c[1]:=0;
  c[2]:=(lba shr 24)and$FF; c[3]:=(lba shr 16)and$FF; c[4]:=(lba shr 8)and$FF; c[5]:=lba and$FF;
  c[6]:=(count shr 16)and$FF; c[7]:=(count shr 8)and$FF; c[8]:=count and$FF;
  c[9]:=$10;
  Result:=Cmd(c,buf,count*2048,True,sense,30);
  if Result or(sense.Key<>5)then exit;
 end;
 //READ (12)
 c[0]:=$A8; c[1]:=0;
 c[2]:=(lba shr 24)and$FF; c[3]:=(lba shr 16)and$FF; c[4]:=(lba shr 8)and$FF; c[5]:=lba and$FF;
 c[6]:=(count shr 24)and$FF; c[7]:=(count shr 16)and$FF; c[8]:=(count shr 8)and$FF; c[9]:=count and$FF;
 c[10]:=0; c[11]:=0;
 Result:=Cmd(c,buf,count*2048,True,sense,30);
end;

function TODDrive.ReadRaw(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean;
var c: array[0..11] of Byte;
begin
 FillChar(c,12,0);
 //READ CD: any sector type, everything but subchannels
 c[0]:=$BE; c[1]:=0;
 c[2]:=(lba shr 24)and$FF; c[3]:=(lba shr 16)and$FF; c[4]:=(lba shr 8)and$FF; c[5]:=lba and$FF;
 c[6]:=(count shr 16)and$FF; c[7]:=(count shr 8)and$FF; c[8]:=count and$FF;
 c[9]:=$F8;
 Result:=Cmd(c,buf,count*2352,True,sense,30);
end;

procedure TODDrive.SetSpeed(kbs: Integer);
var c: array[0..11] of Byte; s: TODSense; d: Byte;
begin
 //SET CD SPEED: works on most DVD and Blu-ray drives too ($FFFF: the fastest)
 FillChar(c,12,0);
 c[0]:=$BB;
 c[2]:=(kbs shr 8)and$FF; c[3]:=kbs and$FF;
 c[4]:=$FF; c[5]:=$FF;
 d:=0;
 Cmd(c,d,0,False,s,10);
end;

function TODDrive.ReadInfo: Boolean;
var
 c: array[0..11] of Byte;
 b: array[0..65535] of Byte;
 s: TODSense;
 n,i,len,sess: Integer;
 pt: Byte;
 lo: Int64;
begin
 Result:=False;
 //INQUIRY
 FillChar(c,12,0); c[0]:=$12; c[4]:=96;
 FillChar(b,96,0);
 if Cmd(c,b,96,True,s,10) then
 begin
  Vendor:=Trim(Copy(PChar(@b[8]),1,8));
  SetLength(Vendor,Min(Length(Vendor),8)); Vendor:=Trim(Vendor);
  Model:=Trim(Copy(PChar(@b[16]),1,16));
  SetLength(Model,Min(Length(Model),16)); Model:=Trim(Model);
 end;
 //Wait for the disc (TEST UNIT READY)
 for i:=1 to 20 do
 begin
  FillChar(c,12,0);
  n:=0;
  if Cmd(c,n,0,False,s,10) then break;
  if s.Transport then break;
  if(s.Key=2)and(s.ASC=$3A)then begin FLastError:='No disc'; exit; end;
  Sleep(500);
 end;
 //GET CONFIGURATION: the current profile
 FillChar(c,12,0); c[0]:=$46; c[1]:=1; c[8]:=8;
 FillChar(b,8,0);
 if Cmd(c,b,8,True,s,10) then Profile:=(b[6] shl 8)or b[7];
 IsCD:=(Profile>=8)and(Profile<=$0A);
 if Profile=0 then IsCD:=True; //Old drives: try a TOC
 //READ CAPACITY
 FillChar(c,12,0); c[0]:=$25;
 FillChar(b,8,0);
 if Cmd(c,b,8,True,s,10) then
  Capacity:=((Int64(b[0]) shl 24)or(b[1] shl 16)or(b[2] shl 8)or b[3])+1;
 //TOC of a CD (format 2: full TOC, with sessions)
 SetLength(TOC,0); SetLength(LeadOut,0);
 if IsCD then
 begin
  FillChar(c,12,0); c[0]:=$43; c[1]:=0; c[2]:=2; c[7]:=$FF; c[8]:=$FC;
  FillChar(b,4,0);
  if Cmd(c,b,$FFFC,True,s,10) then
  begin
   len:=(b[0] shl 8)or b[1];
   n:=(len-2) div 11;
   for i:=0 to n-1 do
   begin
    sess:=b[4+i*11];
    pt:=b[4+i*11+3];
    lo:=(b[4+i*11+8]*60+b[4+i*11+9])*75+b[4+i*11+10]-150;
    if(pt>=1)and(pt<=99)then
    begin
     SetLength(TOC,Length(TOC)+1);
     TOC[High(TOC)].Session:=sess;
     TOC[High(TOC)].Track:=pt;
     TOC[High(TOC)].Data:=(b[4+i*11+1] and $04)<>0;
     TOC[High(TOC)].Start:=lo;
    end
    else if pt=$A2 then
    begin
     if Length(LeadOut)<sess then SetLength(LeadOut,sess);
     LeadOut[sess-1]:=lo;
    end;
   end;
  end;
  if Length(TOC)>0 then Capacity:=LeadOut[High(LeadOut)];
 end;
 //Copy protection of a DVD (READ DISC STRUCTURE, copyright information)
 if(Profile>=$10)and(Profile<$40)then
 begin
  FillChar(c,12,0); c[0]:=$AD; c[7]:=$01; c[8]:=0; c[9]:=8;
  FillChar(b,8,0);
  if Cmd(c,b,8,True,s,10) then
   case b[4] of
    1: Protection:='CSS';
    2: Protection:='CPRM';
   end;
 end;
 Result:=Capacity>0;
 if not Result then FLastError:='The disc cannot be read';
end;

function TODDrive.MediaName: String;
begin
 case Profile of
  $08: Result:='CD-ROM';
  $09: Result:='CD-R';
  $0A: Result:='CD-RW';
  $10: Result:='DVD-ROM';
  $11: Result:='DVD-R';
  $12: Result:='DVD-RAM';
  $13,$14: Result:='DVD-RW';
  $15,$16: Result:='DVD-R DL';
  $1A: Result:='DVD+RW';
  $1B: Result:='DVD+R';
  $2B: Result:='DVD+R DL';
  $40: Result:='BD-ROM';
  $41,$42: Result:='BD-R';
  $43: Result:='BD-RE';
 else
  if IsCD then Result:='CD' else Result:='';
 end;
end;

function TODDrive.Description: String;
begin
 Result:=Trim(Vendor+' '+Model);
 if Result='' then Result:=Device else Result:=Result+' ('+Device+')';
end;

{ TODDriveSim }

constructor TODDriveSim.Create(dev: String);
begin
 inherited Create(dev);
 FImg:=TODImage.Create;
 FImg.RepairECC:=False;
 FTries:=TStringList.Create;
end;

destructor TODDriveSim.Destroy;
begin
 inherited Destroy;
 FImg.Free;
 FTries.Free;
end;

function TODDriveSim.Open: Boolean;
var p,q: TStringArray; i,j: Integer;
begin
 //dev: image|bad=1,2|flaky=3|noisy=4
 p:=Device.Split('|');
 Result:=FImg.Open(p[0]);
 SetLength(Bad,0); SetLength(Flaky,0); SetLength(Noisy,0);
 for i:=1 to High(p) do
 begin
  q:=Copy(p[i],Pos('=',p[i])+1,MaxInt).Split(',');
  for j:=0 to High(q) do
  begin
   if Copy(p[i],1,4)='bad=' then begin SetLength(Bad,Length(Bad)+1); Bad[High(Bad)]:=StrToInt64(q[j]); end;
   if Copy(p[i],1,6)='flaky=' then begin SetLength(Flaky,Length(Flaky)+1); Flaky[High(Flaky)]:=StrToInt64(q[j]); FTries.Values[q[j]]:='2'; end;
   if Copy(p[i],1,6)='noisy=' then begin SetLength(Noisy,Length(Noisy)+1); Noisy[High(Noisy)]:=StrToInt64(q[j]); end;
  end;
 end;
 Vendor:='DIM'; Model:='Simulated drive';
end;

procedure TODDriveSim.Close;
begin
 if FImg<>nil then FImg.Close;
end;

function TODDriveSim.ReadInfo: Boolean;
var t: Integer; s: Integer;
begin
 IsCD:=FImg.IsRaw;
 if IsCD then Profile:=8 else Profile:=$10;
 SetLength(TOC,Length(FImg.Tracks));
 SetLength(LeadOut,FImg.LastSession);
 for t:=0 to High(FImg.Tracks) do
 begin
  TOC[t].Session:=FImg.Tracks[t].Session;
  TOC[t].Track:=FImg.Tracks[t].Number;
  TOC[t].Data:=FImg.Tracks[t].Mode<>0;
  TOC[t].Start:=FImg.Tracks[t].Start;
  s:=FImg.Tracks[t].Session;
  LeadOut[s-1]:=FImg.Tracks[t].Start+FImg.Tracks[t].Length;
 end;
 Capacity:=FImg.SectorCount;
 if not IsCD then SetLength(TOC,0);
 Result:=True;
end;

function TODDriveSim.ReadData(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean;
var i,j: Integer; p: PByte; t: String;
begin
 ClearSense(sense);
 p:=@buf;
 for i:=0 to count-1 do
 begin
  for j:=0 to High(Bad) do if Bad[j]=lba+i then
  begin sense.Key:=3; sense.ASC:=$11; exit(False); end;
  t:=FTries.Values[IntToStr(lba+i)];
  if(t<>'')and(t<>'0')then
  begin
   FTries.Values[IntToStr(lba+i)]:=IntToStr(StrToInt(t)-1);
   sense.Key:=3; sense.ASC:=$11; exit(False);
  end;
  if(FImg.TrackOf(lba+i)<0)or(FImg.Tracks[FImg.TrackOf(lba+i)].Mode=0)then
  begin sense.Key:=5; sense.ASC:=$64; exit(False); end; //Illegal mode for this track
  FImg.ReadData(lba+i,p[i*2048],1);
 end;
 sense.OK:=True;
 Result:=True;
end;

function TODDriveSim.ReadRaw(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean;
var i,j,k: Integer; p: PByte; t: String;
begin
 ClearSense(sense);
 p:=@buf;
 for i:=0 to count-1 do
 begin
  for j:=0 to High(Bad) do if Bad[j]=lba+i then
  begin sense.Key:=3; sense.ASC:=$11; exit(False); end;
  t:=FTries.Values[IntToStr(lba+i)];
  if(t<>'')and(t<>'0')then
  begin
   FTries.Values[IntToStr(lba+i)]:=IntToStr(StrToInt(t)-1);
   sense.Key:=3; sense.ASC:=$11; exit(False);
  end;
  if(lba+i>=FImg.SectorCount)or(lba+i<0)then begin sense.Key:=5; sense.ASC:=$21; exit(False); end;
  //Pregaps that are not in the image: silence, as on a disc
  if not FImg.ReadRaw(lba+i,p[i*2352]) then FillChar(p[i*2352],2352,0);
  for j:=0 to High(Noisy) do if Noisy[j]=lba+i then
   for k:=1 to 6 do p[i*2352+100+k*311]:=p[i*2352+100+k*311] xor $5A;
 end;
 sense.OK:=True;
 Result:=True;
end;

{$IFDEF ODLINUX}
{ TODDriveLinux }

function TODDriveLinux.Open: Boolean;
begin
 FFd:=fpOpen(Device,O_RDONLY or O_NONBLOCK);
 Result:=FFd>=0;
 if not Result then FLastError:=Format('Cannot open %s (error %d)',[Device,fpGetErrno]);
end;

procedure TODDriveLinux.Close;
begin
 if FFd>0 then fpClose(FFd);
 FFd:=-1;
end;

function TODDriveLinux.Cmd(const cdb: array of Byte;var buf;len: Integer;dirin: Boolean;
                           var sense: TODSense;timeout: Integer=30): Boolean;
var
 h: TSgIoHdr;
 c: array[0..15] of Byte;
 sb: array[0..31] of Byte;
begin
 ClearSense(sense);
 FillChar(h,SizeOf(h),0);
 FillChar(sb,SizeOf(sb),0);
 Move(cdb[0],c[0],Length(cdb));
 h.interface_id:=Ord('S');
 if len>0 then h.dxfer_direction:=SG_DXFER_FROM_DEV else h.dxfer_direction:=SG_DXFER_NONE;
 h.cmd_len:=Length(cdb);
 h.mx_sb_len:=SizeOf(sb);
 h.dxfer_len:=len;
 h.dxferp:=@buf;
 h.cmdp:=@c;
 h.sbp:=@sb;
 h.timeout:=timeout*1000;
 if fpIOCtl(FFd,SG_IO,@h)<0 then
 begin
  sense.Transport:=True;
  exit(False);
 end;
 if(h.status=0)and(h.host_status=0)and((h.driver_status and $0F)=0)then
 begin
  sense.OK:=True;
  exit(True);
 end;
 if h.sb_len_wr>0 then ParseSense(sb,sense) else sense.Transport:=True;
 Result:=False;
end;
{$ENDIF}

{$IFDEF ODWIN}
{ TODDriveWin }

function TODDriveWin.Open: Boolean;
var w: UnicodeString;
begin
 w:=UnicodeString('\\.\'+Copy(Device,1,2));
 FH:=CreateFileW(PWideChar(w),$C0000000,3,nil,3,0,0);
 Result:=FH<>INVALID_HANDLE;
 if not Result then FLastError:=Format('Cannot open %s (error %d)',[Device,GetLastError]);
 //A buffer aligned for the drive
 GetMem(FBufRaw,1024*1024+4096);
 FBuf:=Pointer((PtrUInt(FBufRaw)+4095)and not PtrUInt(4095));
end;

procedure TODDriveWin.Close;
begin
 if(FH<>0)and(FH<>INVALID_HANDLE)then CloseHandle(FH);
 FH:=0;
 if FBufRaw<>nil then FreeMem(FBufRaw);
 FBufRaw:=nil;
end;

function TODDriveWin.Cmd(const cdb: array of Byte;var buf;len: Integer;dirin: Boolean;
                         var sense: TODSense;timeout: Integer=30): Boolean;
var
 s: TSPTDSense;
 ret: Cardinal;
begin
 ClearSense(sense);
 Result:=False;
 if len>1024*1024 then begin sense.Transport:=True; exit; end;
 FillChar(s,SizeOf(s),0);
 s.sptd.Length:=SizeOf(TSPTD);
 s.sptd.CdbLength:=Length(cdb);
 s.sptd.SenseInfoLength:=SizeOf(s.Sense);
 if len>0 then s.sptd.DataIn:=1 else s.sptd.DataIn:=2;
 s.sptd.DataTransferLength:=len;
 s.sptd.TimeOutValue:=timeout;
 s.sptd.DataBuffer:=FBuf;
 s.sptd.SenseInfoOffset:=PtrUInt(@s.Sense)-PtrUInt(@s);
 Move(cdb[0],s.sptd.Cdb[0],Length(cdb));
 ret:=0;
 if not DeviceIoControl(FH,IOCTL_SCSI_PASS_THROUGH_DIRECT,@s,SizeOf(s),@s,SizeOf(s),ret,nil) then
 begin
  sense.Transport:=True;
  exit;
 end;
 if s.sptd.ScsiStatus=0 then
 begin
  if len>0 then Move(FBuf^,buf,len);
  sense.OK:=True;
  exit(True);
 end;
 ParseSense(s.Sense,sense);
end;
{$ENDIF}

{$IFDEF ODMAC}
{ TODDriveMac }

//Run a tool and return what it writes
function TODDriveMac.Tool(exe: String;args: array of String): String;
begin
 Result:='';
 if not RunCommand(exe,args,Result,[poNoConsole]) then Result:='';
end;

//Open with the user's authorisation: authopen passes the open file over a socket
function AuthOpen(dev: String): cint;
var
 sv: array[0..1] of cint;
 pid: TPid;
 msg: Tmsghdr;
 iov: Tiovec;
 data: array[0..15] of Byte;
 ctl: array[0..63] of Byte;
 n: PtrInt;
 st: cint;
 args: array[0..3] of PChar;
begin
 Result:=-1;
 if fpSocketPair(AF_UNIX,SOCK_STREAM,0,@sv)<>0 then exit;
 pid:=fpFork;
 if pid=0 then
 begin
  //The child: authopen, with its output on the socket
  fpClose(sv[0]);
  fpDup2(sv[1],1);
  args[0]:='/usr/libexec/authopen'; args[1]:='-stdoutpipe';
  args[2]:=PChar(dev); args[3]:=nil;
  fpExecv(args[0],@args[0]);
  fpExit(1);
 end;
 fpClose(sv[1]);
 if pid<0 then begin fpClose(sv[0]); exit; end;
 FillChar(msg,SizeOf(msg),0);
 FillChar(ctl,SizeOf(ctl),0);
 iov.base:=@data; iov.len:=SizeOf(data);
 msg.msg_iov:=@iov; msg.msg_iovlen:=1;
 msg.msg_control:=@ctl; msg.msg_controllen:=SizeOf(ctl);
 n:=c_recvmsg(sv[0],@msg,0);
 //cmsghdr: length, level (SOL_SOCKET $FFFF), type (SCM_RIGHTS 1), then the descriptor
 if(n>=0)and(msg.msg_controllen>=16)
 and(PInteger(@ctl[4])^=$FFFF)and(PInteger(@ctl[8])^=1)then
  Result:=PInteger(@ctl[12])^;
 fpClose(sv[0]);
 fpWaitPid(pid,@st,0);
end;

function TODDriveMac.Open: Boolean;
var raw: String;
begin
 //disk2 -> /dev/rdisk2
 raw:=Device;
 if Copy(raw,1,5)<>'/dev/' then raw:='/dev/'+raw;
 raw:=StringReplace(raw,'/dev/disk','/dev/rdisk',[]);
 FFd:=fpOpen(raw,O_RDONLY);
 if(FFd<0)and(fpGetErrno=ESysEACCES)then FFd:=AuthOpen(raw);
 Result:=FFd>=0;
 if not Result then FLastError:=Format('Cannot open %s',[raw]);
end;

procedure TODDriveMac.Close;
begin
 if FFd>0 then fpClose(FFd);
 FFd:=-1;
end;

function TODDriveMac.ReadData(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean;
var r: Tdk_cd_read; t,k: Integer; mode2: Boolean;
begin
 ClearSense(sense);
 if IsCD then
 begin
  //The user data of CD sectors
  mode2:=False;
  for t:=0 to High(TOC) do
   if(TOC[t].Start<=lba)and(t<=High(FMode2))then mode2:=FMode2[t];
  FillChar(r,SizeOf(r),0);
  r.sectorArea:=kCDSectorAreaUser;
  if mode2 then r.sectorType:=kCDSectorTypeMode2Form1 else r.sectorType:=kCDSectorTypeMode1;
  r.offset:=QWord(lba)*2048;
  r.bufferLength:=count*2048;
  r.buffer:=@buf;
  k:=fpIOCtl(FFd,DKIOCCDREAD,@r);
  Result:=(k>=0)and(r.bufferLength=Cardinal(count*2048));
 end
 else
  Result:=fpPRead(FFd,PChar(@buf),count*2048,lba*2048)=count*2048;
 if Result then sense.OK:=True else begin sense.Key:=3; sense.ASC:=$11; end;
end;

function TODDriveMac.ReadRaw(lba: Int64;count: Integer;var buf;var sense: TODSense): Boolean;
var r: Tdk_cd_read; k: Integer;
begin
 ClearSense(sense);
 FillChar(r,SizeOf(r),0);
 r.sectorArea:=kCDSectorAreaRaw;
 r.sectorType:=0;
 r.offset:=QWord(lba)*2352;
 r.bufferLength:=count*2352;
 r.buffer:=@buf;
 k:=fpIOCtl(FFd,DKIOCCDREAD,@r);
 Result:=(k>=0)and(r.bufferLength=Cardinal(count*2352));
 if Result then sense.OK:=True else begin sense.Key:=3; sense.ASC:=$11; end;
end;

procedure TODDriveMac.SetSpeed(kbs: Integer);
var w: Word;
begin
 w:=Min(kbs,$FFFF);
 if IsCD then fpIOCtl(FFd,DKIOCCDSETSPEED,@w)
 else fpIOCtl(FFd,DKIOCDVDSETSPEED,@w);
end;

function TODDriveMac.ReadInfo: Boolean;
var
 txt,name,toc64,kind: String;
 p,q,i,n,sess: Integer;
 tocb: TBytes;
 bs: Cardinal;
 cnt: QWord;
 pt: Byte;
 lo: Int64;
 raw: array[0..2351] of Byte;
 s: TODSense;
 function Between(const t,a,b: String;from: Integer): String;
 var x,y: Integer;
 begin
  Result:='';
  x:=Pos(a,Copy(t,from,MaxInt)); if x=0 then exit;
  x:=from+x-1+Length(a);
  y:=Pos(b,Copy(t,x,MaxInt)); if y=0 then exit;
  Result:=Copy(t,x,y-1);
 end;
begin
 Result:=False;
 name:=ExtractFileName(StringReplace(Device,'rdisk','disk',[]));
 //What it is, from diskutil
 txt:=Tool('/usr/sbin/diskutil',['info','-plist',name]);
 kind:=Trim(Between(txt,'<key>OpticalMediaType</key>','</string>',1));
 kind:=StringReplace(kind,'<string>','',[]);
 Model:=Trim(StringReplace(Between(txt,'<key>MediaName</key>','</string>',1),'<string>','',[]));
 IsCD:=Pos('CD',kind)>0;
 if Pos('BD',kind)>0 then Profile:=$40
 else if Pos('DVD',kind)>0 then Profile:=$10
 else if IsCD then Profile:=$08;
 //Size
 bs:=0; cnt:=0;
 fpIOCtl(FFd,DKIOCGETBLOCKSIZE,@bs);
 fpIOCtl(FFd,DKIOCGETBLOCKCOUNT,@cnt);
 if bs>0 then Capacity:=Int64(cnt)*bs div IfThen(IsCD,2352,2048);
 //TOC of a CD: the TOC property of its IOCDMedia
 SetLength(TOC,0); SetLength(LeadOut,0);
 if IsCD then
 begin
  txt:=Tool('/usr/sbin/ioreg',['-r','-c','IOCDMedia','-a','-l']);
  p:=Pos('<string>'+name+'</string>',txt);
  if p>0 then
  begin
   //The dictionary of this disc: look back for its TOC
   q:=p;
   while(q>1)and(Copy(txt,q,10)<>'<key>TOC</')do dec(q);
   if q<=1 then q:=Pos('<key>TOC</key>',Copy(txt,p,MaxInt))+p-1;
   toc64:=Between(txt,'<data>','</data>',q);
   toc64:=StringReplace(StringReplace(StringReplace(toc64,#10,'',[rfReplaceAll]),#9,'',[rfReplaceAll]),' ','',[rfReplaceAll]);
   tocb:=nil;
   try
    toc64:=DecodeStringBase64(toc64);
    SetLength(tocb,Length(toc64));
    if Length(toc64)>0 then Move(toc64[1],tocb[0],Length(toc64));
   except
   end;
   if Length(tocb)>=4 then
   begin
    n:=(Length(tocb)-4) div 11;
    for i:=0 to n-1 do
    begin
     sess:=tocb[4+i*11]; pt:=tocb[4+i*11+3];
     lo:=(tocb[4+i*11+8]*60+tocb[4+i*11+9])*75+tocb[4+i*11+10]-150;
     if(pt>=1)and(pt<=99)then
     begin
      SetLength(TOC,Length(TOC)+1);
      TOC[High(TOC)].Session:=sess; TOC[High(TOC)].Track:=pt;
      TOC[High(TOC)].Data:=(tocb[4+i*11+1] and $04)<>0;
      TOC[High(TOC)].Start:=lo;
     end
     else if pt=$A2 then
     begin
      if Length(LeadOut)<sess then SetLength(LeadOut,sess);
      LeadOut[sess-1]:=lo;
     end;
    end;
   end;
  end;
  if Length(LeadOut)>0 then Capacity:=LeadOut[High(LeadOut)];
  //Mode of each data track (from its first sector)
  SetLength(FMode2,Length(TOC));
  for i:=0 to High(TOC) do
  begin
   FMode2[i]:=False;
   if TOC[i].Data and ReadRaw(TOC[i].Start,1,raw,s) then FMode2[i]:=raw[15]=2;
  end;
 end;
 Result:=Capacity>0;
 if not Result then FLastError:='The disc cannot be read';
end;
{$ENDIF}

{-------------------------------------------------------------------------------
Drives of the computer: a list of devices (with a description as the value)
-------------------------------------------------------------------------------}
function ODListDrives: TStringList;
var
 i: Integer;
 d: TODDrive;
 {$IFDEF ODWIN}
 m: Cardinal;
 w: UnicodeString;
 {$ENDIF}
 {$IFDEF ODMAC}
 txt: String;
 {$ENDIF}
begin
 Result:=TStringList.Create;
 {$IFDEF ODLINUX}
 for i:=0 to 15 do
  if FileExists('/dev/sr'+IntToStr(i)) then Result.Add('/dev/sr'+IntToStr(i));
 {$ENDIF}
 {$IFDEF ODWIN}
 m:=GetLogicalDrives;
 for i:=0 to 25 do
  if(m and(1 shl i))<>0 then
  begin
   w:=UnicodeString(Chr(Ord('A')+i)+':\');
   if GetDriveTypeW(PWideChar(w))=5 then Result.Add(Chr(Ord('A')+i)+':');
  end;
 {$ENDIF}
 {$IFDEF ODMAC}
 //Whole discs that are optical
 for i:=0 to 31 do
  if FileExists('/dev/disk'+IntToStr(i)) then
  begin
   txt:='';
   if not RunCommand('/usr/sbin/diskutil',['info','-plist','disk'+IntToStr(i)],txt,[poNoConsole]) then txt:='';
   if Pos('<key>OpticalMediaType</key>',txt)>0 then Result.Add('/dev/disk'+IntToStr(i));
  end;
 {$ENDIF}
 if ODSimSpec<>'' then Result.Add('sim:'+ODSimSpec);
 //Descriptions
 for i:=0 to Result.Count-1 do
 begin
  d:=ODNewDrive(Result[i]);
  try
   if d.Open then
   begin
    {$IFNDEF ODMAC}d.ReadInfo;{$ENDIF}
    Result[i]:=Result[i]+#9+d.Description;
    d.Close;
   end
   else Result[i]:=Result[i]+#9+Result[i];
  finally
   d.Free;
  end;
 end;
end;

function ODNewDrive(dev: String): TODDrive;
begin
 if Copy(dev,1,4)='sim:' then exit(TODDriveSim.Create(Copy(dev,5,MaxInt)));
 {$IFDEF ODLINUX}Result:=TODDriveLinux.Create(dev);{$ENDIF}
 {$IFDEF ODWIN}Result:=TODDriveWin.Create(dev);{$ENDIF}
 {$IFDEF ODMAC}Result:=TODDriveMac.Create(dev);{$ENDIF}
end;

{ TODDumper }

constructor TODDumper.Create(drive: TODDrive);
begin
 inherited Create;
 FDrive:=drive;
end;

{-------------------------------------------------------------------------------
What is read, and where it goes in the image:
 .iso: every sector of the data, from 0 (gaps between sessions as zeros)
 .bin: every session, one after the other (the gaps are not in it)
-------------------------------------------------------------------------------}
procedure TODDumper.Plan;
var
 s,t,n: Integer;
 st,en,fs: Int64;
 last: Integer;
begin
 SetLength(FRegions,0);
 SetLength(Tracks,0);
 fs:=0;
 if(not FDrive.IsCD)or(Length(FDrive.TOC)=0)then
 begin
  SetLength(FRegions,1);
  FRegions[0].LBA:=0; FRegions[0].Count:=FDrive.Capacity; FRegions[0].FileSec:=0;
  FRegions[0].Data:=True;
  FRegions[0].NextAudio:=False;
  exit;
 end;
 if not FOpt.Raw then
 begin
  //Data tracks only; everything else as zeros
  last:=-1;
  for t:=0 to High(FDrive.TOC) do if FDrive.TOC[t].Data then last:=t;
  if last<0 then exit;
  for t:=0 to High(FDrive.TOC) do
  begin
   st:=FDrive.TOC[t].Start;
   if t<High(FDrive.TOC) then en:=FDrive.TOC[t+1].Start
   else en:=FDrive.LeadOut[FDrive.TOC[t].Session-1];
   if(t<High(FDrive.TOC))and(FDrive.TOC[t+1].Session<>FDrive.TOC[t].Session)then
    en:=FDrive.LeadOut[FDrive.TOC[t].Session-1];
   //Data tracks end 2 seconds before the next track (run-out, and its pregap)
   n:=Length(FRegions);
   SetLength(FRegions,n+1);
   FRegions[n].LBA:=st; FRegions[n].Count:=en-st; FRegions[n].FileSec:=st;
   FRegions[n].Data:=FDrive.TOC[t].Data;
   FRegions[n].NextAudio:=(t<High(FDrive.TOC))and not FDrive.TOC[t+1].Data;
   if t=last then break;
  end;
  exit;
 end;
 //Raw: sessions one after the other, the tracks as they are
 for s:=1 to Length(FDrive.LeadOut) do
 begin
  for t:=0 to High(FDrive.TOC) do
   if FDrive.TOC[t].Session=s then
   begin
    st:=FDrive.TOC[t].Start;
    en:=FDrive.LeadOut[s-1];
    if(t<High(FDrive.TOC))and(FDrive.TOC[t+1].Session=s)then en:=FDrive.TOC[t+1].Start;
    n:=Length(FRegions);
    SetLength(FRegions,n+1);
    FRegions[n].LBA:=st; FRegions[n].Count:=en-st; FRegions[n].FileSec:=fs;
    FRegions[n].Data:=FDrive.TOC[t].Data;
    FRegions[n].NextAudio:=(t<High(FDrive.TOC))and not FDrive.TOC[t+1].Data;
    SetLength(Tracks,n+1);
    with Tracks[n] do
    begin
     Number:=FDrive.TOC[t].Track; Session:=s;
     if FDrive.TOC[t].Data then Mode:=1 else Mode:=0;
     SecSize:=2352; FileOfs:=fs*2352; Start:=st; Length:=en-st;
     PregapFile:=0; Pregap:=0; Postgap:=0; Title:=''; Performer:=''; Isrc:=''; Flags:='';
    end;
    inc(fs,en-st);
   end;
 end;
end;

//The LBA of the sector at idx of the image
function TODDumper.LBAOf(idx: Int64;var data: Boolean;var region: Integer): Int64;
var r: Integer;
begin
 Result:=-1; region:=-1; data:=False;
 for r:=0 to High(FRegions) do
  if(idx>=FRegions[r].FileSec)and(idx<FRegions[r].FileSec+FRegions[r].Count)then
  begin
   region:=r;
   data:=FRegions[r].Data;
   exit(FRegions[r].LBA+idx-FRegions[r].FileSec);
  end;
end;

procedure TODDumper.Mark(idx,count: Int64;c: Char);
var i: LongInt; old: Char;
begin
 for i:=idx to idx+count-1 do
  if(i>=0)and(i<Length(FState))then
  begin
   old:=FState[i];
   if(old='+')or(old=c)then continue; //What has been read stays read
   if c='+' then inc(FSt.Good);
   if old='-' then dec(FSt.Bad);
   if c='-' then inc(FSt.Bad);
   FState[i]:=c;
  end;
end;

{-------------------------------------------------------------------------------
Read some sectors of the image (idx: sector of the image); write what is read.
Returns how many were read well from the start (count if all).
-------------------------------------------------------------------------------}
function TODDumper.ReadBlock(idx: Int64;count: Integer;single: Boolean): Integer;
var
 buf: TODBytes;
 i,r,k: Integer;
 lba: Int64;
 data,ok: Boolean;
 sense: TODSense;
 tries: Integer;
begin
 Result:=0;
 lba:=LBAOf(idx,data,r);
 if r<0 then
 begin
  //Not on the disc (a gap): zeros
  buf:=nil; SetLength(buf,count*FSecSize);
  FOut.Position:=idx*FSecSize; FOut.Write(buf[0],Length(buf));
  Mark(idx,count,'+');
  exit(count);
 end;
 //Not past the end of the region
 count:=Min(Int64(count),FRegions[r].FileSec+FRegions[r].Count-idx);
 buf:=nil; SetLength(buf,count*FSecSize);
 if(not FOpt.Raw)and not data then
 begin
  //Audio in an .iso: nothing
  FOut.Position:=idx*FSecSize; FOut.Write(buf[0],Length(buf));
  Mark(idx,count,'+');
  exit(count);
 end;
 tries:=0;
 repeat
  if FOpt.Raw then ok:=FDrive.ReadRaw(lba,count,buf[0],sense)
  else ok:=FDrive.ReadData(lba,count,buf[0],sense);
  inc(tries);
  //Not ready, or a unit attention: wait and try again
 until ok or not((sense.Key=2)or(sense.Key=6))or(tries>3);
 FLastSense:=sense;
 if not ok then
 begin
  //The end of a data track before an audio one (its run-out and the 2 s
  //pregap) cannot be read as data: it is not part of it
  if single and(sense.Key=5)and data and FRegions[r].NextAudio
  and(idx>=FRegions[r].FileSec+FRegions[r].Count-152)then
  begin
   FillChar(buf[0],FSecSize,0);
   FOut.Position:=idx*FSecSize; FOut.Write(buf[0],FSecSize);
   Mark(idx,1,'+');
   exit(1);
  end;
  exit(0);
 end;
 inc(FBytes,Length(buf));
 //Raw data sectors: check them
 Result:=count;
 if FOpt.Raw and data then
  for i:=0 to count-1 do
   if ODCheckSector(buf[i*2352])=1 then
   begin
    if FOpt.Repair and ODRepairSector(buf[i*2352]) then inc(FSt.Corrected)
    else
    begin
     //Bad: the rest of the block is not counted as read
     Result:=i;
     break;
    end;
   end;
 if Result>0 then
 begin
  FOut.Position:=idx*FSecSize;
  FOut.Write(buf[0],Result*FSecSize);
  Mark(idx,Result,'+');
 end;
 //A single sector that is wrong (EDC): keep it, the best there is
 if single and(Result=0)and FOpt.Raw then
 begin
  FOut.Position:=idx*FSecSize;
  FOut.Write(buf[0],FSecSize);
 end;
end;

procedure TODDumper.SaveMap(force: Boolean);
var
 L: TStringList;
 i,st: Int64;
 c: Char;
begin
 if(not force)and(SecondsBetween(Now,FLastMap)<10)then exit;
 FLastMap:=Now;
 L:=TStringList.Create;
 try
  L.Add('# Mapfile. Created by Disc Image Manager');
  L.Add('# Command line: DIM read '+FDrive.Device);
  L.Add('# current_pos  current_status  current_pass');
  L.Add(Format('0x%.8x     %s               %d',[FSt.Pos*FSecSize,'?',FSt.Phase]));
  L.Add('#      pos        size  status');
  i:=0;
  while i<Length(FState) do
  begin
   c:=FState[i]; st:=i;
   while(i<Length(FState))and(FState[i]=c)do inc(i);
   L.Add(Format('0x%.8x  0x%.8x  %s',[st*FSecSize,(i-st)*FSecSize,c]));
  end;
  try L.SaveToFile(FMapFile); except end;
 finally
  L.Free;
 end;
end;

procedure TODDumper.LoadMap;
var
 pos,len: array of Int64;
 st: array of Char;
 n,i: Integer;
 k: LongInt;
begin
 pos:=nil; len:=nil; st:=nil;
 SetLength(pos,1000000); SetLength(len,1000000); SetLength(st,1000000);
 n:=ODReadMap(FMapFile,pos,len,st);
 for i:=0 to n-1 do
  for k:=pos[i] div FSecSize to (pos[i]+len[i]) div FSecSize-1 do
   if(k>=0)and(k<Length(FState))then
    //What was bad is tried once more (another drive, a cleaned disc...)
    if st[i]='-' then FState[k]:='*' else FState[k]:=st[i];
 FSt.Good:=0; FSt.Bad:=0;
 for k:=0 to High(FState) do
  if FState[k]='+' then inc(FSt.Good) else if FState[k]='-' then inc(FSt.Bad);
end;

procedure TODDumper.Tell(force: Boolean);
var s: Double;
begin
 if(not force)and(MilliSecondsBetween(Now,FLastTick)<250)then exit;
 s:=MilliSecondsBetween(Now,FLastTick)/1000;
 if s>0 then FSt.Speed:=FBytes/1024/s;
 FBytes:=0;
 FLastTick:=Now;
 FSt.Untried:=Length(FState)-FSt.Good-FSt.Bad;
 if Assigned(OnProgress) then OnProgress(FSt,FCancel);
 SaveMap(False);
end;

{-------------------------------------------------------------------------------
Read the disc into an image
-------------------------------------------------------------------------------}
function TODDumper.Run(outfile: String;const opt: TODDumpOptions;var error: String): Boolean;
var
 total,j,skip,blk: Int64;
 i: LongInt;
 n,r,try_: Integer;
 lba: Int64;
 data: Boolean;
 binname: String;
begin
 Result:=False;
 error:='';
 FOpt:=opt;
 FCancel:=False;
 if not FDrive.IsCD then FOpt.Raw:=False;
 if FOpt.Raw then FSecSize:=2352 else FSecSize:=2048;
 if FOpt.BlockSize<1 then FOpt.BlockSize:=32;
 if FOpt.Raw then binname:=ChangeFileExt(outfile,'.bin') else binname:=outfile;
 Plan;
 if Length(FRegions)=0 then begin error:='Nothing to read on this disc'; exit; end;
 total:=FRegions[High(FRegions)].FileSec+FRegions[High(FRegions)].Count;
 SetLength(FState,total);
 for i:=0 to total-1 do FState[i]:='?';
 FillChar(FSt,SizeOf(FSt),0);
 FSt.Total:=total;
 FMapFile:=binname+'.map';
 FLastMap:=Now; FLastTick:=Now;
 try
  //Resume a reading that was stopped
  if FileExists(binname) and FileExists(FMapFile) then
  begin
   FOut:=TFileStream.Create(binname,fmOpenReadWrite or fmShareDenyWrite);
   LoadMap;
  end
  else FOut:=TFileStream.Create(binname,fmCreate or fmShareDenyWrite);
 except
  on E: Exception do begin error:=E.Message; exit; end;
 end;
 try
  FDrive.SetSpeed($FFFF);
  //1: what reads well, skipping ahead after an error
  FSt.Phase:=1;
  skip:=FOpt.BlockSize;
  i:=0;
  while(i<total)and not FCancel do
  begin
   FSt.Pos:=i;
   if FState[i]<>'?' then begin inc(i); continue; end;
   blk:=1;
   while(i+blk<total)and(blk<FOpt.BlockSize)and(FState[i+blk]='?')do inc(blk);
   n:=ReadBlock(i,blk,False);
   if n>=blk then begin skip:=FOpt.BlockSize; inc(i,blk); end
   else
   begin
    inc(i,n);
    //The block with the error is tried sector by sector later
    Mark(i,Min(Int64(FOpt.BlockSize),total-i),'*');
    inc(i,FOpt.BlockSize);
    if FOpt.Skip then
    begin
     //Skip more and more (up to 1% of the disc), and come back later
     inc(i,skip);
     skip:=Min(skip*2,Max(Int64(FOpt.BlockSize),total div 100));
    end;
   end;
   Tell(False);
  end;
  //2: the areas that were skipped
  FSt.Phase:=2;
  i:=0;
  while(i<total)and not FCancel do
  begin
   FSt.Pos:=i;
   if FState[i]<>'?' then begin inc(i); continue; end;
   blk:=1;
   while(i+blk<total)and(blk<FOpt.BlockSize)and(FState[i+blk]='?')do inc(blk);
   n:=ReadBlock(i,blk,False);
   inc(i,n);
   if n<blk then
   begin
    Mark(i,blk-n,'*');
    inc(i,blk-n);
   end;
   Tell(False);
  end;
  //3: sector by sector, where there were errors
  FSt.Phase:=3;
  for i:=0 to total-1 do
  begin
   if FCancel then break;
   if FState[i] in['*','/'] then
   begin
    FSt.Pos:=i;
    if ReadBlock(i,1,True)=0 then Mark(i,1,'-');
    Tell(False);
   end;
  end;
  //4: tries again, slowly
  if(FSt.Bad>0)and FOpt.SlowDown and(FOpt.Retries>0)and not FCancel then
  begin
   FSt.Phase:=4;
   if FDrive.IsCD then FDrive.SetSpeed(706) else FDrive.SetSpeed(1385*2);
   for try_:=1 to FOpt.Retries do
   begin
    for i:=0 to total-1 do
    begin
     if FCancel then break;
     if FState[i]='-' then
     begin
      FSt.Pos:=i;
      ReadBlock(i,1,True);
      Tell(False);
     end;
    end;
    if FSt.Bad=0 then break;
   end;
   FDrive.SetSpeed($FFFF);
  end;
  FSt.Phase:=5;
  FSt.Pos:=total;
  Tell(True);
  SaveMap(True);
  Result:=not FCancel;
  if FCancel then error:='Stopped: it can be resumed later';
 finally
  FreeAndNil(FOut);
 end;
 //CUE sheet
 if FOpt.Raw and(Length(Tracks)>0)then
 begin
  for r:=0 to High(Tracks) do Tracks[r].FileName:=binname;
  ODWriteCue(ChangeFileExt(outfile,'.cue'),Tracks,'','','');
 end;
 //A map with nothing wrong is not needed
 if Result and(FSt.Bad=0)then DeleteFile(FMapFile);
end;

initialization
 //A drive made of an image, for trying things (and for the tests)
 ODSimSpec:=GetEnvironmentVariable('DIM_SIMDRIVE');
end.
