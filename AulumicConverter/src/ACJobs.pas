unit ACJobs;

{ ==============================================================================
  AulumicConverter - ACJobs
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  A job: many files converted with one set of settings, several at a time.

  PlanTargets says where the new file of every source goes and what it is
  called. TConvertJob converts them on worker threads of low priority. Files
  that follow each other in one folder are looked at together: those that
  make one stream (ACConvert.AlbumRunLength) are converted by one call, every
  other file by a call of its own, so an album stays one stream and single
  files run side by side.

  The job has no window and calls nothing back: whoever shows it asks for
  its state (Counts, Progress, FileAt) as often as it likes, from any thread.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs, ACConvert;

const
  { conversions at a time, at most }
  MAX_JOB_THREADS = 8;
  { the sub folder of opSubFolder when no name is given }
  DEFAULT_SUB_FOLDER = 'Converted';

type
  { where the new files go }
  TOutputPlace = (
    opBeside,     // into the folder of each source
    opFolder,     // into one folder, with the sub folders the sources have below what they share
    opSubFolder); // into a sub folder of the folder of each source

  TJobSettings = record
    Options: TConvertOptions;
    Place: TOutputPlace;
    Folder: string;       // opFolder
    SubFolder: string;    // opSubFolder: its name ('': DEFAULT_SUB_FOLDER)
    Threads: Integer;     // conversions at a time; 0: DefaultJobThreads
  end;

  TJobState = (jsWaiting, jsRunning, jsDone,
    jsLeft,         // its new file was there already
    jsFailed, jsCancelled);

  TJobFile = record
    Source, Target: string;
    State: TJobState;
    Progress: Double;     // 0 .. 1 while it runs
    AgainDB: Double;      // made a second time, lowered by this to prevent clipping (0: not)
    Res: TConvertResult;  // once it has ended
  end;

  TJobCounts = record
    Total, Waiting, Running, Done, Left, Failed, Cancelled: Integer;
  end;

  TJobRange = record
    First, Count: Integer;
    Split: Boolean;       // one stream, or one file: not to be looked at again
  end;

  TJobTake = (tkGot, tkWait, tkEnd);

  TJobAgain = record
    First, Count: Integer;
    DB: Double;
  end;

  { TConvertJob }

  TConvertJob = class
  private
    FLock: TCriticalSection;
    FFiles: array of TJobFile;
    FSources: array of string;
    FSettings: TJobSettings;
    FQueue: array of TJobRange;
    FLooking: Integer;            // ranges a worker is still cutting into streams
    FWorkers: array of TThread;
    FActive: Integer;
    FStarted, FCancel: Boolean;
    FStartTick, FEndTick: QWord;
    FAlbums: Integer;             // albums being written as one stream
    FBusy: Integer;               // workers that hold files
    FAgain: array of TJobAgain;   // files and albums made a second time now
    function Take(out ARange: TJobRange): TJobTake;
    procedure RunRange(AWorker: TThread; ARange: TJobRange);
    procedure SetProgress(AFirst, ACount: Integer; AValue: Double);
    procedure SetTrack(AFirst, ACount, ACurrent: Integer; AFraction: Double);
    procedure SetChecked(AFirst, ACount: Integer; AFraction: Double);
    procedure SetAgain(AFirst, ACount: Integer; ADB: Double);
    procedure WorkerEnded;
    procedure RangeEnded;
    function StopAsked: Boolean;
  public
    { ASources: music files and tracks of cue sheets, in the order of the list }
    constructor Create(const ASources: array of string; const ASettings: TJobSettings);
    { a job that still runs is cancelled and waited for }
    destructor Destroy; override;
    procedure Start;
    { Files that are done stay; what is being written is taken away. }
    procedure Cancel;
    function Finished: Boolean;
    procedure WaitFor;
    function Count: Integer;
    function FileAt(AIndex: Integer): TJobFile;
    function Counts: TJobCounts;
    { 0 .. 1 over all files }
    function Progress: Double;
    { albums being written now, each as one stream on one worker }
    function AlbumsRunning: Integer;
    { workers that hold files now (a file, or an album as one stream): at most ThreadCount }
    function BusyWorkers: Integer;
    { what is being made a second time now, lowered to prevent clipping: albums as one
      stream, single files, and the level of the first of them (dB, below 0) }
    procedure AgainRunning(out AAlbums, AFiles: Integer; out ADB: Double);
    function ThreadCount: Integer;
    function Cancelled: Boolean;
    { since Start, up to the end of the job }
    function Seconds: Double;
    { what became of one file, as one line }
    function FileLine(AIndex: Integer): string;
    function Summary: string;
    { a line for every file, an empty line, the summary }
    procedure Report(ALines: TStrings);
  end;

{ A name a folder can have: without the characters a path keeps for itself,
  without blanks and full stops at its two ends; DEFAULT_SUB_FOLDER when nothing
  is left }
function CleanFolderName(const AName: string): string;

const
  { the share of a file's progress that writing it takes; the rest is the
    check that reads it again }
  CONVERT_SHARE = 0.9;

{ the processor's cores but one, from 1 to 8 }
function DefaultJobThreads: Integer;
function DefaultJobSettings: TJobSettings;

{ The full name of the new file of every source. No two are the same, and
  none is the name of a source: a name that is taken gets " (2)", " (3)" ... }
procedure PlanTargets(const ASources: array of string; const ASettings: TJobSettings;
  out ATargets: TStringArray);

implementation

uses
  Math, LazUTF8, AuAudioTypes, ACTags;

const

  ES_SYSTEM_REQUIRED = $00000001;
  ES_CONTINUOUS = $80000000;

function SetExecState(AFlags: Cardinal): Cardinal; stdcall; external 'kernel32' name 'SetThreadExecutionState';

function DefaultJobThreads: Integer;
begin
  Result := TThread.ProcessorCount - 1;
  if Result < 1 then Result := 1;
  if Result > MAX_JOB_THREADS then Result := MAX_JOB_THREADS;
end;

function CleanFolderName(const AName: string): string;
const
  NOT_IN_A_NAME = ['\', '/', ':', '*', '?', '"', '<', '>', '|'];
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(AName) do
    if (not (AName[I] in NOT_IN_A_NAME)) and (AName[I] >= ' ') then Result := Result + AName[I];
  Result := Trim(Result);
  while (Result <> '') and (Result[Length(Result)] in ['.', ' ']) do SetLength(Result, Length(Result) - 1);
  while (Result <> '') and (Result[1] in ['.', ' ']) do Delete(Result, 1, 1);
  if Result = '' then Result := DEFAULT_SUB_FOLDER;
end;

function DefaultJobSettings: TJobSettings;
begin
  Result := Default(TJobSettings);
  Result.Options := DefaultConvertOptions;
  Result.Place := opBeside;
end;

{ the folder of the music file, with its delimiter }
function FolderOf(const ASource: string): string;
begin
  Result := ExtractFilePath(ExpandFileName(CueRealFile(ASource)));
end;

function StartsWith(const AText, AStart: string): Boolean;
begin
  Result := (Length(AText) >= Length(AStart)) and
    (UTF8CompareText(Copy(AText, 1, Length(AStart)), AStart) = 0);
end;

{ the folder all sources lie in or below; '' when there is none }
function SharedFolder(const ASources: array of string): string;
var
  I: Integer;
  F, Parent: string;
begin
  Result := '';
  if Length(ASources) = 0 then Exit;
  Result := FolderOf(ASources[0]);
  for I := 1 to High(ASources) do
  begin
    F := FolderOf(ASources[I]);
    while (Result <> '') and not StartsWith(F, Result) do
    begin
      Parent := ExtractFilePath(ExcludeTrailingPathDelimiter(Result));
      if (Parent = Result) or (Length(Parent) >= Length(Result)) then Result := '' else Result := Parent;
    end;
    if Result = '' then Exit;
  end;
  { a drive letter alone shares nothing worth keeping }
  if (Result <> '') and (Result[Length(Result)] <> PathDelim) then Result := '';
end;

procedure PlanTargets(const ASources: array of string; const ASettings: TJobSettings;
  out ATargets: TStringArray);
var
  Seen: TStringList;
  Base, Dir, Rel, Name, Ext, Full: string;
  I, N: Integer;
begin
  ATargets := nil;
  SetLength(ATargets, Length(ASources));
  Ext := TargetExtension(ASettings.Options.Target);
  Base := '';
  if ASettings.Place = opFolder then Base := SharedFolder(ASources);
  Seen := TStringList.Create;
  try
    Seen.Sorted := True;
    Seen.Duplicates := dupIgnore;
    { the name of a source is taken: no new file gets it }
    for I := 0 to High(ASources) do
      Seen.Add(UTF8LowerCase(ExpandFileName(CueRealFile(ASources[I]))));
    for I := 0 to High(ASources) do
    begin
      Dir := FolderOf(ASources[I]);
      if ASettings.Place = opFolder then
      begin
        if Base <> '' then Rel := Copy(Dir, Length(Base) + 1, MaxInt)
        else
          { nothing shared: the whole path below the folder, the drive as a folder }
          Rel := StringReplace(Dir, ':', '', [rfReplaceAll]);
        while (Rel <> '') and (Rel[1] = PathDelim) do Delete(Rel, 1, 1);
        Dir := IncludeTrailingPathDelimiter(ExpandFileName(ASettings.Folder)) + Rel;
      end
      else if ASettings.Place = opSubFolder then
        Dir := Dir + CleanFolderName(ASettings.SubFolder) + PathDelim;
      Name := SuggestedName(ASources[I]);
      Full := Dir + Name + Ext;
      N := 1;
      while Seen.IndexOf(UTF8LowerCase(Full)) >= 0 do
      begin
        Inc(N);
        Full := Dir + Name + Format(' (%d)', [N]) + Ext;
      end;
      Seen.Add(UTF8LowerCase(Full));
      ATargets[I] := Full;
    end;
  finally
    Seen.Free;
  end;
end;

type
  { TJobWorker }

  TJobWorker = class(TThread)
  private
    FJob: TConvertJob;
    FFirst, FCount: Integer;      // the files it converts now
    FSawTrack: Boolean;           // the conversion says which of them it writes
  protected
    procedure Execute; override;
  public
    constructor Create(AJob: TConvertJob);
    function Tell(AStage: TConvertStage; AFraction: Double): Boolean;
  end;

constructor TJobWorker.Create(AJob: TConvertJob);
begin
  FJob := AJob;
  inherited Create(True);
  FreeOnTerminate := False;
end;

function TJobWorker.Tell(AStage: TConvertStage; AFraction: Double): Boolean;
begin
  if AStage = cgAgain then
  begin
    { a stream that clipped begins again, lower }
    FJob.SetAgain(FFirst, FCount, AFraction);
    Exit(not FJob.StopAsked);
  end;
  if AStage = cgTrack then
  begin
    { the files of an album as one stream are written one after the other }
    FSawTrack := True;
    if AFraction < 0 then AFraction := 0;
    FJob.SetTrack(FFirst, FCount, FFirst + Trunc(AFraction), Frac(AFraction));
    Exit(not FJob.StopAsked);
  end;
  if AFraction < 0 then AFraction := 0;
  if AFraction > 1 then AFraction := 1;
  if AStage = cgCheck then FJob.SetChecked(FFirst, FCount, AFraction)
  else if not FSawTrack then FJob.SetProgress(FFirst, FCount, AFraction * CONVERT_SHARE);
  Result := not FJob.StopAsked;
end;

procedure TJobWorker.Execute;
var
  R: TJobRange;
  Ended: Boolean;
begin
  { the PC does not go to sleep while files are converted }
  SetExecState(ES_CONTINUOUS or ES_SYSTEM_REQUIRED);
  try
    Ended := False;
    repeat
      case FJob.Take(R) of
        tkGot:
          try
            FJob.RunRange(Self, R);
          finally
            FJob.RangeEnded;
          end;
        tkWait: Sleep(5);
        tkEnd: Ended := True;
      end;
    until Ended;
  finally
    SetExecState(ES_CONTINUOUS);
    FJob.WorkerEnded;
  end;
end;

{ TConvertJob }

constructor TConvertJob.Create(const ASources: array of string; const ASettings: TJobSettings);
var
  Targets: TStringArray;
  I, First: Integer;

  procedure Put(AFirst, ACount: Integer);
  begin
    SetLength(FQueue, Length(FQueue) + 1);
    FQueue[High(FQueue)].First := AFirst;
    FQueue[High(FQueue)].Count := ACount;
    FQueue[High(FQueue)].Split := ACount = 1;
  end;

begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FSettings := ASettings;
  if FSettings.Threads <= 0 then FSettings.Threads := DefaultJobThreads;
  if FSettings.Threads > MAX_JOB_THREADS then FSettings.Threads := MAX_JOB_THREADS;
  PlanTargets(ASources, FSettings, Targets);
  SetLength(FSources, Length(ASources));
  for I := 0 to High(ASources) do FSources[I] := ASources[I];
  { for as long as the job lives, none of its new files replaces one of them }
  ProtectSources(FSources);
  SetLength(FFiles, Length(ASources));
  for I := 0 to High(ASources) do
  begin
    FFiles[I] := Default(TJobFile);
    FFiles[I].Source := ASources[I];
    FFiles[I].Target := Targets[I];
  end;
  { files that follow each other in one folder wait together }
  First := 0;
  for I := 1 to Length(FFiles) do
    if (I = Length(FFiles)) or (UTF8CompareText(FolderOf(ASources[I]), FolderOf(ASources[First])) <> 0) then
    begin
      Put(First, I - First);
      First := I;
    end;
end;

destructor TConvertJob.Destroy;
var
  I: Integer;
begin
  Cancel;
  for I := 0 to High(FWorkers) do
  begin
    FWorkers[I].WaitFor;
    FWorkers[I].Free;
  end;
  UnprotectSources(FSources);
  FLock.Free;
  inherited Destroy;
end;

procedure TConvertJob.Start;
var
  I, N: Integer;
begin
  if FStarted then Exit;
  FStarted := True;
  FStartTick := GetTickCount64;
  FEndTick := FStartTick;
  N := FSettings.Threads;
  if N > Length(FFiles) then N := Length(FFiles);
  SetLength(FWorkers, N);
  FActive := N;
  for I := 0 to N - 1 do
  begin
    FWorkers[I] := TJobWorker.Create(Self);
    FWorkers[I].Priority := tpLower;
  end;
  for I := 0 to N - 1 do FWorkers[I].Start;
end;

procedure TConvertJob.Cancel;
var
  I, J: Integer;
begin
  FLock.Enter;
  try
    if FCancel then Exit;
    FCancel := True;
    { what no worker has begun }
    for I := 0 to High(FQueue) do
      for J := FQueue[I].First to FQueue[I].First + FQueue[I].Count - 1 do
        FFiles[J].State := jsCancelled;
    FQueue := nil;
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.StopAsked: Boolean;
begin
  Result := FCancel;
end;

function TConvertJob.Take(out ARange: TJobRange): TJobTake;
var
  I: Integer;
begin
  ARange := Default(TJobRange);
  FLock.Enter;
  try
    if FCancel then Exit(tkEnd);
    if Length(FQueue) = 0 then
    begin
      { a worker that is cutting a folder into streams may hand files back }
      if FLooking > 0 then Exit(tkWait);
      Exit(tkEnd);
    end;
    ARange := FQueue[0];
    for I := 1 to High(FQueue) do FQueue[I - 1] := FQueue[I];
    SetLength(FQueue, Length(FQueue) - 1);
    if not ARange.Split then Inc(FLooking);
    Inc(FBusy);
    Result := tkGot;
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.RunRange(AWorker: TThread; ARange: TJobRange);
var
  Src, Tgt: array of string;
  Got: TConvertResults;
  I, N: Integer;
  Why: string;
  Stop: Boolean;
begin
  Src := nil;
  Tgt := nil;
  Got := nil;
  if not ARange.Split then
  begin
    { the files at its start that make one stream are this worker's; the
      others go back to the front of the queue }
    SetLength(Src, ARange.Count);
    for I := 0 to ARange.Count - 1 do Src[I] := FFiles[ARange.First + I].Source;
    try
      N := AlbumRunLength(Src, 0, FSettings.Options, @StopAsked);
    except
      N := 1;
    end;
    if (N < 1) or (N > ARange.Count) then N := 1;
    FLock.Enter;
    try
      Dec(FLooking);
      if N < ARange.Count then
      begin
        if FCancel then
          for I := ARange.First + N to ARange.First + ARange.Count - 1 do FFiles[I].State := jsCancelled
        else
        begin
          SetLength(FQueue, Length(FQueue) + 1);
          for I := High(FQueue) downto 1 do FQueue[I] := FQueue[I - 1];
          FQueue[0].First := ARange.First + N;
          FQueue[0].Count := ARange.Count - N;
          FQueue[0].Split := ARange.Count - N = 1;
        end;
      end;
      ARange.Count := N;
    finally
      FLock.Leave;
    end;
  end;

  FLock.Enter;
  try
    Stop := FCancel;
    for I := ARange.First to ARange.First + ARange.Count - 1 do
      if Stop then FFiles[I].State := jsCancelled
      else
      begin
        FFiles[I].State := jsRunning;
        FFiles[I].Progress := 0;
      end;
  finally
    FLock.Leave;
  end;
  if Stop then Exit;

  SetLength(Src, ARange.Count);
  SetLength(Tgt, ARange.Count);
  for I := 0 to ARange.Count - 1 do
  begin
    Src[I] := FFiles[ARange.First + I].Source;
    Tgt[I] := FFiles[ARange.First + I].Target;
  end;
  TJobWorker(AWorker).FFirst := ARange.First;
  TJobWorker(AWorker).FCount := ARange.Count;
  TJobWorker(AWorker).FSawTrack := False;
  if ARange.Count > 1 then
  begin
    FLock.Enter;
    try
      Inc(FAlbums);
    finally
      FLock.Leave;
    end;
  end;
  Why := '';
  try
    ConvertAlbum(Src, Tgt, FSettings.Options, @TJobWorker(AWorker).Tell, Got);
  except
    on E: Exception do
    begin
      Got := nil;
      Why := E.Message;
      if Why = '' then Why := E.ClassName;
    end;
  end;

  FLock.Enter;
  try
    for I := 0 to ARange.Count - 1 do
      with FFiles[ARange.First + I] do
      begin
        if Length(Got) = ARange.Count then Res := Got[I]
        else
        begin
          Res := Default(ACConvert.TConvertResult);
          Res.Status := csWriteFailed;
          Res.Message := Why;
        end;
        case Res.Status of
          csDone:
            begin
              State := jsDone;
              if Res.TargetFile <> '' then Target := Res.TargetFile;
            end;
          csTargetExists: State := jsLeft;
          csCancelled: State := jsCancelled;
        else
          State := jsFailed;
        end;
        Progress := 1;
      end;
    if ARange.Count > 1 then Dec(FAlbums);
    for I := 0 to High(FAgain) do
      if FAgain[I].First = ARange.First then
      begin
        Delete(FAgain, I, 1);
        Break;
      end;  finally
    FLock.Leave;
  end;
end;

{ An album as one stream: the files in front of ACurrent are written, ACurrent
  is AFraction written, those behind it wait their turn }
procedure TConvertJob.SetTrack(AFirst, ACount, ACurrent: Integer; AFraction: Double);
var
  I: Integer;
begin
  FLock.Enter;
  try
    for I := AFirst to AFirst + ACount - 1 do
      with FFiles[I] do
        if State in [jsWaiting, jsRunning] then
          if I < ACurrent then
          begin
            State := jsRunning;
            Progress := CONVERT_SHARE;
          end
          else if I = ACurrent then
          begin
            State := jsRunning;
            Progress := EnsureRange(AFraction, 0.0, 1.0) * CONVERT_SHARE;
          end
          else
          begin
            State := jsWaiting;
            Progress := 0;
          end;
  finally
    FLock.Leave;
  end;
end;

{ The check reads the new files again one after the other: AFraction is how
  far it is over all of them }
procedure TConvertJob.SetChecked(AFirst, ACount: Integer; AFraction: Double);
var
  I: Integer;
begin
  FLock.Enter;
  try
    for I := AFirst to AFirst + ACount - 1 do
      with FFiles[I] do
        if State in [jsWaiting, jsRunning] then
        begin
          State := jsRunning;
          Progress := CONVERT_SHARE + EnsureRange(AFraction * ACount - (I - AFirst), 0.0, 1.0) * (1 - CONVERT_SHARE);
        end;
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.RangeEnded;
begin
  FLock.Enter;
  try
    Dec(FBusy);
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.BusyWorkers: Integer;
begin
  FLock.Enter;
  try
    Result := FBusy;
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.SetAgain(AFirst, ACount: Integer; ADB: Double);
var
  I: Integer;
begin
  FLock.Enter;
  try
    for I := AFirst to AFirst + ACount - 1 do
      with FFiles[I] do
        if State in [jsWaiting, jsRunning] then
        begin
          AgainDB := ADB;
          Progress := 0;
          { the first file is written first again, the others wait their turn }
          if I = AFirst then State := jsRunning else State := jsWaiting;
        end;
    SetLength(FAgain, Length(FAgain) + 1);
    FAgain[High(FAgain)].First := AFirst;
    FAgain[High(FAgain)].Count := ACount;
    FAgain[High(FAgain)].DB := ADB;
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.AgainRunning(out AAlbums, AFiles: Integer; out ADB: Double);
var
  I: Integer;
begin
  AAlbums := 0;
  AFiles := 0;
  ADB := 0;
  FLock.Enter;
  try
    for I := 0 to High(FAgain) do
    begin
      if FAgain[I].Count > 1 then Inc(AAlbums) else Inc(AFiles);
      if I = 0 then ADB := FAgain[I].DB;
    end;
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.AlbumsRunning: Integer;
begin
  FLock.Enter;
  try
    Result := FAlbums;
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.SetProgress(AFirst, ACount: Integer; AValue: Double);
var
  I: Integer;
begin
  FLock.Enter;
  try
    for I := AFirst to AFirst + ACount - 1 do FFiles[I].Progress := AValue;
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.WorkerEnded;
begin
  FLock.Enter;
  try
    Dec(FActive);
    if FActive = 0 then FEndTick := GetTickCount64;
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.Finished: Boolean;
begin
  FLock.Enter;
  try
    Result := FStarted and (FActive = 0);
  finally
    FLock.Leave;
  end;
end;

procedure TConvertJob.WaitFor;
begin
  if not FStarted then Exit;
  while not Finished do Sleep(5);
end;

function TConvertJob.Count: Integer;
begin
  Result := Length(FFiles);
end;

function TConvertJob.FileAt(AIndex: Integer): TJobFile;
begin
  FLock.Enter;
  try
    Result := FFiles[AIndex];
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.Counts: TJobCounts;
var
  I: Integer;
begin
  Result := Default(TJobCounts);
  FLock.Enter;
  try
    Result.Total := Length(FFiles);
    for I := 0 to High(FFiles) do
      case FFiles[I].State of
        jsWaiting: Inc(Result.Waiting);
        jsRunning: Inc(Result.Running);
        jsDone: Inc(Result.Done);
        jsLeft: Inc(Result.Left);
        jsFailed: Inc(Result.Failed);
        jsCancelled: Inc(Result.Cancelled);
      end;
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.Progress: Double;
var
  I: Integer;
  Sum: Double;
begin
  Result := 0;
  Sum := 0;
  FLock.Enter;
  try
    if Length(FFiles) = 0 then Exit(1);
    for I := 0 to High(FFiles) do
      case FFiles[I].State of
        jsWaiting: ;
        jsRunning: Sum := Sum + FFiles[I].Progress;
      else
        Sum := Sum + 1;
      end;
    Result := Sum / Length(FFiles);
  finally
    FLock.Leave;
  end;
end;

function TConvertJob.ThreadCount: Integer;
begin
  Result := FSettings.Threads;
end;

function TConvertJob.Cancelled: Boolean;
begin
  Result := FCancel;
end;

function TConvertJob.Seconds: Double;
var
  Last: QWord;
begin
  if not FStarted then Exit(0);
  FLock.Enter;
  try
    if FActive = 0 then Last := FEndTick else Last := GetTickCount64;
  finally
    FLock.Leave;
  end;
  Result := (Last - FStartTick) / 1000;
end;

function TConvertJob.FileLine(AIndex: Integer): string;
var
  F: TJobFile;
  Name, Notes: string;

  procedure Note(const AText: string);
  begin
    if Notes <> '' then Notes := Notes + '; ';
    Notes := Notes + AText;
  end;

begin
  Result := '';
  F := FileAt(AIndex);
  Name := F.Source;
  Notes := '';
  case F.State of
    jsWaiting: Result := 'Waiting: ' + Name;
    jsRunning: Result := 'Running: ' + Name;
    jsDone:
      begin
        Result := 'Done: ' + Name + ' -> ' + F.Target;
        if F.Res.LoweredDB < 0 then
          Note(Format('lowered by %.1f dB to prevent clipping', [-F.Res.LoweredDB], DefaultFormatSettings));
        if F.Res.ClippedSamples = 1 then Note('1 sample clipped')
        else if F.Res.ClippedSamples > 1 then Note(Format('%d samples clipped', [F.Res.ClippedSamples]));
        if F.Res.TagNote <> '' then Note(F.Res.TagNote);
        if Notes <> '' then Result := Result + ' (' + Notes + ')';
      end;
    jsLeft: Result := 'Left: ' + Name + ' (the file is there already: ' + F.Target + ')';
    jsFailed: Result := 'Failed: ' + Name + ' (' + F.Res.Message + ')';
    jsCancelled: Result := 'Cancelled: ' + Name;
  end;
end;

function TConvertJob.Summary: string;
var
  C: TJobCounts;
  S: Double;
  Time: string;

  function Files(N: Integer): string;
  begin
    if N = 1 then Result := '1 file' else Result := Format('%d files', [N]);
  end;

begin
  C := Counts;
  S := Seconds;
  if S >= 60 then Time := Format('%d min %d s', [Trunc(S) div 60, Trunc(S) mod 60])
  else Time := Format('%d s', [Round(S)]);
  if Cancelled and (C.Cancelled > 0) then
    Result := Format('Cancelled: %d of %s converted', [C.Done, Files(C.Total)])
  else
    Result := Files(C.Done) + ' converted in ' + Time;
  if C.Left > 0 then Result := Result + Format(', %d left (already there)', [C.Left]);
  if C.Failed > 0 then Result := Result + Format(', %d failed', [C.Failed]);
  Result := Result + '.';
end;

procedure TConvertJob.Report(ALines: TStrings);
var
  I: Integer;
begin
  for I := 0 to Count - 1 do ALines.Add(FileLine(I));
  ALines.Add('');
  ALines.Add(Summary);
end;

end.
