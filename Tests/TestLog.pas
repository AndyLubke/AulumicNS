unit TestLog;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestLog
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Tests for the saved log (TAppLog.SaveSession) in a scratch folder: the log
  of a session with an error has a file of its own that later sessions do not
  write over, a session has one such file however often it is saved, only the
  newest few are kept, and a log saved by hand from the Log window is never
  taken for one of them.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestLog = class(TTestCase)
  private
    FDir: string;
    FChangesElsewhere: Integer;   // OnChanged calls on another thread than the main one
    procedure LogChanged(Sender: TObject);
    function TextOf(const AFile: string): string;
    function ErrorFiles: TStringList;
    function AnyErrorFileHolds(const AText: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheLogOfASessionWithAnErrorIsKept;
    procedure ASessionHasOneErrorFile;
    procedure OnlyTheNewestErrorFilesStay;
    procedure ASessionWithoutAnErrorWritesNoErrorFile;
    procedure LinesFromAnotherThreadArriveOnTheMainThread;
    procedure ALineIsKnownByItsLevelWhateverThePcsTimeLooksLike;
  end;

implementation

uses
  FileUtil, AuLog, TestHelpers;

procedure TTestLog.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestLog.TearDown;
begin
  DeleteDirectory(FDir, False);
end;

function TTestLog.TextOf(const AFile: string): string;
var
  SL: TStringList;
begin
  Result := '';
  if not FileExists(AFile) then Exit;
  SL := TStringList.Create;
  try
    SL.LoadFromFile(AFile);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

{ the names of the error logs in the folder, sorted }
function TTestLog.ErrorFiles: TStringList;
var
  SR: TSearchRec;
begin
  Result := TStringList.Create;
  if FindFirst(FDir + '*.txt', faAnyFile, SR) = 0 then
  begin
    repeat
      if IsErrorLogName(SR.Name) then Result.Add(SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  Result.Sort;
end;

function TTestLog.AnyErrorFileHolds(const AText: string): Boolean;
var
  L: TStringList;
  I: Integer;
begin
  Result := False;
  L := ErrorFiles;
  try
    for I := 0 to L.Count - 1 do
      if Pos(AText, TextOf(FDir + L[I])) > 0 then Exit(True);
  finally
    L.Free;
  end;
end;

{ An unhandled exception is logged and saved; the session ends without a
  clean exit. The next session has no error and saves its log at exit
  ("Always save the log"): the lines of the fault must still be in a file. }
procedure TTestLog.TheLogOfASessionWithAnErrorIsKept;
var
  First, Second: TAppLog;
begin
  First := TAppLog.Create;
  Second := TAppLog.Create;
  try
    First.Add('the first session starts');
    First.Add('[Unhandled Exception] the fault of the first session', False, True);
    AssertTrue('saved at the exception', First.SaveSession(FDir, True));

    Second.Add('the second session starts');
    AssertTrue('saved at the exit', Second.SaveSession(FDir, False));

    AssertTrue('The log of every exit holds the second session',
      Pos('the second session starts', TextOf(FDir + LOG_FILE_NAME)) > 0);
    AssertTrue('The fault of the first session is still in a file',
      AnyErrorFileHolds('the fault of the first session'));
  finally
    First.Free;
    Second.Free;
  end;
end;

{ saved at each exception and at the exit: one file, with all of it }
procedure TTestLog.ASessionHasOneErrorFile;
var
  L: TAppLog;
  Files: TStringList;
begin
  L := TAppLog.Create;
  try
    L.Add('a fault', False, True);
    L.SaveSession(FDir, True);
    L.Add('another fault', False, True);
    L.SaveSession(FDir, True);
    L.Add('closing');
    L.SaveSession(FDir, False);
    Files := ErrorFiles;
    try
      AssertEquals('One error log for the session', 1, Files.Count);
      AssertTrue('with its last line', Pos('closing', TextOf(FDir + Files[0])) > 0);
      AssertTrue('and its first fault', Pos('a fault', TextOf(FDir + Files[0])) > 0);
    finally
      Files.Free;
    end;
    AssertTrue('The log of every exit is written too', Pos('closing', TextOf(FDir + LOG_FILE_NAME)) > 0);
  finally
    L.Free;
  end;
end;

procedure TTestLog.OnlyTheNewestErrorFilesStay;
const
  BY_HAND = 'AulumicNSLog_20260101_1200.txt';
var
  L: TAppLog;
  I: Integer;
  Files, Hand: TStringList;
begin
  { a log saved from the Log window into the same folder }
  Hand := TStringList.Create;
  try
    Hand.Text := 'saved by hand';
    Hand.SaveToFile(FDir + BY_HAND);
  finally
    Hand.Free;
  end;
  AssertFalse('A log saved by hand is no error log', IsErrorLogName(BY_HAND));

  for I := 1 to LOG_ERROR_FILES_KEPT + 3 do
  begin
    L := TAppLog.Create;
    try
      L.Add(Format('the fault of session %d.', [I]), False, True);
      AssertTrue(L.SaveSession(FDir, True));
    finally
      L.Free;
    end;
  end;
  Files := ErrorFiles;
  try
    AssertEquals('The newest few', LOG_ERROR_FILES_KEPT, Files.Count);
  finally
    Files.Free;
  end;
  AssertTrue('The newest is there', AnyErrorFileHolds(Format('the fault of session %d.', [LOG_ERROR_FILES_KEPT + 3])));
  AssertFalse('The oldest is gone', AnyErrorFileHolds('the fault of session 1.'));
  AssertFalse('The third is gone', AnyErrorFileHolds('the fault of session 3.'));
  AssertTrue('The fourth is there', AnyErrorFileHolds('the fault of session 4.'));
  AssertTrue('The log saved by hand stays', FileExists(FDir + BY_HAND));
end;

procedure TTestLog.ASessionWithoutAnErrorWritesNoErrorFile;
var
  L: TAppLog;
  Files: TStringList;
begin
  L := TAppLog.Create;
  try
    L.Add('nothing went wrong');
    AssertTrue('Nothing to save is no failure', L.SaveSession(FDir, True));
    AssertFalse('Not saved without an error', FileExists(FDir + LOG_FILE_NAME));
    AssertTrue(L.SaveSession(FDir, False));
    AssertTrue('Saved when asked for every exit', FileExists(FDir + LOG_FILE_NAME));
    Files := ErrorFiles;
    try
      AssertEquals('No error log', 0, Files.Count);
    finally
      Files.Free;
    end;
  finally
    L.Free;
  end;
end;

{ ---- lines from another thread ---- }

type
  TLogWriterThread = class(TThread)
  private
    FLog: TAppLog;
    FCount: Integer;
  protected
    procedure Execute; override;
  public
    constructor Create(ALog: TAppLog; ACount: Integer);
  end;

constructor TLogWriterThread.Create(ALog: TAppLog; ACount: Integer);
begin
  FLog := ALog;
  FCount := ACount;
  inherited Create(False);
end;

procedure TLogWriterThread.Execute;
var
  I: Integer;
begin
  for I := 1 to FCount do
    if Odd(I) then FLog.Add('from the other thread ' + IntToStr(I), False, I mod 10 = 1)
    else FLog.AddWarning('a warning from the other thread ' + IntToStr(I));
end;

procedure TTestLog.LogChanged(Sender: TObject);
begin
  if GetCurrentThreadId <> MainThreadID then Inc(FChangesElsewhere);
end;

{ Two threads write into the log at the same time. Every line arrives, the
  lists are only touched by the main thread, and the listener (the Log
  window) is only ever told on the main thread }
procedure TTestLog.LinesFromAnotherThreadArriveOnTheMainThread;
const
  N = 2000;
var
  Log: TAppLog;
  W: TLogWriterThread;
  I, FromOther, Warnings: Integer;
begin
  FChangesElsewhere := 0;
  Log := TAppLog.Create;
  try
    Log.OnChanged := @LogChanged;
    W := TLogWriterThread.Create(Log, N);
    try
      for I := 1 to N do
        Log.Add('from the main thread ' + IntToStr(I));
      W.WaitFor;
    finally
      W.Free;
    end;
    AssertEquals('The listener was never told on the other thread', 0, FChangesElsewhere);
    FromOther := 0;
    Warnings := 0;
    for I := 0 to Log.Lines.Count - 1 do
    begin
      if Pos('from the other thread', Log.Lines[I]) > 0 then Inc(FromOther);
      if (Pos('a warning from the other thread', Log.Lines[I]) > 0) and (LogLineLevel(Log.Lines[I]) = 1) then
        Inc(Warnings);
    end;
    AssertEquals('Every line of both threads is there', 2 * N, Log.Lines.Count);
    AssertEquals('Those of the other thread among them', N, FromOther);
    AssertEquals('Its warnings are warnings', N div 2, Warnings);
    AssertTrue('Its errors count as errors', Log.HasErrors);
    AssertTrue('The window gets them too', Log.Shown.Count = 2 * N);
  finally
    Log.Free;
  end;
  // the notice the other thread left for the main thread's message loop
  CheckSynchronize(0);
end;

{ The level of a line is read from its text (the Log window's filter): the
  time in front is written the same way on every PC, also one whose times
  look like 12.34.56 }
procedure TTestLog.ALineIsKnownByItsLevelWhateverThePcsTimeLooksLike;
var
  Old: TFormatSettings;
  L: TAppLog;
begin
  Old := DefaultFormatSettings;
  L := TAppLog.Create;
  try
    DefaultFormatSettings.TimeSeparator := '.';
    DefaultFormatSettings.DecimalSeparator := ',';
    L.Add('an error', False, True);
    L.AddWarning('a warning');
    L.Add('a line', False, False);
    AssertEquals(3, L.Lines.Count);
    AssertEquals(':', L.Lines[0][3]);
    AssertEquals(':', L.Lines[0][6]);
    AssertEquals('An error', 2, LogLineLevel(L.Lines[0]));
    AssertEquals('A warning', 1, LogLineLevel(L.Lines[1]));
    AssertEquals('A line', 0, LogLineLevel(L.Lines[2]));
  finally
    DefaultFormatSettings := Old;
    L.Free;
  end;
end;

initialization
  RegisterTest(TTestLog);

end.
