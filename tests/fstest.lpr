{ Runs file operations on an image, one per argument, and lists the result.
  Used to check images against other tools (xdftool, mtools...).

  fstest <command> [<command>...]   each command is one argument, words split by '|':
   open|<image>                 load an image
   amtype|<n>                   file system for new Amiga images (DOS\n)
   part|<n>                     open another partition (hard discs)
   new|<major>|<minor>          new floppy image (major as in DiscImage: 4 Amiga...)
   newhdd|<major>|<bytes>       new hard drive image
   add|<hostfile>|<dir>|<name>[|<type>]   write a file (dir as in DIM, '$' root)
   mkdir|<parent>|<name>        create a directory
   del|<path>                   delete a file or (empty) directory
   ren|<path>|<newname>         rename
   move|<path>|<dir>            move into another directory
   copy|<path>|<dir>            copy into another directory
   attr|<path>|<attributes>     change the attributes (DIM's letters for the format)
   date|<path>|<yyyy-mm-dd hh:nn:ss>  change the date
   title|<title>                change the disc title
   get|<path>|<hostfile>        extract a file
   list                         every file: path, length, md5 (directories end in /)
   info                         format, title, free space
   save|<file>                  save
  Exit code 1 if any command fails.                                            }
program fstest;
{$MODE objfpc}{$H+}
uses {$IFDEF UNIX}cthreads,{$ENDIF}Classes, SysUtils, DateUtils, md5, DiscImage;

var
 Img : TDiscImage;
 fail: Boolean=False;

procedure Bad(const s: String);
begin
 WriteLn('FAIL ',s);
 fail:=True;
end;

function ReadHost(const f: String): TDIByteArray;
var fs: TFileStream;
begin
 Result:=nil;
 fs:=TFileStream.Create(f,fmOpenRead or fmShareDenyNone);
 try
  SetLength(Result,fs.Size);
  if fs.Size>0 then fs.ReadBuffer(Result[0],fs.Size);
 finally
  fs.Free;
 end;
end;

procedure WriteHost(const f: String;const b: TDIByteArray);
var fs: TFileStream;
begin
 fs:=TFileStream.Create(f,fmCreate);
 try
  if Length(b)>0 then fs.WriteBuffer(b[0],Length(b));
 finally
  fs.Free;
 end;
end;

procedure List;
var d,e: Integer; b: TDIByteArray; p,h: String; L: TStringList;
begin
 L:=TStringList.Create;
 for d:=0 to Length(Img.Disc)-1 do
  if not Img.Disc[d].Deleted then
   for e:=0 to Length(Img.Disc[d].Entries)-1 do
   begin
    p:=Img.GetParent(d)+Img.DirSep+Img.Disc[d].Entries[e].Filename;
    if Img.Disc[d].Entries[e].DirRef>=0 then L.Add(p+'/')
    else
    begin
     b:=nil;
     if not Img.ExtractFile(p,b,e) then h:='(cannot extract)'
     else if Length(b)=0 then h:='-'
     else h:=MD5Print(MD5Buffer(b[0],Length(b)));
     L.Add(p+' '+IntToStr(Img.Disc[d].Entries[e].Length)+' '+h
          +' ['+Img.Disc[d].Entries[e].Attributes+']');
    end;
   end;
 L.Sort;
 Write(L.Text);
 L.Free;
end;

procedure Run(cmd: String);
var w: TStringArray; E: TDirEntry; b: TDIByteArray; n,dirn,attr: String;
    r: Integer; d,en: Cardinal; dt: TDateTime;
begin
 w:=cmd.Split('|');
 if Length(w)=0 then exit;
 case w[0] of
  'open'  : if not Img.LoadFromFile(w[1]) then Bad(cmd);
  'amtype': Img.AmigaNewDosType:=StrToInt(w[1]);
  'part'  : if not Img.SelectDOSPartition(StrToInt(w[1])) then Bad(cmd);
  'new'   : if not Img.FormatFDD(StrToInt(w[1]),StrToInt(w[2])) then Bad(cmd);
  'newhdd': if not Img.FormatHDD(StrToInt(w[1]),StrToInt(w[2])) then Bad(cmd);
  'add'   :
   begin
    b:=ReadHost(w[1]);
    E:=Default(TDirEntry);
    E.Parent:=w[2]; E.Filename:=w[3]; E.Length:=Length(b);
    if Length(w)>4 then E.ShortFileType:=w[4];
    r:=Img.WriteFile(E,b);
    if r<0 then Bad(cmd+' ('+IntToStr(r)+')');
   end;
  'mkdir' :
   begin
    n:=w[2]; dirn:=w[1]; attr:='';
    if Img.CreateDirectory(n,dirn,attr)<0 then Bad(cmd);
   end;
  'del'   : if not Img.DeleteFile(w[1]) then Bad(cmd);
  'ren'   :
   begin
    n:=w[2];
    if Img.RenameFile(w[1],n)<0 then Bad(cmd);
   end;
  'move'  : if Img.MoveFile(w[1],w[2])<0 then Bad(cmd);
  'copy'  : if Img.CopyFile(w[1],w[2])<0 then Bad(cmd);
  'attr'  : if not Img.UpdateAttributes(w[1],w[2]) then Bad(cmd);
  'date'  :
   begin
    dt:=ScanDateTime('yyyy-mm-dd hh:nn:ss',w[2]);
    if not Img.TimeStampFile(w[1],dt) then Bad(cmd);
   end;
  'title' : if not Img.UpdateDiscTitle(w[1],0) then Bad(cmd);
  'get'   :
   begin
    b:=nil;
    if not Img.FileExists(w[1],d,en) then Bad(cmd+' (not found)')
    else if not Img.ExtractFile(w[1],b,en) then Bad(cmd) else WriteHost(w[2],b);
   end;
  'list'  : List;
  'info'  :
   begin
    WriteLn('format: ',Img.FormatString);
    WriteLn('title: ',Img.Title(0));
    WriteLn('free: ',Img.FreeSpace(0));
   end;
  'save'  : if not Img.SaveToFile(w[1]) then Bad(cmd);
 else Bad('unknown command '+w[0]);
 end;
end;

var i: Integer;
begin
 Img:=TDiscImage.Create;
 for i:=1 to ParamCount do Run(ParamStr(i));
 Img.Free;
 if fail then ExitCode:=1;
end.
