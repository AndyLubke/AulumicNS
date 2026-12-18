unit AuWaveform;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - AuWaveform
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The loudness shape of a track, for a seek bar that shows it: a row of
  columns (WAVE_COLS), each with the highest sample and the RMS level of its
  part of the track. Nothing is stored: the shape is worked out when it is
  asked for and lives in memory.

  ReadWaveform fills a TWaveform from the file:
    PCM files  every sample, read through the file's own decoder (and the
               window of a cue track); all channels count, none is mixed
    DSD files  no conversion: the ones of every window of DSD bits are
               counted (WAVE_DSD_WINDOW bits at DSD64, in proportion at the
               higher rates), which is the signal through a plain averaging
               filter - within about half a dB of the converted signal and
               many times faster
  The columns are filled from the first to the last; Filled says how many
  are ready, so a reader on another thread may draw what is there.

  TWaveformThread does that on a thread that runs in the background mode of
  Windows (lowest processor, disk and memory priority), so playback is never
  kept waiting. TWaveformService keeps the shapes of two tracks - the one
  that plays and the one that follows - and belongs to one thread (the UI
  thread): Want names the two tracks, Find hands a shape out, Tick moves
  things on.

  A file that is about to be replaced (a tag save) must not be held open:
  WaveformFileBusy, when set, is asked before a file is opened and again
  between blocks; a read that meets it ends, and the service starts it again
  once the file is free.
  ============================================================================}

interface

uses
  Classes, SysUtils;

const
  WAVE_COLS       = 400;
  WAVE_DSD_WINDOW = 256;    // bits of one window at DSD64

type
  TWaveState = (
    wsWorking,   // being read; the columns up to Filled are ready
    wsDone,      // every column is ready
    wsFailed,    // the file could not be read
    wsStopped    // ended before the last column: asked to stop, or the file is wanted elsewhere
  );

  TWaveStopFunc = function: Boolean of object;
  TWaveBusyFunc = function(const AFile: string): Boolean;

  { TWaveform }

  TWaveform = class
  private
    FFileName: string;
    FCols: Integer;
    FPeak, FRms: array of Single;
    FFilled: Integer;
    FState: TWaveState;
    procedure SetColumn(ACol: Integer; APeak, ARms: Double);
  public
    constructor Create(const AFileName: string; ACols: Integer = WAVE_COLS);
    // A made-up shape (screenshots, tests): the columns in order, then Finish
    procedure PutColumn(ACol: Integer; APeak, ARms: Double);
    procedure Finish;
    // linear, 1 = full scale; 0 for a column that is not ready
    function Peak(ACol: Integer): Single;
    function Rms(ACol: Integer): Single;
    property FileName: string read FFileName;   // as asked for (a cue track's path stays one)
    property Cols: Integer read FCols;
    property Filled: Integer read FFilled;
    property State: TWaveState read FState;
  end;

  { TWaveformThread }

  TWaveformThread = class(TThread)
  private
    FWave: TWaveform;
    function Stopped: Boolean;
  protected
    procedure Execute; override;
  public
    constructor Create(const AFileName: string; ACols: Integer = WAVE_COLS);
    // only once the thread has finished: the shape goes with it
    destructor Destroy; override;
    property Wave: TWaveform read FWave;
  end;

  { TWaveformService }

  TWaveformService = class
  private
    FJobs: TList;       // TWaveformThread of the two tracks wanted
    FRetired: TList;    // told to stop, freed once they have
    FCurrent, FNext: string;
    FCols: Integer;
    function JobOf(const APath: string): TWaveformThread;
    function Wanted(const APath: string): Boolean;
    function AnyWorking: Boolean;
    procedure Consider(const APath: string);
    procedure Reap;
  public
    constructor Create(ACols: Integer = WAVE_COLS);
    // Waits a moment for its threads; one that is still inside a read of a
    // drive that does not answer is left behind
    destructor Destroy; override;
    // The track that plays and the one that follows ('' for none). The
    // shapes of other tracks are dropped; one that is wanted again is kept.
    procedure Want(const ACurrent, ANext: string);
    // The shape of a wanted track, also while it is being read; nil when
    // there is none (yet). Valid until the next call of Want, Find or Tick
    // (each may free a read that stepped aside): take it anew every time.
    function Find(const APath: string): TWaveform;
    // Starts what waits (one file is read at a time, the playing track's
    // first) and frees what has ended. Want and Find call it; a caller that
    // draws on a timer needs nothing more.
    procedure Tick;
  end;

var
  // Is AFile (a real file, never a cue track's path) wanted by something
  // that must replace it? nil: never
  WaveformFileBusy: TWaveBusyFunc = nil;

// Fills W from its file. Never raises: a file that cannot be read gives
// wsFailed. AStop (may be nil) is asked between blocks.
procedure ReadWaveform(W: TWaveform; AStop: TWaveStopFunc);
// The same, but an exception of the readers comes through (for tests that
// look for faults); the state is still set
procedure ReadWaveformRaising(W: TWaveform; AStop: TWaveStopFunc);

implementation

uses
  Windows, AuAudioTypes, ALReaders, ALReaderDSF, ALSourceFactory, ALCueSheet, uAudioUtils;

const
  PCM_CHUNK_FRAMES = 16384;
  DSD_CHUNK_WINDOWS = 512;
  THREAD_MODE_BACKGROUND_BEGIN = $00010000;
  SERVICE_WAIT_MS = 3000;    // for the threads when the service is freed

type
  // the column being filled
  TWaveFill = record
    Wave: TWaveform;
    Col: Integer;       // -1 before the first sample
    Peak, Sum: Double;
    Count: Int64;
  end;

procedure FillInit(out F: TWaveFill; W: TWaveform);
begin
  F.Wave := W;
  F.Col := -1;
  F.Peak := 0;
  F.Sum := 0;
  F.Count := 0;
end;

// The column in work is written; the columns up to ANext (a jump over
// columns happens only in a file shorter than its columns) take its values
procedure FillAdvance(var F: TWaveFill; ANext: Integer);
var
  R: Double;
  I: Integer;
begin
  if F.Col >= 0 then
  begin
    if F.Count > 0 then R := Sqrt(F.Sum / F.Count) else R := 0;
    for I := F.Col to ANext - 1 do
      if I < F.Wave.FCols then
        F.Wave.SetColumn(I, F.Peak, R);
  end
  else
    for I := 0 to ANext - 1 do
      if I < F.Wave.FCols then
        F.Wave.SetColumn(I, 0, 0);
  F.Col := ANext;
  F.Peak := 0;
  F.Sum := 0;
  F.Count := 0;
end;

function Busy(const ARealFile: string): Boolean;
begin
  Result := Assigned(WaveformFileBusy) and WaveformFileBusy(ARealFile);
end;

function StopAsked(AStop: TWaveStopFunc): Boolean;
begin
  Result := Assigned(AStop) and AStop();
end;

// ASamples samples of ABits (16 / 24 / 32, little-endian, signed)
procedure AddPcm(var F: TWaveFill; P: PByte; ASamples, ABits: Integer);
var
  I: Integer;
  V, Pk, S: Double;
begin
  Pk := F.Peak;
  S := 0;
  case ABits of
    16:
      for I := 0 to ASamples - 1 do
      begin
        V := PSmallInt(P)[I] * (1.0 / 32768.0);
        S := S + V * V;
        V := Abs(V);
        if V > Pk then Pk := V;
      end;
    24:
      for I := 0 to ASamples - 1 do
      begin
        V := (Integer(P[0]) + Integer(P[1]) * 256 + Integer(ShortInt(P[2])) * 65536) * (1.0 / 8388608.0);
        Inc(P, 3);
        S := S + V * V;
        V := Abs(V);
        if V > Pk then Pk := V;
      end;
  else
    for I := 0 to ASamples - 1 do
    begin
      V := PLongInt(P)[I] * (1.0 / 2147483648.0);
      S := S + V * V;
      V := Abs(V);
      if V > Pk then Pk := V;
    end;
  end;
  F.Peak := Pk;
  F.Sum := F.Sum + S;
  Inc(F.Count, ASamples);
end;

// The file's own decoder, with the window of a cue track; nil for a kind of
// file that is not played
function OpenPcm(const APath: string): TAudioSource;
var
  Sheet: TCueSheet;
  FileIdx, TrackIdx: Integer;
begin
  FileIdx := -1;
  TrackIdx := -1;
  if IsCuePath(APath) and not CueTrackOf(APath, Sheet, FileIdx, TrackIdx) then
    Exit(nil);
  Result := CreatePcmFileSource(APath);
  if Result = nil then Exit;
  try
    if (Result.GetSampleRate = 0) or (Result.GetSampleRate > MAX_SOURCE_RATE)
      or (Result.GetChannels < 1) or not (Result.GetBitsPerSample in [16, 24, 32]) then
      FreeAndNil(Result)
    else if TrackIdx >= 0 then
      Result := TCueWindowSource.Create(Result, Sheet.Files[FileIdx].Tracks[TrackIdx].StartFrames,
        Sheet.Files[FileIdx].Tracks[TrackIdx].EndFrames);
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function ReadPcm(W: TWaveform; AStop: TWaveStopFunc; const AReal: string): TWaveState;
var
  Src: TAudioSource;
  F: TWaveFill;
  Buf: TBytes = nil;
  Total, Pos, Edge: Int64;
  Ch, Bits, FrameBytes, N, Frames, Take, Off, Col: Integer;
begin
  Src := OpenPcm(W.FFileName);
  if Src = nil then Exit(wsFailed);
  try
    Ch := Src.GetChannels;
    Bits := Src.GetBitsPerSample;
    FrameBytes := Ch * (Bits div 8);
    Total := Round(Src.GetDuration * Src.GetSampleRate);
    if Total <= 0 then Exit(wsFailed);
    SetLength(Buf, PCM_CHUNK_FRAMES * FrameBytes);
    FillInit(F, W);
    Pos := 0;
    repeat
      if StopAsked(AStop) or Busy(AReal) then Exit(wsStopped);
      N := Src.ReadData(@Buf[0], Length(Buf));
      if N <= 0 then Break;
      Frames := N div FrameBytes;
      Off := 0;
      while Frames > 0 do
      begin
        // a file that runs longer than it said: the rest goes to the last column
        Col := W.FCols - 1;
        if Pos < Total then Col := Integer(Pos * W.FCols div Total);
        if Col <> F.Col then FillAdvance(F, Col);
        Take := Frames;
        if Col < W.FCols - 1 then
        begin
          Edge := (Int64(Col + 1) * Total + W.FCols - 1) div W.FCols;   // first frame of the next column
          if Edge - Pos < Take then Take := Integer(Edge - Pos);
          if Take < 1 then Take := 1;
        end;
        AddPcm(F, @Buf[Off * FrameBytes], Take * Ch, Bits);
        Inc(Off, Take);
        Inc(Pos, Take);
        Dec(Frames, Take);
      end;
    until False;
    // a file that opened but gives no sample is no shape
    if Pos = 0 then Exit(wsFailed);
    // read to its end, the last column in work reaches to the last column (a
    // file shorter than its columns); a file that ends before it said leaves
    // the columns behind it at nothing
    if Pos >= Total then FillAdvance(F, W.FCols)
    else
    begin
      FillAdvance(F, F.Col + 1);
      if F.Col < W.FCols then FillAdvance(F, W.FCols);
    end;
    Result := wsDone;
  finally
    Src.Free;
  end;
end;

function ReadDsd(W: TWaveform; AStop: TWaveStopFunc; const AReal: string): TWaveState;
var
  R: TDsfReader;
  F: TWaveFill;
  Ones: array[0..255] of Byte;
  Buf: TBytes = nil;
  Total, Pos: Int64;
  Ch, WB, WinBits, Mult, I, K, B, N, Wins, Wi, Ci, Bi, Cnt, Col: Integer;
  P: PByte;
  V: Double;
begin
  for I := 0 to 255 do
  begin
    K := 0;
    for B := 0 to 7 do
      if (I shr B) and 1 = 1 then Inc(K);
    Ones[I] := K;
  end;
  R := TDsfReader.Create(AReal);
  try
    Ch := R.FileChannels;
    // the reader's rate is that of its DoP frames: a sixteenth of the DSD rate
    Mult := Integer(Int64(R.GetSampleRate) * 16 div 2822400);
    if Mult < 1 then Mult := 1;
    WinBits := WAVE_DSD_WINDOW * Mult;
    WB := WinBits div 8;
    Total := R.DataSize div 2;        // bytes of one channel
    if (Ch < 1) or (Total < WB) then Exit(wsFailed);
    SetLength(Buf, DSD_CHUNK_WINDOWS * WB * Ch);
    FillInit(F, W);
    Pos := 0;
    repeat
      if StopAsked(AStop) or Busy(AReal) then Exit(wsStopped);
      N := R.ReadRaw(@Buf[0], DSD_CHUNK_WINDOWS * WB);
      Wins := N div WB;
      if Wins <= 0 then Break;
      for Wi := 0 to Wins - 1 do
      begin
        Col := W.FCols - 1;
        if Pos < Total then Col := Integer(Pos * W.FCols div Total);
        if Col <> F.Col then FillAdvance(F, Col);
        for Ci := 0 to Ch - 1 do
        begin
          P := @Buf[Wi * WB * Ch + Ci];
          Cnt := 0;
          for Bi := 0 to WB - 1 do
          begin
            Inc(Cnt, Ones[P^]);
            Inc(P, Ch);
          end;
          V := (2.0 * Cnt - WinBits) / WinBits;
          F.Sum := F.Sum + V * V;
          V := Abs(V);
          if V > F.Peak then F.Peak := V;
          Inc(F.Count);
        end;
        Inc(Pos, WB);
      end;
    until False;      // a short read is not the end: only a read of nothing is
    if Pos = 0 then Exit(wsFailed);
    if Pos + WB > Total then FillAdvance(F, W.FCols)
    else
    begin
      FillAdvance(F, F.Col + 1);
      if F.Col < W.FCols then FillAdvance(F, W.FCols);
    end;
    Result := wsDone;
  finally
    R.Free;
  end;
end;

procedure ReadWaveformRaising(W: TWaveform; AStop: TWaveStopFunc);
var
  Real: string;
  St: TWaveState;
begin
  W.FState := wsWorking;
  St := wsFailed;
  try
    Real := CueRealFile(W.FFileName);
    if StopAsked(AStop) or Busy(Real) then
      St := wsStopped
    else if IsDSDFile(Real) then
      St := ReadDsd(W, AStop, Real)
    else
      St := ReadPcm(W, AStop, Real);
  finally
    W.FState := St;
  end;
end;

procedure ReadWaveform(W: TWaveform; AStop: TWaveStopFunc);
begin
  try
    ReadWaveformRaising(W, AStop);
  except
    // the state says it: wsFailed
  end;
end;

{ TWaveform }

constructor TWaveform.Create(const AFileName: string; ACols: Integer);
begin
  inherited Create;
  if ACols < 1 then ACols := 1;
  FFileName := AFileName;
  FCols := ACols;
  SetLength(FPeak, ACols);
  SetLength(FRms, ACols);
  FFilled := 0;
  FState := wsWorking;
end;

// The values first, the count after them: a reader on another thread never
// sees a column that is not written
procedure TWaveform.SetColumn(ACol: Integer; APeak, ARms: Double);
begin
  if APeak > 1 then APeak := 1;
  if ARms > 1 then ARms := 1;
  FPeak[ACol] := APeak;
  FRms[ACol] := ARms;
  if ACol >= FFilled then
    InterlockedExchange(FFilled, ACol + 1);
end;

procedure TWaveform.PutColumn(ACol: Integer; APeak, ARms: Double);
begin
  if (ACol >= 0) and (ACol < FCols) then SetColumn(ACol, APeak, ARms);
end;

procedure TWaveform.Finish;
begin
  FState := wsDone;
end;

function TWaveform.Peak(ACol: Integer): Single;
begin
  if (ACol >= 0) and (ACol < FFilled) then Result := FPeak[ACol] else Result := 0;
end;

function TWaveform.Rms(ACol: Integer): Single;
begin
  if (ACol >= 0) and (ACol < FFilled) then Result := FRms[ACol] else Result := 0;
end;

{ TWaveformThread }

constructor TWaveformThread.Create(const AFileName: string; ACols: Integer);
begin
  FWave := TWaveform.Create(AFileName, ACols);
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TWaveformThread.Destroy;
begin
  inherited Destroy;
  FWave.Free;
end;

function TWaveformThread.Stopped: Boolean;
begin
  Result := Terminated;
end;

procedure TWaveformThread.Execute;
begin
  NameThisThread('Waveform');
  // processor, disk and memory at their lowest: playback reads the same file
  if not SetThreadPriority(GetCurrentThread, THREAD_MODE_BACKGROUND_BEGIN) then
    SetThreadPriority(GetCurrentThread, THREAD_PRIORITY_IDLE);
  ReadWaveform(FWave, @Stopped);
end;

{ TWaveformService }

constructor TWaveformService.Create(ACols: Integer);
begin
  inherited Create;
  FCols := ACols;
  FJobs := TList.Create;
  FRetired := TList.Create;
end;

destructor TWaveformService.Destroy;
var
  I: Integer;
  Until_: QWord;
  T: TWaveformThread;
begin
  for I := 0 to FJobs.Count - 1 do
  begin
    TWaveformThread(FJobs[I]).Terminate;
    FRetired.Add(FJobs[I]);
  end;
  FJobs.Clear;
  Until_ := GetTickCount64 + SERVICE_WAIT_MS;
  for I := 0 to FRetired.Count - 1 do
  begin
    T := TWaveformThread(FRetired[I]);
    while (not T.Finished) and (GetTickCount64 < Until_) do
      Sleep(5);
    if T.Finished then T.Free;
  end;
  FRetired.Free;
  FJobs.Free;
  inherited Destroy;
end;

function TWaveformService.JobOf(const APath: string): TWaveformThread;
var
  I: Integer;
begin
  for I := 0 to FJobs.Count - 1 do
    if SameText(TWaveformThread(FJobs[I]).Wave.FileName, APath) then
      Exit(TWaveformThread(FJobs[I]));
  Result := nil;
end;

function TWaveformService.Wanted(const APath: string): Boolean;
begin
  Result := (APath <> '') and (SameText(APath, FCurrent) or SameText(APath, FNext));
end;

function TWaveformService.AnyWorking: Boolean;
var
  I: Integer;
begin
  for I := 0 to FJobs.Count - 1 do
    if not TWaveformThread(FJobs[I]).Finished then
      Exit(True);
  Result := False;
end;

procedure TWaveformService.Reap;
var
  I: Integer;
  T: TWaveformThread;
begin
  for I := FRetired.Count - 1 downto 0 do
  begin
    T := TWaveformThread(FRetired[I]);
    if T.Finished then
    begin
      FRetired.Delete(I);
      T.Free;
    end;
  end;
  // a read that stepped aside for something that wanted the file is done
  // again: its job goes, and Consider makes a new one when the file is free
  for I := FJobs.Count - 1 downto 0 do
  begin
    T := TWaveformThread(FJobs[I]);
    if T.Finished and (T.Wave.State = wsStopped) then
    begin
      FJobs.Delete(I);
      T.Free;
    end;
  end;
end;

procedure TWaveformService.Consider(const APath: string);
begin
  if (APath = '') or (JobOf(APath) <> nil) or AnyWorking then Exit;
  if Assigned(WaveformFileBusy) and WaveformFileBusy(CueRealFile(APath)) then Exit;
  FJobs.Add(TWaveformThread.Create(APath, FCols));
end;

procedure TWaveformService.Tick;
begin
  Reap;
  Consider(FCurrent);
  if not SameText(FNext, FCurrent) then Consider(FNext);
end;

procedure TWaveformService.Want(const ACurrent, ANext: string);
var
  I: Integer;
  T: TWaveformThread;
begin
  FCurrent := ACurrent;
  FNext := ANext;
  for I := FJobs.Count - 1 downto 0 do
  begin
    T := TWaveformThread(FJobs[I]);
    if not Wanted(T.Wave.FileName) then
    begin
      FJobs.Delete(I);
      T.Terminate;
      FRetired.Add(T);
    end;
  end;
  Tick;
end;

function TWaveformService.Find(const APath: string): TWaveform;
var
  T: TWaveformThread;
begin
  Tick;
  T := JobOf(APath);
  if T <> nil then Result := T.Wave else Result := nil;
end;

end.
