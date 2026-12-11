unit ACHandOver;

{ ==============================================================================
  Aulumic Converter - ACHandOver
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  A list of files for a converter window that is open already.

  Every converter window has a hidden message window of a fixed class
  (TListReceiver). A start that was given a list by another program asks
  those windows, one after the other, to take it (HandOverList, a
  WM_COPYDATA with the list file's name). A window that is idle takes the
  list and answers yes; one that is busy answers no. When none takes it, the
  new start claims the list (ClaimList) and opens its own window: a window
  that answers after the time limit then finds no file.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Windows, Classes, SysUtils;

type
  { True when the list was taken }
  TTakeList = function(const AListFile: string): Boolean of object;

  { TListReceiver }

  TListReceiver = class
  private
    FWnd: HWND;
    FOnTake: TTakeList;
  public
    constructor Create(AOnTake: TTakeList);
    destructor Destroy; override;
    property Wnd: HWND read FWnd;
  end;

var
  { the class of the hidden windows; tests use a name of their own, so they
    never talk to a converter that is open }
  ReceiverClass: UnicodeString = 'AulumicConverterListReceiver';

{ True for a list file that may be deleted after reading: a .txt file in the
  temporary folder whose name begins with AulumicConvert_ (what Aulumic
  writes there) }
function IsHandedOverList(const AFile: string): Boolean;

{ True when a converter window that is open took the list }
function HandOverList(const AListFile: string): Boolean;
{ True when a converter window is open }
function ReceiverOpen: Boolean;
{ After HandOverList said no: makes the list this start's own by giving it
  another name, so a window that answers late finds no file and takes
  nothing. AOwn: the name to read. False when the list is gone - a window
  took it after all. }
function ClaimList(const AListFile: string; out AOwn: string): Boolean;

var
  { the list this start claimed ('': none) }
  ClaimedList: string = '';

implementation

const
  LIST_ONCE_PREFIX = 'AulumicConvert_';
  OWN_MARK = '_own';
  COPY_ID = $41434C31;        // marks the data as a list file's name
  ANSWER_MS = 3000;
  TAKEN = 1;
  { the parent of windows that only take messages }
  MESSAGE_ONLY = HWND(-3);

function AllowForeground(AProcessId: DWORD): BOOL; stdcall; external 'user32' name 'AllowSetForegroundWindow';

function IsHandedOverList(const AFile: string): Boolean;
var
  Name: string;
begin
  Name := ExtractFileName(AFile);
  Result := SameText(Copy(Name, 1, Length(LIST_ONCE_PREFIX)), LIST_ONCE_PREFIX) and
    SameText(ExtractFileExt(Name), '.txt') and
    (AnsiCompareText(IncludeTrailingPathDelimiter(ExtractFilePath(ExpandFileName(AFile))),
       IncludeTrailingPathDelimiter(ExpandFileName(GetTempDir(False)))) = 0);
end;

function ReceiverProc(Wnd: HWND; Msg: UINT; WP: WPARAM; LP: LPARAM): LRESULT; stdcall;
var
  R: TListReceiver;
  Data: PCopyDataStruct;
  Name: string;
begin
  if Msg = WM_COPYDATA then
  begin
    Result := 0;
    R := TListReceiver(GetWindowLongPtrW(Wnd, GWLP_USERDATA));
    Data := PCopyDataStruct(LP);
    if (R = nil) or (Data = nil) or (Data^.dwData <> COPY_ID) or (Data^.cbData = 0) or
       (Data^.cbData > 32768) or (Data^.lpData = nil) then Exit;
    SetString(Name, PAnsiChar(Data^.lpData), Data^.cbData);
    try
      if Assigned(R.FOnTake) and R.FOnTake(Name) then Result := TAKEN;
    except
      Result := 0;
    end;
  end
  else
    Result := DefWindowProcW(Wnd, Msg, WP, LP);
end;

procedure RegisterReceiverClass;
var
  C: TWndClassW;
begin
  C := Default(TWndClassW);
  if GetClassInfoW(HInstance, PWideChar(ReceiverClass), @C) then Exit;
  C := Default(TWndClassW);
  C.lpfnWndProc := @ReceiverProc;
  C.hInstance := HInstance;
  C.lpszClassName := PWideChar(ReceiverClass);
  Windows.RegisterClassW(C);
end;

{ TListReceiver }

constructor TListReceiver.Create(AOnTake: TTakeList);
begin
  inherited Create;
  FOnTake := AOnTake;
  RegisterReceiverClass;
  FWnd := CreateWindowExW(0, PWideChar(ReceiverClass), nil, 0, 0, 0, 0, 0, MESSAGE_ONLY, 0, HInstance, nil);
  if FWnd <> 0 then SetWindowLongPtrW(FWnd, GWLP_USERDATA, PtrInt(Self));
end;

destructor TListReceiver.Destroy;
begin
  if FWnd <> 0 then
  begin
    SetWindowLongPtrW(FWnd, GWLP_USERDATA, 0);
    DestroyWindow(FWnd);
  end;
  inherited Destroy;
end;

function HandOverList(const AListFile: string): Boolean;
var
  Wnd: HWND;
  Data: TCopyDataStruct;
  Answer: PtrUInt;
  Pid: DWORD;
begin
  Result := False;
  if AListFile = '' then Exit;
  Data.dwData := COPY_ID;
  Data.cbData := Length(AListFile);
  Data.lpData := PAnsiChar(AListFile);
  Wnd := 0;
  repeat
    Wnd := FindWindowExW(MESSAGE_ONLY, Wnd, PWideChar(ReceiverClass), nil);
    if Wnd = 0 then Break;
    { the window that takes the list brings itself to the front }
    Pid := 0;
    GetWindowThreadProcessId(Wnd, @Pid);
    if Pid <> 0 then AllowForeground(Pid);
    Answer := 0;
    if (SendMessageTimeoutW(Wnd, WM_COPYDATA, 0, LPARAM(@Data), SMTO_ABORTIFHUNG, ANSWER_MS, @Answer) <> 0) and
       (Answer = TAKEN) then Exit(True);
  until False;
end;

function ReceiverOpen: Boolean;
begin
  Result := FindWindowExW(MESSAGE_ONLY, 0, PWideChar(ReceiverClass), nil) <> 0;
end;

function ClaimList(const AListFile: string; out AOwn: string): Boolean;
var
  Ext: string;
begin
  AOwn := AListFile;
  if not FileExists(AListFile) then Exit(False);
  Ext := ExtractFileExt(AListFile);
  AOwn := Copy(AListFile, 1, Length(AListFile) - Length(Ext)) + OWN_MARK + Ext;
  if not RenameFile(AListFile, AOwn) then
  begin
    AOwn := AListFile;
    { taken in this very moment, or held: a file that is still there is read as it is }
    Result := FileExists(AListFile);
  end
  else
    Result := True;
end;

end.
