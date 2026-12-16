program AulumicConverter;

{ ==============================================================================
  Aulumic Converter
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Converts music files between formats and sample rates. It stands alone: it
  is given files and folders - on the command line, in a text file that lists
  them, by its buttons or by dropping them on the window - and reads no data
  of another program.

  The windows, the decoders, the resampler and the tag readers are the units
  of Aulumic, compiled in from its source folder. One program file, no .lfm
  files, no packages besides the LCL.

  AulumicConverter.exe [<file or folder> ...] [--list=<text file>]
    --list=<file>          a text file in UTF-8 with one path per line
    --list-once=<file>     the same, deleted after reading when its name is
                           AulumicConvert_*.txt (how Aulumic hands files over)
    --make-icon=<file.ico> writes the application icon and exits
  Debug build only:
    --shot=<file.png>      renders the main window into a picture and exits
    --shot-format=<0..4>   with it: FLAC, WAV, AIFF, DSF or APE chosen
    --shot-options         with it: the Options tab
    --shot-select=<row>    with it: that row chosen (the line under the list)
    --shot-about           with it: pictures of the About window (<name>-about.png,
                           <name>-licences.png)
    --shot-help            with it: a picture of the help window too (<name>-help.png)
    --shot-run=<folder>    with it: the list is converted into that folder; pictures
                           while it runs (<name>-running.png), at its end and of
                           the report (<name>-report.png)
  =============================================================================}

{$mode objfpc}{$H+}

uses
  SysUtils, Classes, Windows,
  { the drawing layer (Direct2D) before the LCL: units are closed in the
    reverse order, so it is still there while the LCL destroys the windows }
  AuD2D, AuGfx,
  Interfaces, Forms,
  { the GUI library }
  AuAnim, AuTheme, AuIcons, AuControls, AuMenus, AuLists, AuForms, AuTitleBar, AuAppIcon,
  AuCrumbBar, AuFolderPicker,
  { the program }
  uOSUtils, uCrashTracer, ACWriters, ACFlacWriter, ACApeWriter, ACDsd, ACTags, ACStream, ACConvert, ACJobs, ACSettingsPane, ACReport, ACHandOver, ACSourceInfo, ACAlbumRows, AuHelp, ACAppMark, ACAbout, ACMainForm;

{$R *.res}
{ the help text, under the name the help viewer looks for }
{$R AulumicConverter_help.rc}
{ the notices of the work of others, the file that is shipped with the program }
{$R AulumicConverter_notices.rc}

const
  { the debug build's memory report, beside the program; a name of its own,
    because the player's heaptrc.log may lie in the same folder }
  HEAP_LOG = 'heaptrc_converter.log';

{ The manifest declares per-monitor V2 DPI awareness; this is the fallback
  in case the manifest is missing (it fails harmlessly otherwise). }
procedure MakeDpiAware;
type
  TSetContext = function(Ctx: THandle): BOOL; stdcall;
  TSetAware = function: BOOL; stdcall;
const
  DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = THandle(-4);
var
  Lib: HMODULE;
  F: TSetContext;
  F2: TSetAware;
begin
  Lib := GetModuleHandle('user32.dll');
  if Lib = 0 then Exit;
  F := TSetContext(GetProcAddress(Lib, 'SetProcessDpiAwarenessContext'));
  if Assigned(F) then
  begin
    F(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    Exit;
  end;
  F2 := TSetAware(GetProcAddress(Lib, 'SetProcessDPIAware'));
  if Assigned(F2) then F2();
end;

{$IFDEF DEBUG}
procedure CloseNote(const AText: string);
var
  F: TextFile;
  N: string;
begin
  N := ExtractFilePath(ParamStr(0)) + 'close.txt';
  AssignFile(F, N);
  if FileExists(N) then Append(F) else Rewrite(F);
  WriteLn(F, GetTickCount64, ' ', AText);
  CloseFile(F);
end;

type
  TCloser = class(TThread)
  protected
    procedure Execute; override;
  public
    constructor Create;
  end;

constructor TCloser.Create;
begin
  inherited Create(False);
  FreeOnTerminate := True;
end;

procedure TCloser.Execute;
var
  W: HWND;
begin
  while (ConverterForm.Job = nil) or not ConverterForm.Job.Finished do Sleep(50);
  CloseNote('job ended');
  Sleep(2000);
  W := FindWindowW(nil, 'Report');
  CloseNote('report window ' + IntToStr(W));
  if W <> 0 then PostMessage(W, WM_CLOSE, 0, 0);
  Sleep(2000);
  CloseNote('closing the main window');
  PostMessage(ConverterForm.Handle, WM_CLOSE, 0, 0);
end;

procedure ShotAbout(const AShot: string);
var
  F: TAuForm;
  Tab: Integer;
const
  NAMES: array[0..1] of string = ('-about.png', '-licences.png');
begin
  for Tab := 0 to 1 do
  begin
    F := CreateConverterAbout(nil, Tab);
    try
      F.Show;
      Application.ProcessMessages;
      F.SaveImage(ChangeFileExt(AShot, '') + NAMES[Tab]);
    finally
      F.Free;
    end;
  end;
end;

procedure ShotHelp(const AShot: string);
var
  H: TAuForm;
begin
  H := CreateHelpForm(nil, '');
  try
    H.Show;
    Application.ProcessMessages;
    H.SaveImage(ChangeFileExt(AShot, '') + '-help.png');
  finally
    H.Free;
  end;
end;

{ A job of the list into the folder of --shot-run, with a picture while it
  runs and one of the report; the picture of its end is made by the caller }
procedure ShotRun(AForm: TConverterForm; const AShot: string);
var
  Lines: TStringList;
  R: TReportForm;
  Taken, Again: Boolean;
  Base: string;
  AgainAlbums, AgainFiles: Integer;
  AgainDB: Double;
begin
  { --shot-again: the running picture is taken during a second pass (a stream that clipped) }
  Again := Application.HasOption('shot-again');
  Base := ChangeFileExt(AShot, '');
  AForm.NoReport := True;
  AForm.StartJob;
  if AForm.Job = nil then Exit;
  Taken := False;
  while not AForm.Job.Finished do
  begin
    Application.ProcessMessages;
    AForm.Job.AgainRunning(AgainAlbums, AgainFiles, AgainDB);
    if (not Taken) and (((not Again) and (AForm.Job.Progress >= 0.3)) or
       (Again and (AgainAlbums + AgainFiles > 0) and (AForm.Job.FileAt(1).State = jsRunning))) then
    begin
      AForm.CheckJob;
      Application.ProcessMessages;
      AForm.SaveImage(Base + '-running.png');
      Taken := True;
    end;
    Sleep(10);
  end;
  AForm.CheckJob;
  Application.ProcessMessages;
  Lines := TStringList.Create;
  try
    AForm.Job.Report(Lines);
    R := TReportForm.CreateReport(AForm, Lines, AForm.Job.Summary);
    try
      R.Show;
      Application.ProcessMessages;
      R.SaveImage(Base + '-report.png');
    finally
      R.Free;
    end;
  finally
    Lines.Free;
  end;
end;
{$ENDIF}

var
  Handed: Boolean;
  ListName: string;

begin
  { files from another program: a converter window that is open and idle
    takes them, and this start ends }
  Handed := False;
  if Application.HasOption('list-once') and (not Application.HasOption('shot')) then
  begin
    ListName := ExpandFileName(Application.GetOptionValue('list-once'));
    Handed := HandOverList(ListName);
    { nobody took it: the list becomes this start's own. A list that is gone
      while a window is open was taken by that window after all. }
    if (not Handed) and (not ClaimList(ListName, ClaimedList)) then
    begin
      ClaimedList := '';
      Handed := ReceiverOpen;
    end;
  end;
  if Handed then
  begin
    {$IFDEF DEBUG}
    { the window that took the list holds heaptrc.log: this start's report
      goes into a file of its own }
    {$if declared(UseHeapTrace)}
    if UseHeapTrace then SetHeapTraceOutput(ExtractFilePath(ParamStr(0)) + 'heaptrc_handover.log');
    {$endif}
    {$ENDIF}
    FreeOSUtilsSingletons;
    Exit;
  end;
  {$IFDEF DEBUG}
  { the memory leak report of the debug build goes to a file next to the exe
    (not into a message window at the end) }
  {$if declared(UseHeapTrace)}
  if UseHeapTrace then
  begin
    SysUtils.DeleteFile(ExtractFilePath(ParamStr(0)) + HEAP_LOG);
    SetHeapTraceOutput(ExtractFilePath(ParamStr(0)) + HEAP_LOG);
  end;
  {$endif}
  {$ENDIF}
  UseConverterMark;
  { --icon-preview=<file.png> [--icon-size=<px>]: the icon as a picture }
  if Application.HasOption('icon-preview') then
  begin
    if not SaveAppIconPng(Application.GetOptionValue('icon-preview'),
      StrToIntDef(Application.GetOptionValue('icon-size'), 256)) then ExitCode := 1;
    FreeOSUtilsSingletons;
    Exit;
  end;
  if Application.HasOption('make-icon') then
  begin
    if not SaveAppIconFile(Application.GetOptionValue('make-icon')) then ExitCode := 1;
    FreeOSUtilsSingletons;
    Exit;
  end;
  { the log of a crash gets a name of this program's own: the player's may lie
    in the same folder }
  CrashTraceFileName := 'AulumicConverter_trace.txt';
  HelpWindowTitle := APP_NAME + ' - Help';
  MakeDpiAware;
  Application.Scaled := False;          // all sizes are scaled by AuTheme.S()
  Application.Title := APP_NAME;
  {$PUSH}{$WARN 5044 OFF}   // MainFormOnTaskBar is Windows only (as is the whole program)
  Application.MainFormOnTaskBar := True;
  {$POP}
  Application.HintPause := 450;
  Application.HintHidePause := 6000;
  ApplyStartTheme;
  Application.Initialize;
  Application.CreateForm(TConverterForm, ConverterForm);
  {$IFDEF DEBUG}
  { --test-close=<folder>: the list is converted into that folder, then the
    window is closed as its cross does it; the times go into close.txt }
  if Application.HasOption('test-close') then
  begin
    ConverterForm.Show;
    ConverterForm.Pane.ShowAs(StrToIntDef(Application.GetOptionValue('shot-format'), 0), False,
      Application.GetOptionValue('test-close'));
    Application.ProcessMessages;
    ConverterForm.StartJob;
    { the window's own timer ends the job and shows the report; the helper
      closes the report after two seconds and then the window }
    TCloser.Create;
    Application.Run;
    CloseNote('run returned');
    FreeAndNil(ConverterForm);
    CloseNote('window freed');
    FreeOSUtilsSingletons;
    CloseNote('singletons freed');
    Exit;
  end;
  if Application.HasOption('shot') then
  begin
    { shown first: the controls get their places when the window has its handle }
    ConverterForm.Show;
    ConverterForm.Pane.ShowAs(StrToIntDef(Application.GetOptionValue('shot-format'), 0),
      Application.HasOption('shot-options'), Application.GetOptionValue('shot-run'));
    ConverterForm.UpdateSummary;
    Application.ProcessMessages;
    ConverterForm.WaitForInfo(5000);
    if Application.HasOption('shot-select') then
      ConverterForm.SelectRow(StrToIntDef(Application.GetOptionValue('shot-select'), 0));
    Application.ProcessMessages;
    if Application.HasOption('shot-help') then ShotHelp(Application.GetOptionValue('shot'));
    if Application.HasOption('shot-about') then ShotAbout(Application.GetOptionValue('shot'));
    if Application.HasOption('shot-run') then
      ShotRun(ConverterForm, Application.GetOptionValue('shot'));
    ConverterForm.SaveImage(Application.GetOptionValue('shot'));
    FreeAndNil(ConverterForm);
    FreeOSUtilsSingletons;
    Exit;
  end;
  {$ENDIF}
  Application.Run;
  { The window goes now, with its job and its threads. Left to the end of
    the program it would be taken apart after the units it uses have closed
    down (their locks are gone by then), and closing could hang. }
  FreeAndNil(ConverterForm);
  { what the unit initializations of the engine made }
  FreeOSUtilsSingletons;
end.
