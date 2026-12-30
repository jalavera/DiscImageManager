unit DiscImage;

{
TDiscImage class V1.51 and TSpark class V1.06
Manages retro disc images, presenting a list of files and directories to the
parent application. Will also extract files and write new files. Almost a complete
filing system in itself. Compatible with Acorn DFS, Acorn ADFS, UEF, Commodore
1541, Commodore 1571, Commodore 1581, Commodore AmigaDOS, Acorn File Server,
SparkFS, PackDir, MS-DOS, Acorn DOS Plus, Spectrum DSK, and ISO 9660/Joilet.

Copyright ©2018-2026 Gerald Holdsworth gerald@hollypops.co.uk

This source is free software; you can redistribute it and/or modify it under
the terms of the GNU General Public Licence as published by the Free
Software Foundation; either version 3 of the Licence, or (at your option)
any later version.

This code is distributed in the hope that it will be useful, but WITHOUT ANY
WARRANTY; without even the implied warranty of MERCHANTABILITY or FITNESS
FOR A PARTICULAR PURPOSE.  See the GNU General Public Licence for more
details.

A copy of the GNU General Public Licence is available on the World Wide Web
at <http://www.gnu.org/copyleft/gpl.html>. You can also obtain it by writing
to the Free Software Foundation, Inc., 51 Franklin Street - Fifth Floor,
Boston, MA 02110-1335, USA.
}

{$MODE objFPC}{$H+}
{$modeswitch TypeHelpers}

interface

{
There is some code that is duplicated across procedures/functions, particuarly
with different filing systems. This is done to separate the systems and make
maintenance easier.
}

uses Classes,Math,crc,ZStream,StrUtils,SysUtils,Zipper,DateUtils,md5,fpjson,DOM,
  XMLWrite,OpticalCore,OpticalFS,OpticalBuild;

{$M+}

type
//Define the TDIByteArray - saves using the System.Types unit for TByteDynArray
 TDIByteArray = array of Byte;
 TCDRList     = array of Cardinal; //Commodore: list of t/s (t*256+s) or offsets
 TDIByteArrayList = array of TDIByteArray;
 //A sector of a floppy disc image held in a container (IMD, TD0, CFI)
 TCtSector = record
  id,cyl,head : Byte;         //Sector ID: sector number, cylinder and head
  size        : Cardinal;     //Size, in bytes
  flags       : Byte;         //Bit 0 deleted, bit 1 data error, bit 2 not read
  ofs         : Int64;        //Where it is in the raw image (-1 if not in it)
  data        : TDIByteArray; //The data, when not in the raw image
 end;
 TCtTrack = record
  cyl,head,mode: Byte;        //Physical cylinder and head, IMD mode
  secs         : array of TCtSector; //In the order they are on the track
 end;
 TCtTrackList = array of TCtTrack;
 //Commodore TAP: a block of the tape (a file's header or data, with both its
 //copies, leader and trailer), or pulses that are not one (pauses, a loader
 //that is not known)
 TTapBlock = record
  kind  : Byte;          //tbRaw, tbPause, tbCBMHeader...
  data  : TDIByteArray;  //What it holds (without sync, checksum)
  good  : Boolean;       //Read without errors
  copies: Byte;          //CBM: copies found (1 or 2)
  ofs,                   //Where its pulses are in the TAP (from $14)
  len   : Cardinal;
  p1,pn : Integer;       //Its first pulse and how many
  raw   : TDIByteArray;  //Pulses made for it (a new block), when ofs=0
  fileno: Integer;       //File it belongs to, or -1
 end;
 TTapBlockList = array of TTapBlock;
 TTapCardinals = array of Cardinal;
 //CP/M discs (Spectrum +3, Amstrad CPC and PCW): the layout
 TCPMGeometry = record
  kind,cyls,heads,spt,secsize,firstid,sided,restrk,bls,dirblk,dirents,dsm,exm: Integer;
  wide: Boolean;
 end;
 //Spectrum/CPC tapes: a TZX block
 TZXBlk = record
  id      : Byte;
  raw     : TDIByteArray; //The whole block, as in a TZX
  data    : TDIByteArray; //The bytes recorded (flag, sync, checksums and all)
  body    : TDIByteArray; //What they hold, once decoded
  pause,pilot,sync1,sync2,bit0,bit1,pilotn,lastbits: Integer;
  kind    : Byte;
  good    : Boolean;
  fileno  : Integer;
  name    : String;
 end;
 TZXBlkList = array of TZXBlk;
const
 //Kinds of TAP block
 tbRaw=0; tbPause=1; tbCBMHeader=2; tbCBMData=3; tbTTHeader=4; tbTTData=5;
 tbZXHeader=6; tbZXData=7; tbZXOther=8; tbCPCHeader=9; tbCPCData=10;
type
//Type of file header for DSK
 TDSKHeaderType = (diNone,diSOFT968,diPLUS3DOS,diOther);
//Map or FAT type
 TMap = (diUndefinedMap,
         diADFSOldMap,diADFSNewMap,
         diAmigaOFS,diAmigaFFS{,
         diMaster512,diFAT12,diFAT16,diFAT32});
 //Directory Type
 TDirType = (diUnknownDir,
             diADFSOldDir,diADFSNewDir,diADFSBigDir,
             diAmigaDir,diAmigaCache);
//Define the records to hold the catalogue
 TDirEntry     = record     //Not all fields are used on all formats
  Parent,                   //Complete path for parent directory (ALL)
  Filename,                 //Filename (ALL)
  ShortFilename,            //Long Filename (DOS)
  Attributes,               //File attributes (ADFS/DFS/D64/D71/D81/AmigaDOS/DSK)
  Filetype,                 //Full name filetype (ADFS/D64/D71/D81)
  ShortFileType: String;    //Filetype shortname (ADFS/D64/D71/D81) or extension (DOS/DSK)
  LoadAddr,                 //Load Address (ADFS/DFS)
  ExecAddr,                 //Execution Address (ADFS/DFS)
  Length,                   //Total length (ALL)
  Side,                     //Side of disc of location of data (DFS)
  Track       : Cardinal;   //Track of location of data (D64/D71/D81)
  Sector,                   //Sector of disc of location of data (DFS/D64/D71/D81/AmigaDOS file)
                            //Sector of disc of location of header (AmigaDOS directory)
                            //Address of location of data (ADFS S/M/L/D)
                            //Indirect disc address of data (ADFS E/F/E+/F+)
  DirRef      : Integer;    //Reference to directory, if directory (ADFS/AmigaDOS)
  TimeStamp   : TDateTime;  //Timestamp (ADFS D/E/E+/F/F+)
  CreateTime  : TDateTime;  //Date and time created (DOS - 0 if not recorded)
  isDOSPart   : Boolean;    //This file is the DOS partition
  Sequence    : Byte;       //Sequence number for the file (ADFS S/M/L)
  UserNumber  : Byte;       //User number (DSK)
  Clusters    : array of Word;//Cluster numbers of where to find the file (DSK)
  HeaderType  : TDSKHeaderType;//Header type on file (DSK)
  LongLength  : Int64;      //Length, when it can be over 4 GB (CD/DVD/Blu-ray)
 end;
 TSearchResults =array of TDirEntry;

 //Define the records for an Acorn File Server password file
 type
  TUserAccount = record
   Username,
   Password   : String;
   FreeSpace  : Cardinal;
   System,
   Locked     : Boolean;
   BootOption,
   AccessLevel: Byte;
 end;
 TUserAccounts  =array of TUserAccount;

 //Define the record for a file entry in TSpark
 type
  TFileEntry = record
   LoadAddr,                 //Load Address
   ExecAddr,                 //Execution Address
   Length,                   //Uncompressed size
   Size,                     //Compressed size
   NumEntries,               //Number of directory entries
   Attributes,               //File attributes (hex)
   DataOffset : Cardinal;    //Where to find the data
   Filename,                 //RISC OS filename
   Parent,                   //RISC OS parent
   ArchiveName: String;      //Name (and path) in archive
   Directory  : Boolean;     //Is it a directory?
 end;

 //Class helper for XML documents
 type
  TXMLHelper = type helper for TXMLDocument
    procedure Add(name, value: String);
    function AsString: String;
    procedure ValidateName(var name: String);
  end;
 //General purpose procedures - globally accessible
 function AddTopBit(title:String):String;
 function AFSToDateTime(date: Word):TDateTime;
 procedure BBCtoWin(var f: String);
 function BCDToDec(BCD: Cardinal): Cardinal;
 function CompareString(S, mask: string; case_sensitive: Boolean): Boolean;
 function CreateXML(name: String): TXMLDocument;
 function DateTimeToAFS(timedate: TDateTime): Word;
 function DecToBCD(dec: Cardinal): Cardinal;
 function FilenameToASCII(s: String): String;
 function GetAttributes(attr: String;format: Word): String;
 function IsBitSet(v,b: Integer): Boolean;
 procedure ParseInf(output: TObject; line: String);
 procedure RemoveControl(var s: String);
 procedure RemoveSpaces(var s: String);
 procedure RemoveTopBit(var title: String);
 procedure RemoveTopBitKeepUTF8(var title: String);
 procedure ResetDirEntry(var Entry: TDirEntry);
 procedure ResetFileEntry(var fileentry: TFileEntry);
 procedure ValidateWinFilename(var f: String);
 procedure WintoBBC(var f: String);
 function PetToStr(const b: TDIByteArray): String;
 function StrToPet(s: String;maxlen: Integer=16): TDIByteArray;
 function PetGraphic(u: Cardinal): Integer;
 function PetNextChar(const s: String;var i: Integer): Cardinal;
 function PetPlainText(const s: String): String;
 //Commodore names shown in the shifted (lower case) character set: letters
 //swap case, and the graphics that are letters there become letters
var
 PetShifted: Boolean=False;
 function CDRMemoryName(addr: Integer): String;
 function CDRBasicLines(const b: TDIByteArray): Integer;
 function CDRHasSys(const b: TDIByteArray): Boolean;
 function CDRRelinkBasic(var b: TDIByteArray;addr: Integer): Boolean;
 //Some constants
 const
  //Major formats are 12 bits, with the minor format being the bottom 4 bits
  diAcornDFS   = $000;
  diAcornADFS  = $001;
  diCommodore  = $002;
  diSinclair   = $003;
  diAmiga      = $004;
  diAcornUEF   = $005;
  diMMFS       = $006;
  diAcornFS    = $007;
  diSpark      = $008;
  diSJMDFS     = $009;
  diDOSPlus    = $00A;
  diAcornRFS   = $00B;
  diISO        = $00C;
  diDragon     = $00D;
  diMSX        = $00E;
  diInvalidImg = $FFFF;//This doesn't have a minor format, so this is 16 bit
  diMaster512  = $01; //FATType
  diFAT12      = $12; //FATType
  diFAT16      = $16; //FATType
  diFAT32      = $32; //FATType
{  diADFSOldDir = $00; //FDirType
  diADFSNewDir = $01; //FDirType
  diADFSBigDir = $02; //FDirType
  diAmigaDir   = $10; //FDirType
  diAmigaCache = $11; //FDirType
  diUnknownDir = $FF; //FDirType }
  diFSMUnformat= $01;
  diFSMBlank   = $00;
  diFSMDir     = $FD;
  diFSMSystem  = $FE;
  diFSMUsed    = $FF;
  {$IFDEF CPU64}
  //Streamed (read-only) backend - windowed page cache
  diStreamPageSize  = $10000;     //64 KB per cache page
  diStreamPageCount = $40;        //Number of cache pages (~4 MB resident)
  diStreamThreshold = $80000000;  //2 GiB - default streamed-load size threshold
  {$ENDIF}

 //TSpark class definition
 type
  TSpark = Class
  private
  type
   TFileList = array of TFileEntry;
   TProgressProc = procedure(Sender: TObject;const Fupdate: Double) of Object;
   private
   Fcache,                     //Data cache for receiving uncompressed file
   Fbuffer     : TDIByteArray; //Buffer to hold the archive
   ZipFilename : String;       //Filename of the archive
   FIsSpark    : Boolean;      //Is it a valid !Spark archive?
   FIsPack     : Boolean;      //Is it a valid !Pack archive?
   FFileList   : TFileList;    //List of files in archive
   FProgress   : TProgressProc;//Progress feedback
   Fversion    : String;       //Version of this class
   FTimeOut    : Cardinal;     //Length of time out, in seconds
   FMaxDirEnt  : Integer;      //Maximum size of directory
   FBitLength  : Integer;      //Bit length (for LZW)
   //Private methods
   function ExtractFiles: TFileList;
   function ExtractSparkFiles: TFileList;
   function ExtractPackFiles: TFileList;
   procedure DoCreateOutZipStream(Sender: TObject; var AStream: TStream;
                                                      AItem: TFullZipFileEntry);
   procedure DoDoneOutZipStream(Sender: TObject; var AStream: TStream;
                                                      AItem: TFullZipFileEntry);
   function GetUncompressedSize: Cardinal;
   function IsItSpark: Boolean;
   function FindCL(var EoCL: Integer;var buffer: TDIByteArray): Integer;
   procedure UpdateCL(CL,EoCL: Cardinal; var buffer: TDIByteArray);
   function ExtractFileDataFromSpark(index: Integer):TDIByteArray;
   function ExtractFileDataFromPack(index: Integer):TDIByteArray;
   procedure SaveData;
   function FindEntry(path: String;matchpath: Boolean;var CLptr: Cardinal;
                      var dataptr: Cardinal;var LBuffer: TDIByteArray): Boolean;
   function RenameTheFile(oldpath, newpath: String): Boolean;
   function DeleteTheFile(filename: String):Boolean;
   function CombineZIP(files: array of String; outputfile: String): Boolean;
   procedure WriteSignature(header: Byte;var buffer: TDIByteArray;ptr: Cardinal=0);
   //Private constants
   const
    NewAtts  : array[0..7] of Char = ('R','W','L','D','r','w',' ',' ');
    clsig    : array[0..3] of Byte = ($50,$4B,$01,$02);
    headersig: array[0..3] of Byte = ($50,$4B,$03,$04);
    eoclsig  : array[0..3] of Byte = ($50,$4B,$05,$06);
    spansig  : array[0..3] of Byte = ($50,$4B,$07,$08);//Added for completeness
    ZIPCL    = 0;
    ZIPHeader= 1;
    ZIPEoCL  = 2;
    ZIPSpan  = 3;
  published
   //Published methods
   constructor Create(filename: String;blank: Boolean=false);
   constructor Create(stream: TStream); overload;
   function ExtractFileData(Index: Integer):TDIByteArray;
   procedure WriteFile(var filetozip: TFileEntry;var buffer: TDIByteArray);
   procedure CreateDirectory(path: String);
   function RenameFile(oldpath, newpath: String): Boolean;
   function UpdateLoadExecAddress(path: String;load, exec: Cardinal): Boolean;
   function UpdateAttributes(path: String; attributes: Word): Boolean;
   function DeleteFile(filename: String):Boolean;
   procedure RISCOSFilename(path: String;addroot: Boolean;var filename: String;
                                                            var parent: String);
   procedure SwapDirSep(var path: String);
   function ConvertAttribute(attr: Byte): String;
   function ConvertAttribute(attr: String): Byte; overload;
   function Validate: Boolean;
   //Published properties
   property IsSpark:           Boolean       read IsItSpark;
   property FileList:          TFileList     read FFileList;
   property UncompressedSize:  Cardinal      read GetUncompressedSize;
   property ProgressIndicator: TProgressProc write FProgress;
   property Version:           String        read Fversion;
   property TimeOut:           Cardinal      read FTimeOut write FTimeOut;
   property MaxDirEnt:         Integer       read FMaxDirEnt;
  public
   destructor Destroy; override;
  end;

//DiscImage class definition
type
 TDiscImage    = Class
 private
  type
  //Free space map
  TTrack = array of TDIByteArray; //TDIByteArray representing the sectors
  TSide  = array of TTrack;       //Sides
  //Directories
  TDir          = record
   Directory,                       //Directory name (ALL)
   Title       : String;            //Directory title (DFS/ADFS)
   Entries     : array of TDirEntry;//Entries
   Sequence,                        //Master Sequence Number (DFS/ADFS S/M/L)
   ErrorCode   : Byte;              //Used to indicate error for broken directory (ADFS)
   Deleted,                         //Used to indicate if this directory has been deleted
   Broken,                          //Flag if directory is broken (ADFS)
   Locked,                          //Flag if disc is locked (MMFS)
   BeenRead,                        //Flag if directory has been reed in
   DOSPartition,                    //Is this in the DOS Plus partition? (ADFS/DOS Plus)
   AFSPartition: Boolean;           //Is this in the AFS partition? (ADFS/AFS)
   Sector,                          //Where is this directory located (same as TDirEntry)
   ParentSector,                    //Where is the parent directory located?
   Length,                          //How big is the directory (same as TDirEntry)
   Partition   : Cardinal;          //Which partition (side) is this on?
   Parent      : Integer;           //What is the TDir reference of the parent (-1 if none)
  end;
  //Collection of directories
  TDisc         = array of TDir;
  //For use with ISO images
  TISOVolDes = record
   VDType      : Byte;
   Offset      : Cardinal;
   SystemID    : String;
   VolumeID    : String;
   Size        : Cardinal;
   Joilet      : Byte;
   NumDiscs    : Cardinal;
   DiscNum     : Cardinal;
   BlckSize    : Cardinal;
   PathSize    : Cardinal;
   PathTbl     : array[0..1] of Cardinal;
   oPathTbl    : array[0..1] of Cardinal;
   RootOffset  : Cardinal;
   RootLength  : Cardinal;
   VolSetID    : String;
   PublisID    : String;
   DataPrID    : String;
   AppID       : String;
   CopyID      : String;
   AbstID      : String;
   BibliID     : String;
   DateCre     : TDateTime;
   DateMod     : TDateTime;
   DateExp     : TDateTime;
   DateUse     : TDateTime;
  end;
  //For use with DSK images
  TDSKSector = record
   ID        : Byte;
   Size      : Word;
   Offset    : Cardinal;
  end;
  //For use with DSK images
  TDSKTrack = record
   Sectors   : array of TDSKSector;
   Offset    : Cardinal;
   Size      : Word;
   Number    : Byte;
   Side      : Byte;
   Filler    : Byte;
   Sector    : Word;
   Boot      : Boolean;
   BootSize  : Byte;
   Valid     : Boolean;
  end;
  //For use with DSK images
  TDSKImage = record
   Reserved   : array[0..1] of Integer;
   NumTracks  : Word;
   Sides      : Byte;
   Tracks     : array of TDSKTrack;
   Capacity   : Cardinal;
   Used       : Cardinal;
   DataAreas  : Byte;
   NumBlocks  : Word;
  end;
  //Partitions - this is used to keep track of each partition details
  TPartition    = record               //Details about the partition
   RootRef         : Integer;          //Directory reference of the root
   RootName        : String;           //Name of the root
   RootAddress     : Cardinal;         //Root address (not fragment)
   RootFragment    : Cardinal;         //Root indirect address (Acorn ADFS New)
   RootSize        : Cardinal;         //Size of the root
   DirSep          : Char;             //Directory separator
   Format          : Word;             //Format of this partition, can be different to the format of the container
   FreeSpace       : QWord;            //Amount of free space in bytes
   TotalSize       : QWord;            //Size of the partition in bytes
   Name            : String;           //Partition Title
   FreeSpaceMap    : TSide;            //Free Space Map - might need to be TTrack
   BootOption      : Byte;             //Boot option
   Map             : TMap;             //Old/New Map flag (Acorn ADFS) OFS/FFS (Amiga)
   DirType         : TDirType;         //Directory Type (Acorn ADFS/Amiga)
  end;
  //Partitions
  TPartitions   = array of TPartition;
  //Fragment
  TFragment     = record        //For retrieving the ADFS E/F fragment information
   {$IFDEF CPU64}
   Offset       : Int64;
   {$ENDIF}
   {$IFDEF CPU32}
   Offset,
   {$ENDIF}
   Length,
   Zone         : Cardinal;
  end;
  //To collate fragments (ADFS/CDR/Amiga/AFS)
  TFragmentArray= array of TFragment;
  //A DOS partition found in an MBR partition table (hard disc images)
  TDOSMBRPart   = record
   Offset,                      //Where the partition starts in the image
   Size         : Cardinal;     //Size of the partition, in bytes
   PType        : Byte;         //Partition type
   Logical      : Boolean;      //Logical drive inside an extended partition?
   Amiga        : Boolean;      //An AmigaDOS partition (Rigid Disk Block)
   Name         : String;       //  its name (DH0...)
   Reserved     : Cardinal;     //  its reserved (boot) blocks
  end;
  //Amiga: addresses in the image, and lists of blocks
  TAmAddr       = {$IFDEF CPU64}Int64{$ELSE}Cardinal{$ENDIF};
  TAmBlocks     = array of Cardinal;
  TDgInts       = array of Integer;
  //A file on an MSX or Dragon tape
  TCasFile      = record
   Name         : String;
   Kind         : Byte;         //0 a block of its own, 1 BASIC, 2 ASCII/data, 3 binary
   Data         : TDIByteArray;
   First,Count  : Integer;      //Its blocks on the tape
   Load,Exec    : Cardinal;
   Ascii,Gaps   : Boolean;      //Dragon: the flags of the name block
   Raw          : Byte;         //Dragon: the type of a block of its own
  end;
  {$IFDEF CPU64}
  //A single resident page of the streamed (read-only) backend cache
  TDIPage       = record
   Tag          : Int64;        //Page-aligned file offset, -1 when the slot is empty
   LastUse      : QWord;        //FPageClock value when last accessed (for LRU eviction)
   Data         : TDIByteArray; //diStreamPageSize bytes of image data
  end;
  {$ENDIF}
  //Provides feedback
  TProgressProc = procedure(Fupdate: String) of Object;
 private
  FOptImg     : TODImage;
  FOptVol     : TODVolume;
  FOptDirs    : array of TODNode;
  FOptNodes   : array of array of TODNode;
  FOptKind    : Integer;
  FOptModified: Boolean;
  FOptByteBuf : TDIByteArray;
  FOptByteLBA : Int64;
  FDisc         : TDisc;        //Container for the entire catalogue
  FDOSBootSector: String;       //The DOS boot sector (to see which files it loads)
  FPartitions   : TPartitions;  //Partition details
  Fdata         : TDIByteArray; //Container for the image to be loaded into
  {$IFDEF CPU64}
  //Streamed (read-only) backend - used when the image is too large for RAM - 64 bit CPU only
  FStreamed     : Boolean;      //True when the image is served from the file on demand
  FBackStream   : TFileStream;  //Backing file, kept open for the image lifetime
  FBackSize     : Int64;        //Authoritative image length when streamed
  FBackTemp     : String;       //Temp file to delete on close ('' if none)
  FPageCache    : array of TDIPage; //Windowed read-through cache (streamed mode)
  FPageClock    : QWord;        //Monotonic counter driving LRU eviction
  FStreamThreshold: Int64;      //Size at/above which images are streamed (0=never)
  {$ENDIF}
  FDSD,                         //Double sided flag (Acorn DFS)
  FBootBlock,                   //Is disc an AmigaDOS Kickstart?
  Fupdating,                    //Has BeginUpdate been called?
  FAFSPresent,                  //Is there an AFS partition present? (ADFS)
  FDOSPresent,                  //Is there a DOS Plus partition present? (ADFS)
  FSparkAsFS,                   //Deal with Spark archives as a filing system
  FDFSzerosecs,                 //Allow zero length disc images for DFS?
  FDFSAllowBlank,               //Allow blank filenames
  FDFSBeyondEdge,               //Check for files going beyond the DFS disc edge
  FAddImpliedAttributes,        //Add 'RW' to the inf file for DFS/CFS/RFS
  FDOSVolInRoot,                //Volume name is stored in the root (DOS)
  FScanSubDirs,                 //Scan sub directories on opening (ADFS/Amiga/DOS/Spark)
  FOpenDOSPart,                 //Open DOS Partitions on ADFS
  FcreateDSC,                   //Create *.dsc files with ADFS hard drives
  FAppendFiletype,              //Append the filetype to files when exporting
  FDOSUseSFN,                   //Use short filenames, even if there are long filenames (DOS)
  FDOSBadLFN,                   //A long filename with a path in it was found (DOS)
  FHasDirs      : Boolean;      //Format is directory capable
  FTapNames     : TDIByteArrayList; //Commodore TAP: files decoded from the tape
  FTapDatas     : TDIByteArrayList;
  FTapLost      : Integer;      //Commodore TAP: blocks that could not be read
  FTapTypes     : TDIByteArray; //Commodore TAP: file types (1 SEQ, 2 PRG)
  FTapEnc       : TDIByteArray; //  and how they are recorded (1 ROM, 2 Turbo Tape)
  FTapHdrType   : TDIByteArray; //  and their header type byte
  FTapBlocks    : TTapBlockList;//  the blocks of the tape
  FTapCyc       : TTapCardinals;//  length of each pulse (cycles) (whole waves)
  FTapPOfs      : TTapCardinals;//  where each pulse is in the file
  FCtKind       : Byte;         //Opened from a container: 0 none, 1 IMD, 2 TD0, 3 CFI, 4 G64
  FG64Orig      : TDIByteArray; //G64: the file as it was opened
  FG64Pos       : array of array of Integer; //  where the data block of each sector is (bits)
  FCtTracks     : TCtTrackList; //Tracks and sectors of that container
  FCtComment    : String;       //IMD/TD0 comment
  FCtRawLen     : Int64;        //Length of the raw image made from it
  FCtTrackLen   : Cardinal;     //CFI: bytes in a track
  FCtUnknown    : Boolean;      //A floppy whose filing system is not known
  FCtDamaged    : Boolean;      //The container file is damaged or ends early
  FDOSVolEntry  : Integer;      //Position of the volume name in the root (DOS)
  FDOSPartList  : array of TDOSMBRPart;//DOS partitions found in an MBR
  FDOSPartChoice: Integer;      //Which of those partitions is open
  FMSX          : Boolean;      //A DOS disc from an MSX (MSX-DOS)
  FDgBase       : Cardinal;     //Dragon: where sector 0 is in the image
  FDgTracks,                    //  tracks
  FDgSPT        : Byte;         //  sectors a track (18, or 36 double sided)
  FDgVDK        : Boolean;      //  a VDK image (with a header)
  FCasFiles     : array of TCasFile;//MSX and Dragon tapes
  FCasBad       : Integer;      //  Dragon blocks with a bad checksum
  FAmBase       : TAmAddr;      //Amiga: where the open partition starts
  FAmBlocks,                    //  how many blocks it has
  FAmRes,                       //  reserved blocks at its start
  FAmRoot       : Cardinal;     //  its root block
  FAmDosType    : Byte;         //  DOS\0 to DOS\7
  FAmRDB        : Boolean;      //  a hard disc with a Rigid Disk Block
  FAmBitmap     : array of Boolean;//  free blocks
  FAmBmBlocks   : TAmBlocks;    //  the bitmap blocks
  FAmNewType    : Byte;         //  file system for new images (DOS\0 to DOS\5)
  secsize,                      //Sector Size
  bpmb,                         //Bits Per Map Bit (Acorn ADFS New)
  dosalloc,                     //Allocation Unit (DOS Plus)
  nzones,                       //Number of zones (Acorn ADFS New)
  Fafsroot,                     //Root address of the AFS root partition
  Fdosroot,                     //Root address of the DOS Plus root partition
  afshead,                      //Address of the AFS header
  afshead2,                     //Address of the AFS header copy
  doshead,                      //Address of the DOS Plus header, if exists
  doshead2,                     //Address of the backup DOS header, if exists (FAT32)
  dosmap,                       //Address of the DOS Plus FAT
  dosmap2,                      //Address of the second DOS Plus FAT (if applicable)
  bootmap,                      //Offset of the map (Acorn ADFS)
  zone_spare,                   //Spare bits between zones (Acorn ADFS New)
  format_vers,                  //Format version (Acorn ADFS New)
  afsroot_size,                 //Size of the AFS Root directory
  dosroot_size,                 //Size of the DOS Plus Root directory
  cluster_size,                 //Size of a DOS cluster
  DOSBlocks,                    //Size of a DOS partition in blocks
  disc_id,                      //Disc ID (Acorn ADFS)
  emuheader,                    //Allow for any headers added by emulators
  namesize,                     //Size of the name area (Acorn ADFS Big Dir)
  brokendircount,               //Number of broken directories (ADFS)
  FMaxDirEnt    : Cardinal;     //Maximum number of directory entries in image
  DOSFATSize,                   //Size of DOS Plus FAT in blocks
  DOSResSecs,                   //Number of reserved blocks
  FISOFormat,                   //Format of the ISO internal image
  FFormat       : Word;         //Format of the image
  FDirID,                       //ADFS Directory ID (1=Hugo, 2=Nick, 3=SBPr/oven)
  FForceInter,                  //What to do about ADFS L/AFS Interleaving
  Finterleave,                  //Interleave method (1=seq,2=int,3=mux)
  secspertrack,                 //Number of sectors per track
  heads,                        //Number of heads (Acorn ADFS New)
  density,                      //Density (Acorn ADFS New)
  idlen,                        //Length of fragment ID in bits (Acorn ADFS New)
  skew,                         //Head skew (Acorn ADFS New)
  lowsector,                    //Lowest sector number (Acorn ADFS New)
  disctype,                     //Type of disc
  share_size,                   //Share size (Acorn ADFS New)
  big_flag,                     //Big flag (Acorn ADFS New)
  FATType,                      //FAT Type - 12: FAT12, 16: FAT16, 32: FAT32
  DOSVersion,                   //Version of DOS being used (0, $28 or $29)
  NumFATs       : Byte;         //Number of FATs in a DOS Plus image
  FCreator,
  Fcopyright,
  Fversion,
  dosrootname,                  //DOS Plus root name
  FLoadError,                   //Reason the last load failed (e.g. too large)
  imagefilename,                //Filename of the disc image
  FFilename     : String;       //Copy of above, but doesn't get wiped
  free_space_map: TSide;        //Free Space Map
  bootoption    : TDIByteArray; //Boot Option(s)
  FilesData     : array of TDIByteArray;//All the data for CFS or Spark files
  FProgress     : TProgressProc;//Used for feedback
  SparkFile     : TSpark;       //For reading in Spark archives
  FDSKImage     : TDSKImage;    //For reading in Sinclair/Amstrad DSK files
  FCPM          : TCPMGeometry; //  and the CP/M layout of the disc
  FZX           : TZXBlkList;   //Spectrum/CPC tapes: blocks
  FZXNames      : array of String;
  FZXDatas      : TDIByteArrayList;
  FZXTypes      : TDIByteArray;
  FZXP1,FZXP2   : TTapCardinals;
  ISOVolDes     : array of TISOVolDes;//ISO Volume Descriptors
  FBitmapIndex  : array of TFragmentArray;//Pre-built ADFS new-map lookup index
  FBitmapIndexValid: Boolean;              //True once FBitmapIndex is populated
  //Disc title for new images
  Fdisctitle,
  Fafsdisctitle,                //AFS has longer titles
  Famigadisctitle,              //Amiga has even longer titles
  Frfstitle,                    //ROM FS Header title
  Frfscopyright : String;       //Copyright string for ROM FS
  //Private methods 
  function FormatToExt: String;
  function FormatToString: String;
  function DirTypeToString: String;
  function DirTypeToString(part: Cardinal): String; overload;
  function EncodeString(input: String): String;
  function GeneralChecksum(offset,length,chkloc,start: Cardinal;
                                                      carry: Boolean): Cardinal;
  function GetCRC(var buffer: TDIByteArray): String;
  function GetCRC16(start,len: Cardinal;var buffer: TDIByteArray): Cardinal;
  function GetCRC16(start,len: Cardinal): Cardinal; overload;
  function GetDoubleSided: Boolean;
  function GetImageCrc: String;
  function GetMajorFormatNumber: Word;
  function GetMajorFormatNumber(part: Cardinal): Word; overload;
  function GetMD5(var buffer: TDIByteArray): String;
  function GetMinorFormatNumber: Byte;
  function GetMinorFormatNumber(part: Cardinal): Byte; overload;
  function GetRootAddress(part: Cardinal=0): Cardinal;
  function Inflate(filename: String): TDIByteArray;
  function InterleaveString: String;
  function ISOFormatToString: String;
  function MapTypeToString: String;
  function MapTypeToString(part: Cardinal): String; overload;
  procedure RemoveDirectory(dirref: Cardinal);
  procedure ResetVariables;
  procedure ResetDir(var Entry: TDir);
  procedure ResetPartition(var Entry: TPartition);
  function ROR13(v: Cardinal): Cardinal;
  function RISCOSToTimeDate(filedatetime: Int64): TDateTime;
  procedure SetDefaultAFSDiscTitle(ADiscTitle: String);
  procedure SetDefaultAmigaDiscTitle(ADiscTitle: String);
  procedure SetDefaultDiscTitle(ADiscTitle: String);
  procedure SetDefaultRFSTitle(ADiscTitle: String);
  procedure SetDefaultRFSCopyRight(ADiscTitle: String);
  function TimeDateToRISCOS(delphitime: TDateTime): Int64;
  procedure UpdateDirRef(dirref: Cardinal);
  procedure UpdateProgress(Fupdate: String);
  function VolumeSerialNumber: Cardinal;
  //Read and write routines (32 and 64 bit)
  function ReadBits(offset,start,length: Cardinal): Cardinal;
  function ReadString(ptr,term: Integer;control: Boolean=True): String;
  function ReadString(ptr,term: Integer;var buffer: TDIByteArray;
                                       control: Boolean=True): String; overload;
  procedure WriteString(str: String;ptr,len: Cardinal;pad: Byte);
  procedure WriteString(str: String;ptr,len: Cardinal;pad: Byte;
                                            var buffer: TDIByteArray); overload;
  procedure WriteBits(value,offset,start,length: Cardinal);
  procedure WriteBits(value,offset,start,length: Cardinal;
                                                buffer: TDIByteArray); overload;
  //Read and write routines (64 bit only)
  {$IFDEF CPU64}
  function Read32b(offset: Int64; bigendian: Boolean=False): Cardinal;
  function Read32b(offset: Int64; var buffer: TDIByteArray;
                                  bigendian: Boolean=False): Cardinal; overload;
  function Read24b(offset: Int64; bigendian: Boolean=False): Cardinal;
  function Read24b(offset: Int64; var buffer: TDIByteArray;
                                  bigendian: Boolean=False): Cardinal; overload;
  function Read16b(offset: Int64; bigendian: Boolean=False): Word;
  function Read16b(offset: Int64; var buffer: TDIByteArray;
                                      bigendian: Boolean=False): Word; overload;
  function ReadByte(offset: Int64): Byte;
  function ReadByte(offset: Int64; var buffer: TDIByteArray): Byte; overload;
  function ReadByteBackend(offset: Int64): Byte;
  function ShouldStream(filesize: Int64): Boolean;
  function OpenStreamed(filename: String): Boolean;
  procedure CloseStream;
  function FileStartsGZip(filename: String): Boolean;
  function SizeOfFile(filename: String): Int64;
  function CountGZipMembers(filename: String): Integer;
  function InflateGZipToFile(srcfile,destfile: String): Boolean;
  function DiscAddrToIntOffset(disc_addr: Int64): Int64;
  procedure Write32b(value:Cardinal;offset: Int64; bigendian: Boolean=False);
  procedure Write32b(value:Cardinal;offset: Int64; var buffer: TDIByteArray;
                                      bigendian: Boolean=False); overload;
  procedure Write24b(value:Cardinal;offset: Int64; bigendian: Boolean=False);
  procedure Write24b(value:Cardinal;offset: Int64; var buffer: TDIByteArray;
                                      bigendian: Boolean=False); overload;
  procedure Write16b(value: Word; offset: Int64; bigendian: Boolean=False);
  procedure Write16b(value: Word; offset: Int64; var buffer: TDIByteArray;
                                      bigendian: Boolean=False); overload;
  procedure WriteByte(value: Byte; offset: Int64);
  procedure WriteByte(value: Byte; offset: Int64;
                                            var buffer: TDIByteArray); overload;
  function GetDataLength: Int64;
  procedure SetDataLength(newlen: Int64);
  {$ENDIF}
  //Read and write routines (32 bit only)
  {$IFDEF CPU32}
  function Read32b(offset: Cardinal; bigendian: Boolean=False): Cardinal;
  function Read32b(offset: Cardinal; var buffer: TDIByteArray;
                                  bigendian: Boolean=False): Cardinal; overload;
  function Read24b(offset: Cardinal; bigendian: Boolean=False): Cardinal;
  function Read24b(offset: Cardinal; var buffer: TDIByteArray;
                                  bigendian: Boolean=False): Cardinal; overload;
  function Read16b(offset: Cardinal; bigendian: Boolean=False): Word;
  function Read16b(offset: Cardinal; var buffer: TDIByteArray;
                                      bigendian: Boolean=False): Word; overload;
  function ReadByte(offset: Cardinal): Byte;
  function ReadByte(offset: Cardinal; var buffer: TDIByteArray): Byte; overload;
  function DiscAddrToIntOffset(disc_addr: Cardinal): Cardinal;
  procedure Write32b(value,offset: Cardinal; bigendian: Boolean=False);
  procedure Write32b(value,offset: Cardinal; var buffer: TDIByteArray;
                                      bigendian: Boolean=False); overload;
  procedure Write24b(value,offset: Cardinal; bigendian: Boolean=False);
  procedure Write24b(value,offset: Cardinal; var buffer: TDIByteArray;
                                      bigendian: Boolean=False); overload;
  procedure Write16b(value:Word; offset: Cardinal; bigendian: Boolean=False);
  procedure Write16b(value:Word; offset: Cardinal; var buffer: TDIByteArray;
                                      bigendian: Boolean=False); overload;
  procedure WriteByte(value: Byte; offset: Cardinal);
  procedure WriteByte(value: Byte; offset: Cardinal;
                                            var buffer: TDIByteArray); overload;
  function GetDataLength: Cardinal;
  procedure SetDataLength(newlen: Cardinal);
  {$ENDIF}
  //ADFS Routines
  function ID_ADFS: Boolean;
  function ReadADFSDir(dirname: String; sector: Cardinal; p: Integer=0): TDir;
  function GetADFSDirID(Head: Boolean=True): String;
  function CalculateADFSDirCheck(sector: Cardinal): Byte;
  function CalculateADFSDirCheck(sector: Cardinal;
                                          buffer: TDIByteArray): Byte; overload;
  function NewDiscAddrToOffset(addr: Cardinal;
                                          offset: Boolean=True): TFragmentArray;
  procedure BuildADFSBitmapIndex;
  function OffsetToOldDiscAddr(offset: Cardinal): Cardinal;
  function ByteChecksum(offset,size: Cardinal;newmap: Boolean): Byte;
  function ByteChecksum(offset,size: Cardinal;newmap: Boolean;
                                      var buffer: TDIByteArray): Byte; overload;
  function ReadADFSDisc: Boolean;
  procedure ADFSFreeSpaceMap;
  procedure ADFSFillFreeSpaceMap(address: Cardinal;usage: Byte);
  function FormatADFSFloppy(minor: Byte): Boolean;
  procedure FormatOldMapADFS(disctitle: String);
  procedure FormatNewMapADFS(disctitle: String; ide: Boolean);
  function FormatADFSHDD(harddrivesize: Cardinal; newmap: TMap; dirtype:TDirType;
                                               ide,addheader: Boolean): Boolean;
  function UpdateADFSDiscTitle(title: String): Boolean;
  function UpdateADFSBootOption(option: Byte): Boolean;
  function ADFSGetFreeFragments(offset:Boolean=True;
                                          whichzone:Integer=-1): TFragmentArray;
  function WriteADFSFile(var file_details: TDirEntry;var buffer: TDIByteArray;
                         extend:Boolean=True): Integer;
  function ADFSFindFreeSpace(filelen: Cardinal;
                                          var fragid: Cardinal): TFragmentArray;
  function WriteFragmentedData(fragments: TFragmentArray;
                                             var buffer: TDIByteArray): Boolean;
  function ADFSAllocateFreeSpace(filelen,freeptr: Cardinal): Boolean;
  function ADFSAllocateFreeSpace(filelen,fragid: Cardinal;
                                  fragments: TFragmentArray): Boolean; overload;
  function ADFSSectorAlignLength(filelen: Cardinal;
                                             bpmbalign: Boolean=True): Cardinal;
  procedure ADFSCalcFileDate(var Entry: TDirEntry);
  function CreateADFSDirectory(var dirname,parent,attributes: String): Integer;
  procedure UpdateADFSCat(directory: String;newname: String='');
  function UpdateADFSFileAttributes(filename,attributes: String): Boolean;
  function ValidateADFSFilename(filename: String): String;
  function RetitleADFSDirectory(filename,newtitle: String): Boolean;
  function RenameADFSFile(oldfilename: String;var newfilename: String): Integer;
  procedure ConsolidateADFSFreeSpaceMap;
  procedure ConsolidateADFSFragments(fragid: Cardinal);
  function DeleteADFSFile(filename: String;
                         TreatAsFile:Boolean=False;extend:Boolean=True):Boolean;
  procedure ADFSDeAllocateFreeSpace(addr,len: Cardinal);
  procedure ADFSDeAllocateFreeSpace(addr: Cardinal); overload;
  function ExtractADFSFile(filename: String;var buffer: TDIByteArray): Boolean;
  function ExtractFragmentedData(fragments: TFragmentArray;
                            filelen: Cardinal;var buffer: TDIByteArray):Boolean;
  function MoveADFSFile(filename,directory: String): Integer;
  function ExtendADFSBigDir(dir: Cardinal;space: Integer;add: Boolean):Boolean;
  function ADFSBigDirSizeChange(dir,entry:Cardinal;extend:Boolean): Boolean;
  function ExtendADFSCat(dir: Cardinal;direntry: TDirEntry): Cardinal;
  procedure ReduceADFSCat(dir,entry: Cardinal);
  function FixBrokenADFSDirectories: Boolean;
  function FixADFSDirectory(dir,entry: Integer):Boolean;
  function ADFSGetHardDriveParams(Ldiscsize: Cardinal; bigmap,ide: Boolean;
                                 var Lidlen,Lzone_spare,Lnzones,Llog2bpmb,Lroot,
                                     Llog2secsize,Llowsec: Cardinal): Boolean;
  function UpdateADFSFileAddr(filename: String; newaddr: Cardinal;
                                                        load: Boolean): Boolean;
  function UpdateADFSFileType(filename:String;newtype:String):Boolean;
  function UpdateADFSTimeStamp(filename:String;newtimedate:TDateTime):Boolean;
  function ExtractADFSPartition(side: Cardinal): TDIByteArray;
  function GetADFSMaxLength(lastentry:Boolean): Cardinal;
  function ADFSReport(CSV: Boolean): TStringList;
  procedure ADFSUpdateMasterSequence(dir: Cardinal);
  procedure ADFSUpdateFileSequence(dir,entry: Cardinal);
  //Acorn FileStore Routines
  function ID_AFS: Boolean;
  procedure ReadAFSPartition;
  function ReadAFSDirectory(dirname: String; addr: Cardinal): TDir;
  function ExtractAFSFile(filename: String;var buffer: TDIByteArray): Boolean;
  function ReadAFSObject(offset: Cardinal): TDIByteArray;
  function GetAFSObjLength(offset: Cardinal): Cardinal;
  function GetAllocationMap: Cardinal;
  function GetAllocationMap(sector: Cardinal;
                                         var spt: Cardinal): Cardinal; overload;
  procedure ReadAFSFSM;
  function AFSGetFreeSectors(used: Boolean=False): TFragmentArray;
  function AFSAllocateFreeSpace(size :Cardinal;
              var fragments: TFragmentArray; addheader: Boolean=True): Cardinal;
  procedure AFSDeAllocateFreeSpace(addr: Cardinal);
  procedure FinaliseAFSL2Map;
  function FormatAFS(harddrivesize: Cardinal;afslevel: Byte): Boolean;
  procedure WriteAFSPartition(afsdisctitle: String;harddrivesize: Cardinal);
  function CreateAFSDirectory(dirname,parent,attributes: String): Integer;
  function ExtendAFSDirectory(sector: Cardinal):Cardinal;
  function CreateAFSPassword(Accounts: TUserAccounts): Integer;
  function ReadAFSPassword: TUserAccounts;
  function WriteAFSFile(var file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  function AFSAttrToByte(attr: String): Byte;
  procedure WriteAFSObject(offset: Cardinal;var buffer: TDIByteArray);
  function RenameAFSFile(oldname:String;var newname: String): Integer;
  procedure UpdateAFSDirectory(dirname: String);
  function ValidateAFSFilename(filename: String): String;
  function DeleteAFSFile(filename: String): Boolean;
  function RemoveAFSEntry(dir,entry: Cardinal): Boolean;
  function InsertAFSEntry(dir: Cardinal;file_details:TDirEntry): Integer;
  function MoveAFSFile(filename,directory: String): Integer;
  function UpdateAFSFileAddr(filename: String; newaddr: Cardinal;
                                                        load: Boolean): Boolean;
  function UpdateAFSTimeStamp(filename: String; newtimedate: TDateTime):Boolean;
  function UpdateAFSAttributes(filename,attributes: String): Boolean;
  function UpdateAFSDiscTitle(title: String): Boolean;
  function AddAFSPartition(size: Cardinal): Boolean;
  function AFSReport(CSV: Boolean): TStringList;
  //DFS and MMFS Routines
  function ID_DFS: Boolean;
  function ReadDFSDisc: Boolean;
  procedure DFSFreeSpaceMap;
  function IsWatford(s: Integer): Boolean;
  function ConvertDFSSector(address,side: Integer): Integer;
  function WriteDFSFile(var file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  procedure UpdateDFSCat(side: Integer);
  function ValidateDFSFilename(filename: String): String;
  function RenameDFSFile(oldfilename: String;var newfilename: String):Integer;
  function DeleteDFSFile(filename: String):Boolean;
  function UpdateDFSFileAttributes(filename,attributes: String): Boolean;
  function FormatDFS(minor,tracks: Byte): Boolean;
  function UpdateDFSDiscTitle(title: String;side: Byte): Boolean;
  function UpdateDFSBootOption(option,side: Byte): Boolean;
  function ExtractDFSFile(filename: String;var buffer: TDIByteArray): Boolean;
  function UpdateDFSFileAddr(filename: String; newaddr: Cardinal;
                                                         load: Boolean):Boolean;
  function ExtractDFSPartition(side: Cardinal): TDIByteArray;
  function AddDFSBlankSide(tracks: Byte): Boolean;
  function AddDFSSide(var buffer: TDIByteArray): Boolean;
  function AddDFSSide(filename: String): Boolean; overload;
  function MoveDFSFile(filename,directory: String): Integer;
  function DFSReport(CSV: Boolean): TStringList;
  procedure DFSUpdateSequence(side: Integer);
  //Commodore 1541/1571/1581 Routines
  function ID_CDR: Boolean;
  function ConvertDxxTS(format,track,sector: Integer): Integer;
  function ReadCDRDisc: Boolean;
  function FormatCDR(minor: Byte): Boolean;
  procedure CDRFreeSpaceMap;
  function UpdateCDRDiscTitle(title: String): Boolean;
  function ExtractCDRFile(filename: String; var buffer:TDIByteArray): Boolean;
  function WriteCDRFile(var file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  function RenameCDRFile(oldfilename: String;var newfilename: String):Integer;
  function DeleteCDRFile(filename: String):Boolean;
  function UpdateCDRFileAttributes(filename,attributes: String): Boolean;
  function CDRUsedSlots(d: Integer): TCDRList;
  function CreateCDRDirectory(dirname,parent,attributes: String): Integer;
  function CDRReport{(CSV: Boolean)}: TStringList;
  //Commodore helpers
  function CDRKind: Byte;
  function CDRTracks: Integer;
  function CDRSecs(t: Integer): Integer;
  function CDROff(t,s: Integer): Cardinal;
  function CDRValidTS(t,s: Integer): Boolean;
  function CDRSysTrack(d: Integer): Integer;
  procedure CDRDirRange(d: Integer;var first,last: Integer);
  function CDRBamPtr(d,t: Integer;var cnt,bits: Cardinal): Boolean;
  function CDRBamFree(d,t,s: Integer): Boolean;
  procedure CDRBamSet(d,t,s: Integer;used: Boolean);
  function CDRTrackAllFree(d,t: Integer): Boolean;
  function CDRDirFreeBlocks(d: Integer): Integer;
  function CDRDirSlots(d: Integer): TCDRList;
  function CDRFindSlot(d: Integer;const E: TDirEntry): Integer;
  function CDRNewSlot(d: Integer): Integer;
  function CDRIsPartition(d,t,s,blocks: Integer): Boolean;
  procedure CDRReadDir(d: Integer);
  function CDRChain(t,s: Integer;var len: Cardinal): TCDRList;
  function CDRAllocate(d,blocks: Integer): TCDRList;
  function CDRGrowPartition(d,tracks: Integer): Boolean;
  function CDREntryOf(d: Integer;var pd,pe: Integer): Boolean;
  procedure CDRWritePartition(T,ntracks: Integer;const name: TDIByteArray);
  procedure CDRRemoveTree(d: Integer);
  //Commodore T64 tape files
  function CDRIsTape: Boolean;
  function ID_T64: Boolean;
  procedure CDRReadTape;
  function CDRTapeParse(var names,datas: TDIByteArrayList;var types: TDIByteArray): Integer;
  procedure CDRTapeStore(const names,datas: TDIByteArrayList;const types: TDIByteArray);
  //Floppy image containers: ImageDisk (IMD), Teledisk (TD0) and FDCOPY (CFI)
  procedure CtClear;
  function CtDecode(filename: String): Boolean;
  function CtDecodeIMD: Boolean;
  function CtDecodeTD0: Boolean;
  function CtDecodeCFI: Boolean;
  function CtDecodeG64: Boolean;
  procedure CtAssemble;
  function CtGeometry(var tracks: TCtTrackList;var tracklen: Cardinal): Boolean;
  procedure CtCheckUnknown;
  function CtGuessDOS(var shift: Boolean): Integer;
  function CtEncodeIMD: TDIByteArray;
  function CtEncodeCFI: TDIByteArray;
  function CtEncodeG64: TDIByteArray;
  //Commodore TAP files (raw tape)
  function CDRIsTap: Boolean;
  function ID_TAP: Boolean;
  procedure CDRReadTap;
  procedure TapPulseList;
  procedure TapDecode;
  function TapSerialise(const cyc: TTapCardinals): TDIByteArray;
  function TapEncodeCBM(const data: TDIByteArray;leader: Integer;
                        pause: Integer;platform: Byte): TTapBlock;
  function TapEncodeTT(const data: TDIByteArray;header: Boolean): TTapBlock;
  function TapFileBlocks(const name,data: TDIByteArray;typ,enc,htype: Byte): TTapBlockList;
  procedure TapRebuild(const blocks: TTapBlockList);
  function CDRTapParse(var names,datas: TDIByteArrayList;var types: TDIByteArray): Integer;
  procedure CDRTapStore(const names,datas: TDIByteArrayList;const types: TDIByteArray);
  function CDRReplaceData(filename: String;const buffer: TDIByteArray): Boolean;
  //Sinclair Spectrum +3/Amstrad Routines
  function ID_Sinclair: Boolean;
  function ReadSinclairDisc: Boolean;
  function ConvertDSKAttributes(ReadOnly,Hidden,Archive,Deleted:Boolean):String;
  procedure DSKParse;
  function DSKSector(cyl,head,id: Integer): Int64;
  function CPMSec(n: Integer): Int64;
  function CPMBlockByte(blk,b: Integer): Int64;
  function CPMGuess: Boolean;
  function CPMEntryOfs(e: Integer): Int64;
  function CPMHeader(const b: TDIByteArray;out len: Cardinal): TDSKHeaderType;
  function CPMSplitName(fn: String;var user: Byte;var nm,ex: String): Boolean;
  function CPMEntryIs(ofs: Int64;const E1: TDirEntry): Boolean;
  //Spectrum and CPC tapes
  function ZXIsTape: Boolean;
  function ID_ZXTape: Boolean;
  procedure ZXParse;
  procedure ZXDecode;
  function ZXReadTape: Boolean;
  function ZXNameUsed(const name: String;upto: Integer): Boolean;
  function ZXStdBlock(const d: TDIByteArray;pause: Integer): TZXBlk;
  function ZXCPCRecord(sync: Byte;const payload: TDIByteArray;pause: Integer): TZXBlk;
  function ZXFileBlocks(const name: String;const data: TDIByteArray;typ: Byte;p1,p2: Cardinal): TZXBlkList;
  procedure ZXRebuild(const blocks: TZXBlkList);
  procedure ZXStore(const names: array of String;const datas: TDIByteArrayList;const types: TDIByteArray;const p1s,p2s: array of Cardinal);
  procedure ZXLists(var names: TStringArray;var datas: TDIByteArrayList;var types: TDIByteArray;var p1s,p2s: TTapCardinals);
  function ZXEntry(filename: String): Integer;
  function ZXWriteFile(file_details: TDirEntry;var buffer: TDIByteArray): Integer;
  function ZXRenameFile(oldfilename: String;var newfilename: String): Integer;
  function ZXDeleteFile(filename: String): Boolean;
  function ZXExtractFile(filename: String;var buffer: TDIByteArray): Boolean;
  function ZXNewTape(kind: Byte): Boolean;
  function ZXPulses(i: Integer): TTapCardinals;
  function ZXBlockAsTap(i: Integer): TDIByteArray;
  function ZXDeleteBlock(i: Integer): Boolean;
  function ZXMoveBlock(i,dir: Integer): Boolean;
  function ZXInsertData(i: Integer;const data: TDIByteArray;header: Boolean): Boolean;
  function ZXInsertTape(i: Integer;const tape: TDIByteArray): Boolean;
  function ZXCompact(orphans,unknown: Boolean;maxpause: Double): Integer;
  function FormatSpectrum(minor: Byte): Boolean;
  function WriteSpectrumFile(file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  function RenameSpectrumFile(oldfilename: String;
                                               var newfilename: String):Integer;
  function DeleteSinclairFile(filename: String):Boolean;
  function UpdateSinclairFileAttributes(filename,attributes: String): Boolean;
  function UpdateSinclairDiscTitle(title: String): Boolean;
  function ExtractSpectrumFile(filename:String;var buffer:TDIByteArray):Boolean;
  //Commodore Amiga Routines
  function AmAddr(b: Cardinal): TAmAddr;
  function AmRead(b: Cardinal): TDIByteArray;
  procedure AmWrite(b: Cardinal;var buf: TDIByteArray;sumat: Integer=$14);
  function AmBlockOK(const buf: TDIByteArray): Boolean;
  procedure AmSetTime(var buf: TDIByteArray;off: Integer;t: TDateTime);
  function AmGetName(const buf: TDIByteArray): String;
  procedure AmPutName(var buf: TDIByteArray;name: String);
  function AmTimeAt(const buf: TDIByteArray): Integer;
  function AmIntl: Boolean;
  function AmDirCache: Boolean;
  function AmLongNames: Boolean;
  function AmUpper(c: Byte): Byte;
  function AmSame(a,b: String): Boolean;
  procedure AmScanRDB;
  function AmDataBlocks(hdr: Cardinal;var exts: TAmBlocks): TAmBlocks;
  procedure AmLoadBitmap;
  procedure AmSaveBitmap;
  function AmFreeBlocks: Cardinal;
  function AmAlloc(near: Cardinal): Cardinal;
  procedure AmFree(b: Cardinal);
  procedure AmLink(dirblk,hdr: Cardinal);
  function AmUnlink(dirblk,hdr: Cardinal): Boolean;
  function AmDirHeaders(dirblk: Cardinal): TAmBlocks;
  procedure AmRebuildCache(dirblk: Cardinal);
  procedure AmTouch(dirblk: Cardinal);
  procedure AmFinish;
  function AmDirBlock(path: String;var dir: Cardinal): Cardinal;
  function AmCanWrite: Boolean;
  function ID_Amiga: Boolean;
  function ReadAmigaDisc: Boolean;
  function ReadAmigaDir(dirname: String; offset: Cardinal): TDir;
  function AmigaBootChecksum(offset: Cardinal): Cardinal;
  function AmigaChecksum(offset: Cardinal): Cardinal;
  function ExtractAmigaFile(filename: String; var buffer: TDIByteArray):Boolean;
  function ExtractAmigaData(sector,filelen: Cardinal;
                                             var buffer: TDIByteArray): Boolean;
  function FormatAmigaFDD(minor: Byte): Boolean;
  function FormatAmigaHDD(harddrivesize: Cardinal): Boolean;
  procedure FormatAmiga(size: Cardinal);
  function WriteAmigaFile(var file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  function CreateAmigaDirectory(var dirname,parent,attributes: String): Integer;
  function RenameAmigaFile(oldfilename: String;var newfilename: String):Integer;
  function DeleteAmigaFile(filename: String):Boolean;
  function UpdateAmigaFileAttributes(filename,attributes: String): Boolean;
  function UpdateAmigaDiscTitle(title: String): Boolean;
  function MoveAmigaFile(filename,directory: String): Integer;
  procedure ReadAmigaFSM;
  procedure AmigaFillFreeSpaceMap(address: Cardinal;usage: Byte);
  procedure ToAmigaTime(time: TDateTime;var days,mins,ticks: Cardinal);
  function FromAmigaTime(days, mins, ticks: Cardinal): TDateTime;
  function AmigaIntToStrAttr(attr: Cardinal): String;
  function AmigaStrToIntAttr(attr: String): Cardinal;
  function AmigaCalculateHashValue(filename: String): Cardinal;
  function UpdateAmigaTimeStamp(filename: String;
                                               newtimedate: TDateTime): Boolean;
  procedure ValidateAmigaFile(var filename: String);
  function AmigaReport{(CSV: Boolean)}: TStringList;
  //Dragon 32/64 DragonDOS Routines
  function DgLSNAddr(lsn: Cardinal): Cardinal;
  function DgDirLSN: Cardinal;
  function DgEntAddr(n: Integer): Cardinal;
  function ID_Dragon: Boolean;
  function DgChain(first: Integer): TDgInts;
  function DgExtents(first: Integer;var lastbytes: Integer): TDgInts;
  function DgFileLength(first: Integer): Cardinal;
  function DgName(n: Integer): String;
  function ReadDragonDisc: Boolean;
  procedure ReadDragonFSM;
  function DgIsFree(lsn: Cardinal): Boolean;
  procedure DgSetFree(lsn: Cardinal;isfree: Boolean);
  procedure DgBackup;
  function ExtractDragonFile(filename: String;var buffer: TDIByteArray;
                             limit: Cardinal=0): Boolean;
  procedure DgSplitName(name: String;var nm,ex: String);
  procedure DgPutName(n: Integer;const nm,ex: String);
  function DgFreeEntry(from: Integer): Integer;
  procedure DgTakeEntry(n: Integer);
  function DgFreeSectors: Cardinal;
  function DgSystemLSN(lsn: Cardinal): Boolean;
  function DgAllocate(hint: Integer;var lsn,count: Cardinal): Boolean;
  function WriteDragonFile(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
  function DeleteDragonFile(filename: String): Boolean;
  function RenameDragonFile(oldfilename: String;var newfilename: String): Integer;
  function UpdateDragonFileAttributes(filename,attributes: String): Boolean;
  function FormatDragon(minor: Byte): Boolean;
  function DragonReport: TStringList;
  procedure DgSetVDK(vdk: Boolean);
  //MSX and Dragon tapes
  function CasIsMSX: Boolean;
  function CasIsTape: Boolean;
  procedure CasMSXBlocks(var blocks: TDIByteArrayList);
  procedure CasDragonBlocks(var blocks: TDIByteArrayList);
  function ID_Cas: Boolean;
  procedure CasDecode;
  function CasFileData(i: Integer): TDIByteArray;
  function ReadCasTape: Boolean;
  function FileExistsInTape(const name: String;upto: Integer): Boolean;
  function CasIndex(filename: String): Integer;
  function ExtractCasFile(filename: String;var buffer: TDIByteArray): Boolean;
  procedure CasRebuild;
  function WriteCasFile(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
  function DeleteCasFile(filename: String): Boolean;
  function RenameCasFile(oldfilename: String;var newfilename: String): Integer;
  function FormatCas(msx: Boolean): Boolean;
  function CasReport: TStringList;
  //Acorn CFS Routines
  function ID_CFS: Boolean;
  function ReadUEFFile: Boolean;
  function CFSBlockStatus(status: Byte): String;
  function CFSTargetMachine(machine: Byte): String;
  function ExtractCFSFile(entry: Integer; var buffer:TDIByteArray): Boolean;
  procedure WriteUEFFile(filename: String; uncompress: Boolean=False);
  function FormatCFS: Boolean;
  function DeleteCFSFile(entry: Cardinal): Boolean;
  function UpdateCFSAttributes(entry: Cardinal; attributes:String): Boolean;
  function MoveCFSFile(entry: Cardinal;dest: Integer): Integer;
  function CopyCFSFile(entry: Cardinal;dest: Integer): Integer;
  function WriteCFSFile(var file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  function RenameCFSFile(entry: Cardinal; newfilename: String): Integer;
  function UpdateCFSFileAddr(entry,newaddr: Cardinal; load: Boolean): Boolean;
  //Acorn RFS Routines
  function ID_RFS: Boolean;
  function ValidRFSHeader(ptr: Cardinal;cfs: Boolean=False): Boolean;
  function ReadRFSImage: Boolean;
  procedure AdjustRFSOffsets(base: Cardinal);
  function FormatRFS: Boolean;
  function FormatRFS(title: String): Boolean; overload;
  function FormatRFS(title,copyright: String): Boolean; overload;
  function FormatRFS(title,copyright,version: String): Boolean; overload;
  function FormatRFS(title,copyright,version: String;binvers: Byte): Boolean; overload;
  function WriteRFSHeader(title,copyright,version: String;binvers: Byte): Cardinal;
  function ExtractRFSFile(entry: Integer;var buffer:TDIByteArray):Boolean;
  function WriteRFSFile(var file_details: TDirEntry;var buffer: TDIByteArray;
                                                   insert: Integer=-1): Integer;
  function DeleteRFSFile(entry: Cardinal): Boolean;
  procedure RFSReAdjustPointers(filepos: Cardinal;diff: Integer);
  function MoveRFSFile(entry: Cardinal;dest: Integer): Integer;
  function CopyRFSFile(entry: Cardinal;dest: Integer): Integer;
  function RenameRFSFile(entry: Cardinal; newfilename: String): Integer;
  function GetRFSVersionNumber: Byte;
  procedure SetRFSVersionNumber(newvalue: Byte);
  function UpdateRFSHeader(title,copyright,version: String): Boolean;
  function UpdateRFSTitle(title: String): Boolean;    
  function UpdateRFSVersion(version: String): Boolean;
  function UpdateRFSCopyright(copyright: String): Boolean;
  //Spark Routines
  function ID_Spark: Boolean;
  function ReadSparkArchive: Boolean;
  function ExtractSparkFile(filename: String;var buffer: TDIByteArray): Boolean;
  function FormatSpark(Zipfilename: String): Boolean;
  function DeleteSparkFile(filename: String): Boolean;
  function UpdateSparkAttributes(filename,attributes: String): Boolean;
  function MoveSparkFile(filename, dest: String): Integer;
  function WriteSparkFile(var file_details: TDirEntry;
                                             var buffer: TDIByteArray): Integer;
  function RenameSparkFile(filename, newfilename: String): Integer;
  function UpdateSparkFileType(filename: String; newtype: String): Boolean;
  function UpdateSparkTimeStamp(filename: String;
                                               newtimedate: TDateTime): Boolean;
  function UpdateSparkFileAddr(filename: String; newaddr: Cardinal;
                                                        load: Boolean): Boolean;
  function CreateSparkDirectory(filename, parent, attributes: String): Integer;
  //DOS Plus Routines
  function ID_DOSPlus: Boolean;
  procedure MSXFixBPB;
  function IsMSXDisc: Boolean;
  function FormatMSX(minor: Byte): Boolean;
  function IDDOSPartition(ctr: Cardinal): Boolean;
  procedure ScanMBRPartitions;
  procedure ReadDOSPartition;
  function ReadDOSHeader: Boolean;
  function ReadDOSDirectory(dirname: String; addr: Cardinal;
                                                       var len: Cardinal): TDir;
  function DOSExtToFileType(ext: String): String;
  function ConvertDOSTimeDate(time,date: Word): TDateTime;
  function DOSTime(time: TDateTime): Word;
  function DOSDate(date: TDateTime): Word;
  function ConvertDOSAttributes(attr: Byte): String;
  function ConvertDOSAttributes(attr: String): Byte; overload;
  function DOSClusterToOffset(cluster: Cardinal): Cardinal;
  function GetClusterEntry(cluster: Cardinal): Cardinal;
  procedure SetClusterEntry(cluster,entry: Cardinal);
  function IsClusterValid(cluster: Cardinal): Boolean;
  function GetClusterChain(cluster: Cardinal; len: Cardinal=0): TFragmentArray;
  procedure SetClusterChain(fragments: TFragmentArray);
  function ExtractDOSFile(filename: String; var buffer: TDIByteArray): Boolean;
  function ReadDOSObject(cluster: Cardinal;len: Cardinal=0): TDIByteArray;
  procedure ReadDOSFSM;
  function DOSGetFreeSectors(used: Boolean=False): TFragmentArray;
  function RenameDOSFile(oldname: String; var newname: String): Integer;
  function ValidateDOSFilename(filename: String;long: Boolean=False): String;
  procedure UpdateDOSDirectory(dirname: String);
  procedure AllocateDOSClusters(len: Cardinal; var fragments: TFragmentArray);
  procedure DeAllocateDOSClusters(len: Cardinal; var fragments: TFragmentArray);
  function WriteDOSObject(buffer: TDIByteArray;
                                            fragments: TFragmentArray): Boolean;
  function WriteDOSFile(var file_details: TDirEntry;
                                              var buffer: TDIByteArray):Integer;
  function InsertDOSEntry(dir: Cardinal;direntry: TDirEntry): Integer;
  function CreateDOSDirectory(dirname,parent,attributes: String): Integer;
  function DeleteDOSFile(filename: String): Boolean;
  procedure RemoveDOSEntry(dir, entry: Cardinal);
  function UpdateDOSAttributes(filename,attributes: String): Boolean;
  function UpdateDOSDiscTitle(title: String): Boolean;
  function UpdateDOSTimeStamp(filename: String; newtimedate: TDateTime):Boolean;
  function AddDOSPartition(size: Cardinal): Boolean;
  function FormatDOS(size: QWord;fat: Byte): Boolean;
  procedure WriteDOSHeader(offset, size: QWord;fat: Byte;bootable: Boolean);
  procedure WriteDOSHeader(offset, size: QWord;fat: Byte;bootable: Boolean;
                                             var buffer: TDIByteArray);overload;
  function MoveDOSFile(filename,directory: String): Integer;
  function DOSShortFilename(path,LFN: String;SFN :String=''): String;
  function BuildDOSFilename(f,e: String): String;
  function DOSReport(CSV: Boolean): TStringList;
  //CD, DVD and Blu-ray (ISO, BIN/CUE)
  procedure OptClose;
  procedure OptLabels;
  function FormatOptical(minor: Byte): Boolean;
  function OptUsed(n: TODNode): Int64;
  function OptPath(dir: Integer): String;
  function OptFind(filename: String): TODNode;
  function OptReadOnly(n: TODNode): Boolean;
  function OptExtract(filename: String;var buffer: TDIByteArray;entry: Integer): Boolean;
  function OptParentNode(parent: String): TODNode;
  function OptNewNode(parent: TODNode;name: String;kind: TODNodeKind): TODNode;
  function OptWrite(var file_details: TDirEntry;var buffer: TDIByteArray): Integer;
  function OptIndexOf(n: TODNode): Integer;
  function OptCreateDirectory(var filename,parent,attributes: String): Integer;
  function OptRename(oldfilename: String;var newfilename: String): Integer;
  function OptDelete(filename: String): Boolean;
  function OptAttributes(filename,attributes: String): Boolean;
  function OptTitle(NewTitle: String): Boolean;
  function OptReadByte(offset: Int64): Byte;
  //ISO Methods
  function ID_ISO: Boolean;
  procedure ISOFSM;
  procedure ReadISOImage;
  function ISOGetPVDDateTime(offset: Cardinal): TDateTime;
  procedure ISOReadVolumeDescriptors;
  procedure ISOGetVDAndPathToUse(var ISOVD2Use: Cardinal;var ISOpath2use: Cardinal);
  function ISOGetDirDateTime(offset: Cardinal): TDateTime;
  function ISOAttributes(attr: Cardinal; attributes: String;
                                                    pad: Boolean=False): String;
  function ISOGetFullPath(dir: Integer): String;
  procedure ISOChangeDirName(dir,entry: Cardinal);
  procedure ISOReadPathTable(VDNum: Cardinal; pth2use: Cardinal=0);
  procedure ISOReadDirectories(VDNum: Cardinal);
  function ExtractISOFile(filename: String; var buffer: TDIByteArray): Boolean;
  //Private constants
  const
   //Formats
   FFormatString: array[0..$E] of String = ('DFS',
                                            'Acorn ADFS',
                                            'Commodore',
                                            'Spectrum/Amstrad',
                                            'Commodore Amiga',
                                            'Acorn CFS',
                                            'MMFS',
                                            'Acorn FS',
                                            'Spark Archive',
                                            'SJ Research MDFS',
                                            'DOS',
                                            'Acorn ROM FS',
                                            'ISO',
                                            'Dragon',
                                            'MSX');
   //When the change of number of sectors occurs on Commodore 1541/1571 discs
   CDRhightrack : array[0..8] of Integer = (71,66,60,53,36,31,25,18, 1);
   //Number of sectors per track (Commodore 1541/1571)
   CDRnumsects  : array[0..7] of Integer = (17,18,19,21,17,18,19,21);
   //Commodore 64 Filetypes
   CDRFileTypes : array[0.. 5] of String = (
                                   'DELDeleted'  ,'SEQSequence' ,'PRGProgram'  ,
                                   'USRUser File','RELRelative' ,'CBMCBM'      );
   //Interleave types
   Fints        : array[0..2] of String=('Sequential','Interleave','Multiplex');
   //Default disc title for new images
   defdisctitle     = 'DiscImgMgr';
   defafsdisctitle  = 'DiscImageManager'; //AFS has longer titles
   defamigadisctitle= 'Disc Image Manager';//Amiga has even longer titles
   defrfstitle      = 'Disc Image Manager';//ROM FS Header title
   defrfscopyright  = '(C)GJH Software';//Copyright string for ROM FS
   //Root name to use when AFS is partition on ADFS
   afsrootname   = ':AFS$';
   //ROM FS Signature
   RFSsig        = #$00#$00#$00#$4C;
   //ROM FS Copyright String signature
   RFScrt        = #$28#$43#$29;
   //ROM FS Code Header (ends with 'DiscImageManager')
   ROMHDR: array[$38..$96] of Byte = (
                $AA,$E0,$0E,$F0,$19,$E0,$0D,$D0,$37,$98,$20,$7E,$80,$90,$31,$20,
                $7C,$80,$85,$F5,$A9,$97,$85,$F6,$A9,$80,$85,$F7,$D0,$20,$20,$7C,
                $80,$D0,$1D,$A5,$F7,$10,$04,$18,$6D,$86,$80,$AA,$09,$80,$85,$F7,
                $AC,$85,$80,$B1,$F6,$86,$F7,$E6,$F6,$D0,$02,$E6,$F7,$A8,$A2,$00,
                $8A,$A6,$F4,$60,$B5,$E7,$49,$0F,$29,$0F,$C5,$F4,$60,$00,$80,$44,
                $69,$73,$63,$49,$6D,$61,$67,$65,$4D,$61,$6E,$61,$67,$65,$72);
   //ROM FS usual size
   ROMFSSize     = 16384;
   //Attributes
   AmigaAttributes   = 'DEWRAPSHdewrlxia                ';
   ADFSOldAttributes = 'RWLDErweP ';//Not to be confused with what is returned from OSFILE
   ADFSNewAttributes = 'RWLDrw';
   {$INCLUDE 'DiscImageRISCOSFileTypes.pas'}
   {$INCLUDE 'DiscImageDOSFileTypes.pas'}
 published
  //Published methods
  function AddPartition(size: Cardinal;format: Byte): Boolean;
  function AddPartition(tracks: Byte): Boolean; overload;
  function AddPartition(filename: String): Boolean; overload;
  procedure BeginUpdate;
  function ChangeFileType(filename,newtype: String): Boolean;
  function ChangeInterleaveMethod(NewMethod: Byte): Boolean;
  procedure Close;
  function CopyFile(filename,directory: String): Integer;
  function CopyFile(filename,directory,newfilename: String): Integer; overload;
  function CopyFile(source: Cardinal;dest: Integer): Integer; overload;
  constructor Create;
  constructor Create(Clone: TDiscImage); overload;
  function CreateDirectory(var filename,parent,attributes: String): Integer;
  procedure CreateINFFile(dir,entry: Integer; path: String;filename: String='');
  function CreatePasswordFile(Accounts: TUserAccounts): Integer;
  procedure CreateRootInf(filename: String; dir: Integer);
  function DeleteFile(filename: String): Boolean;
  function DeleteFile(entry: Cardinal): Boolean; overload;
  function DirSep(partition: Byte=0): Char;
  function DiscSize(partition: QWord):QWord;
  procedure EndUpdate;
  function ExtractFile(filename:String;var buffer:TDIByteArray;
                                                     entry:Cardinal=0): Boolean;
  function ExtractFile(filename:String;Stream:TStream;entry:Cardinal=0)
                                                             : Boolean;overload;
  function FileExists(filename: String;var Ref: Cardinal;
                                                   sfn: Boolean=False): Boolean;
  function FileExists(filename: String;var dir,entry: Cardinal;
                                         sfn: Boolean=False): Boolean; overload;
  function FileExists(filename: String;var dir,entry: Integer;
                                         sfn: Boolean=False): Boolean; overload;
  function FileSearch(search: TDirEntry;AddTo: TSearchResults=nil): TSearchResults;
  function FixDirectories: Boolean;
  function FormatFDD(major: Word;minor: Byte;tracks: Byte=0): Boolean;
  function FormatFDD(major: Word;filename: String): Boolean; overload;
  function FormatFDD(major: Word): Boolean; overload;
  function FormatFDD(major: Word;title: String;version: String;
                            copyright: String;binvers: Byte): Boolean; overload;
  function FormatHDD(major:Word;harddrivesize:Cardinal):Boolean;
  function FormatHDD(major: Word;harddrivesize: Cardinal;
                                          dirtype: Byte): Boolean; overload;
  function FormatHDD(major: Word;harddrivesize:Cardinal;ide:Boolean;newmap:TMap;
                       dirtype: TDirType;addheader: Boolean): Boolean; overload;
  function FormatHDD(major: Word;harddrivesize:Cardinal;ide:Boolean;newmap:TMap;
                       dirtype: Byte;addheader: Boolean): Boolean; overload;
  function FreeSpace(partition: QWord):QWord;
  function GetFileCRC(filename: String;entry:Cardinal=0): String;
  function GetFileMD5(filename: String;entry:Cardinal=0): String;
  function GetFileType(filetype: String): Integer;
  function GetFileType(filetype: Integer): String; overload;
  function GetInterleaveString(Inter: Byte): String;
  function GetMaxLength: Cardinal;
  function GetNumberOfInterleaves: Byte;
  function GetParent(dir: Integer): String;
  function GetWindowsFilename(dir,entry: Integer): String;
  function IDImage: Boolean;
  function ImageReport(CSV: Boolean): TStringList;
  function LoadFromFile(filename: String;readdisc: Boolean=True): Boolean;
  function MoveFile(filename,directory: String): Integer;
  function MoveFile(source: Cardinal;dest: Integer): Integer; overload;
  function ReadDirectory(dirname: String): Integer;
  procedure ReadImage;
  function ReadPasswordFile: TUserAccounts;
  function RenameFile(oldfilename: String;var newfilename: String): Integer;
  function RenameFile(entry: Cardinal;var newfilename: String):Integer;overload;
  function RetitleDirectory(var filename,newtitle: String): Boolean;
  function RootName(part: Integer=0): String;
  function SaveFilter(var FilterIndex: Integer;thisformat: Integer=-1):String;
  function SaveToFile(filename: String;uncompress: Boolean=False): Boolean;
  function SaveCDRAs(filename: String;minor: Byte;var skipped: Integer): Boolean;
  function SaveT64(filename: String;var skipped: Integer): Boolean;
  function SaveContainer(filename,ext: String): Boolean;
  function CanSaveIMD: Boolean;
  function CanSaveCFI: Boolean;
  function ContainerExt: String;
  property ContainerKind: Byte read FCtKind;
  property ContainerTracks: TCtTrackList read FCtTracks;
  property UnknownFloppy: Boolean read FCtUnknown;
  property ContainerDamaged: Boolean read FCtDamaged;
  function CtSectorData(t,s: Integer): TDIByteArray;
  function CtSummary: String;
  function CanRebuildDOSBoot(var noboot: Boolean): String;
  function RebuildDOSBoot: Boolean;
  property ContainerComment: String read FCtComment;
  function SaveTAP(filename: String;platform: Byte;ntsc: Boolean;var skipped: Integer;
                   turbo: Boolean=False): Boolean;
  //The blocks of a TAP (for the tape window)
  function TapBlockCount: Integer;
  function TapPlatform: Byte;
  function TapNTSC: Boolean;
  function TapVersion: Byte;
  function TapClockHz: Integer;
  function TapBlock(i: Integer): TTapBlock;
  function TapBlockPulses(i: Integer): TTapCardinals;
  function TapBlockRaw(i: Integer): TDIByteArray;
  function TapBlockAsTap(i: Integer): TDIByteArray;
  function TapBlockName(i: Integer): String;
  function TapDeleteBlock(i: Integer): Boolean;
  function TapMoveBlock(i,dir: Integer): Boolean;
  function TapInsertData(i: Integer;const data: TDIByteArray;kind: Byte): Boolean;
  function TapInsertTap(i: Integer;const tapfile: TDIByteArray): Boolean;
  function TapCompact(orphans,noise,unknown: Boolean;maxpause: Double): Integer;
  function TapDescription: String;
  function TapGuides(i: Integer): TTapCardinals;
  function TapFragmentExt: String;
  function SaveSinclairAs(filename: String;target: Byte;var skipped: Integer): Boolean;
  function SinclairKind: Integer;
  function MakePlus3Header(typ: Byte;len,p1,p2: Cardinal): TDIByteArray;
  function MakeAmsdosHeader(const name: String;typ: Byte;load,exec,len: Cardinal): TDIByteArray;
  function TapMicroseconds(cyc: Cardinal): Double;
  function CDRLoadAddress(filename: String): Integer;
  function CDRSetLoadAddress(filename: String;addr: Integer;var basic: Boolean): Integer;
  property TapLostBlocks: Integer read FTapLost;
  function SeparatePartition(side: Cardinal;filename: String=''): Boolean;
  function TimeStampFile(filename: String;newtimedate: TDateTime): Boolean;
  function Title(partition: Cardinal):String;
  function UpdateAttributes(filename,attributes: String;
                                                     entry:Cardinal=0): Boolean;
  function UpdateBootOption(option,side: Byte): Boolean;
  function UpdateCopyright(copyright: String): Boolean;
  function UpdateDiscTitle(NewTitle: String;side: Byte): Boolean;
  function UpdateExecAddr(filename:String;newaddr:Cardinal;
                                                     entry:Cardinal=0): Boolean;
  function UpdateLoadAddr(filename:String;newaddr:Cardinal;
                                                     entry:Cardinal=0): Boolean;
  function UpdateVersionString(version: String): Boolean;
  procedure ValidateAttributes(var attributes: String);
  function ValidateFilename(parent:String;var filename:String): Boolean;
  function WriteFile(var file_details: TDirEntry;
                      var buffer: TDIByteArray;ShowFSM: Boolean=False): Integer;
  //Read and write routines (64 bit)
  {$IFDEF CPU64}
  function ReadDiscData(addr,count:Int64;side:Cardinal;offset: Int64;
                                             var buffer: TDIByteArray): Boolean;
  function WriteDiscData(addr:Int64;side: Cardinal;var buffer: TDIByteArray;
                                    count: Cardinal;start: Cardinal=0): Boolean;
  {$ENDIF}
  //Read and write routines (32 bit)
  {$IFDEF CPU32}
  function ReadDiscData(addr,count,side,offset: Cardinal;
                                             var buffer: TDIByteArray): Boolean;
  function WriteDiscData(addr,side: Cardinal;var buffer: TDIByteArray;
                                    count: Cardinal;start: Cardinal=0): Boolean;
  {$ENDIF}
  //Published properties
  property AddImpliedAttributes:Boolean       read FAddImpliedAttributes
                                              write FAddImpliedAttributes;
  property AFSPresent:          Boolean       read FAFSPresent;
  property AFSRoot:             Cardinal      read Fafsroot;
  property AllowDFSZeroSectors: Boolean       read FDFSzerosecs
                                              write FDFSzerosecs;
  property AppendFileType:      Boolean       read FAppendFiletype
                                              write FAppendFiletype;
  property Copyright:           String        read Fcopyright;
  property DFSBeyondEdge:       Boolean       read FDFSBeyondEdge
                                              write FDFSBeyondEdge;
  property DFSAllowBlanks:      Boolean       read FDFSAllowBlank
                                              write FDFSAllowBlank;
  property BootOpt:             TDIByteArray  read bootoption;
  property CRC32:               String        read GetImageCrc;
  property CreateDSC:           Boolean       read FcreateDSC
                                              write FcreateDSC;
  property Creator:             String        read FCreator;
  property DefaultDiscTitle:    String        read Fdisctitle
                                              write SetDefaultDiscTitle;
  property DefaultAFSDiscTitle: String        read Fafsdisctitle
                                              write SetDefaultAFSDiscTitle;
  property DefaultAmigaDiscTitle:String       read Famigadisctitle
                                              write SetDefaultAmigaDiscTitle;
  property DefaultRFSTitle:     String        read Frfstitle
                                              write SetDefaultRFSTitle;
  property DefaultRFSCopyRight: String        read Frfscopyright
                                              write SetDefaultRFSCopyright;
  property DirectoryCapable:    Boolean       read FHasDirs;
  property DirectoryTypeString: String        read DirTypeToString;
  property Disc:                TDisc         read FDisc;
  property DOSFATType:          Byte          read FATType;
  property DOSPlusRoot:         Cardinal      read Fdosroot;
  property DOSPresent:          Boolean       read FDOSPresent;
  property DoubleSided:         Boolean       read GetDoubleSided;
  property Filename:            String        read imagefilename
                                              write imagefilename;
  property FormatExt:           String        read FormatToExt;
  property FormatNumber:        Word          read FFormat;
  property FormatString:        String        read FormatToString;
  property FreeSpaceMap:        TSide         read free_space_map;
  property HDDHeads:            Byte          read heads;
  property HeaderSize:          Cardinal      read emuheader;
  property InterleaveInUse:     String        read InterleaveString;
  property InterleaveInUseNum:  Byte          read FInterleave;
  property InterleaveMethod:    Byte          read FForceInter
                                              write FForceInter;
  property ISOFormatNumber:     Word          read FISOFormat;
  property ISOFormatString:     String        read ISOFormatToString;
  property LoadErrorMessage:    String        read FLoadError;
  property MajorFormatNumber:   Word          read GetMajorFormatNumber;
  property MapTypeString:       String        read MapTypeToString;
  property MaxDirectoryEntries: Cardinal      read FMaxDirEnt;
  property MinorFormatNumber:   Byte          read GetMinorFormatNumber;
  property OpenDOSPartitions:   Boolean       read FOpenDOSPart
                                              write FOpenDOSPart;
  property Partitions:          TPartitions   read FPartitions;
  property ProgressIndicator:   TProgressProc write FProgress;
  property RAWData:             TDIByteArray  read Fdata;
  property RootAddress:         Cardinal      read GetRootAddress;
  property ScanSubDirs:         Boolean       read FScanSubDirs
                                              write FScanSubDirs;
  property DOSUseSFN:           Boolean       read FDOSUseSFN
                                              write FDOSUseSFN;
  function RemoveDOSLongFilenames: Boolean;
  function SortDOSDirectories(how: Byte;descending: Boolean): Boolean;
  function RepairDOSNames: Boolean;
  function DOSBootFile(const A: TDirEntry): Boolean;
  function SetDOSEntryTimes(dir,entry: Integer;modified,created: TDateTime): Boolean;
  function WriteFATVolume(offset: QWord;totsec: Cardinal;fat: Byte;
                          hidden: Cardinal;spt,nheads: Word): Boolean;
  function CreateDOSVolumeFrom(Src: TDiscImage;newsize: QWord;newfat: Byte;
                               out msg: String): Boolean;
  function IsDOSSystemEntry(dir,entry: Integer): Boolean;
  function DOSPartitionCount: Integer;
  function DOSPartitionDescription(index: Integer): String;
  function SelectDOSPartition(index: Integer): Boolean;
  function ReloadFromData: Boolean;
  property DOSPartition:        Integer       read FDOSPartChoice;
  property AmigaNewDosType:     Byte          read FAmNewType write FAmNewType;
  property AmigaDosType:        Byte          read FAmDosType;
  property MSXDisc:             Boolean       read FMSX;
  function MoveCasFile(i,dir: Integer): Boolean;
  {$IFDEF CPU64}
  property Streamed:            Boolean       read FStreamed;
  property StreamThreshold:     Int64         read FStreamThreshold
                                              write FStreamThreshold;
  {$ENDIF}
  property Sectors:             Byte          read secspertrack;
  property SparkAsFS:           Boolean       read FSparkAsFS
                                              write FSparkAsFS;
  property VersionNumber:       Byte          read GetRFSVersionNumber
                                              write SetRFSVersionNumber;
  property VersionString:       String        read Fversion;
 public
  //CD, DVD and Blu-ray
  OptOptions: TODBuildOptions; //How the image is written when it is saved
  function IsOptical: Boolean;
  function OptOpen(AFile: String): Boolean;
  procedure OptRefresh;
  function OptNode(dir,entry: Integer): TODNode;
  function OptExtractToFile(dir,entry: Integer;dest: String): Boolean;
  function OptAddHostFile(var file_details: TDirEntry;hostfile: String): Integer;
  //Commodore discs: arranging the directory and validating the disc
  function CDRCanArrange: Boolean;
  function CDRMoveEntry(d,from,dest: Integer): Boolean;
  function CDRInsertSeparator(d,at: Integer;name: String): Boolean;
  function CDRValidate(fix: Boolean;report: TStringList): Integer;
  function CDRRenameEntry(d,index: Integer;name: String): Boolean;
  function OptDeepScan(progress: TNotifyEvent): Integer;
  function OptDefaultOptions: TODBuildOptions;
  function OptCapacity: Int64;
  function OptSave(AFile: String;progress: TODProgress;var error: String): Boolean;
  property OptVolume: TODVolume read FOptVol;
  property OptModified: Boolean read FOptModified;
  destructor Destroy; override;
 End;

//Names shown for what DIM finds hidden on CDs, DVDs and Blu-ray discs
var
 OptLabelSessions  : String='[Earlier sessions]';
 //Messages of the Commodore validation (translated by the program)
 CDRValMsg1: String='%s uses the system sector %d/%d';
 CDRValMsg2: String='%s and %s share the sector %d/%d';
 CDRValMsg3: String='%s was never closed (a "splat" file): kept as it is';
 CDRValMsg4: String='%s: its chain of sectors is broken';
 CDRValMsg5: String='%s: its side sectors are broken';
 CDRValMsg6: String='%s: the directory says %d blocks, it uses %d';
 CDRValMsg7: String='%d blocks are marked as used in the BAM but no file uses them';
 CDRValMsg8: String='%d blocks that files use are marked as free in the BAM';
 CDRValMsg9: String='The BAM and the block counts have been written again';
 CDRValMsg10: String='The disc is correct: the BAM matches the files';
 CDRValMsg11: String='%d tracks have a wrong count of free blocks in the BAM';

 OptLabelSession   : String='Session';
 OptLabelDeleted   : String='[Deleted]';
 OptLabelDeletedOne: String='Deleted';
 OptLabelUnalloc   : String='[Unallocated data]';
 OptLabelUnallocOne: String='Data of no file';
 OptLabelAudio     : String='[Audio tracks]';
 OptLabelAudioOne  : String='Audio track';
 OptLabelDamaged   : String='Damaged: %d sectors';

implementation

{This unit is split into sub units. Some code is replicated in the different
sub units. This is so each filing system can have it's own methods.}
{$INCLUDE 'DiscImageUtils.pas'}     //General purpose methods
{$INCLUDE 'DiscImage_Private.pas'}  //Module for private methods
{$INCLUDE 'DiscImage_Published.pas'}//Module for published methods
{$INCLUDE 'DiscImage_ADFS.pas'}     //Module for Acorn ADFS
{$INCLUDE 'DiscImage_AFS.pas'}      //Module for Acorn File Server
{$INCLUDE 'DiscImage_DFS.pas'}      //Module for Acorn/Watford DFS
{$INCLUDE 'DiscImage_C64.pas'}
{$INCLUDE 'DiscImage_Tap.pas'}      //Commodore TAP (raw tape) files      //Module for Commodore 1541/1571/1581
{$INCLUDE 'DiscImage_ZXTape.pas'}   //Spectrum and Amstrad CPC tapes
{$INCLUDE 'DiscImage_Spectrum.pas'} //Module for Spectrum +3/Amstrad DSK
{$INCLUDE 'DiscImage_Amiga.pas'}
{$INCLUDE 'DiscImage_Dragon.pas'}   //Module for Dragon 32/64 DragonDOS
{$INCLUDE 'DiscImage_Cas.pas'}      //Module for MSX and Dragon tapes    //Module for Commodore AmigaDOS
{$INCLUDE 'DiscImage_CFS.pas'}      //Module for Acorn Cassette Filing System (UEF)
{$INCLUDE 'DiscImage_RFS.pas'}      //Module for Acorn ROM FS
{$INCLUDE 'DiscImage_Spark.pas'}    //Module for SparkFS
{$INCLUDE 'DiscImage_DOSPlus.pas'}  //Module for Acorn DOS Plus
{$INCLUDE 'DiscImage_ISO.pas'}      //Module for ISO
{$INCLUDE 'DiscImage_Optical.pas'}  //Module for CD, DVD and Blu-ray images
{$INCLUDE 'DiscImage_Containers.pas'}//ImageDisk, Teledisk and CFI floppy images
{$INCLUDE 'DiscImage_DOSBoot.pas'}//Rebuilding a DOS floppy's boot sector

end.
