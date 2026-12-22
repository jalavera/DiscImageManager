unit SaveDlgName;

{
Reads and changes the file name shown in an open save dialogue, so that the
extension can follow the file type chosen in it. Only needed on macOS: the
Windows dialogue changes the extension itself (from the default extension),
and the others do nothing here.
}

{$MODE objFPC}{$H+}
{$IFDEF LCLCocoa}{$modeswitch objectivec1}{$ENDIF}

interface

function GetSaveDialogName(var name: String): Boolean;
function SetSaveDialogName(name: String): Boolean;

implementation

{$IFDEF LCLCocoa}
uses CocoaAll, CocoaUtils;

//The save panel that is open at the moment, if any
function OpenSavePanel: NSSavePanel;
var
 w: NSWindow;
begin
 Result:=nil;
 w:=NSApp.modalWindow;
 if w=nil then w:=NSApp.keyWindow;
 if(w<>nil)and(w.isKindOfClass(NSSavePanel))then Result:=NSSavePanel(w);
end;

function GetSaveDialogName(var name: String): Boolean;
var
 p: NSSavePanel;
begin
 p:=OpenSavePanel;
 Result:=p<>nil;
 if Result then name:=NSStringToString(p.nameFieldStringValue);
end;

function SetSaveDialogName(name: String): Boolean;
var
 p : NSSavePanel;
 ns: NSString;
begin
 p:=OpenSavePanel;
 Result:=p<>nil;
 if Result then
 begin
  ns:=NSStringUtf8(name);
  p.setNameFieldStringValue(ns);
  ns.release;
 end;
end;
{$ELSE}
function GetSaveDialogName(var name: String): Boolean;
begin
 Result:=False;
end;

function SetSaveDialogName(name: String): Boolean;
begin
 Result:=False;
end;
{$ENDIF}

end.
