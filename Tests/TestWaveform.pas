unit TestWaveform;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestWaveform
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The loudness shape of a track (AuWaveform): a file whose level rises in
  steps gives those steps column by column, in 16 and 24 bit, with one and
  with several channels; a cue track gives its own part of the file; a DSD
  file is read by its bits; a file shorter than its columns, one that ends
  early and one that is not there; a stop and a file wanted elsewhere end the
  read. The service: the playing and the following track are kept, another
  one is dropped, a read that stepped aside is done again. The seek bar
  (TWaveSeek): loud parts are drawn taller than quiet ones, the part played
  in the accent colour, what is not read yet as the plain line.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, AuWaveform;

type
  TTestWaveform = class(TTestCase)
  private
    FDir: string;
    FStopAfter, FStopCalls: Integer;
    function StopLater: Boolean;
    procedure WriteSteps(const AFile: string; ACols, AFramesPerCol, ABits, AChannels: Integer);
    function WaitDone(S: TWaveformService; const APath: string; AMs: Integer): TWaveform;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AFileGivesItsLevelsColumnByColumn;
    procedure EveryChannelCounts;
    procedure ACueTrackGivesItsOwnPart;
    procedure ADsdFileIsReadByItsBits;
    procedure AFileShorterThanItsColumnsFillsThemAll;
    procedure AFileThatIsNotThereFails;
    procedure AStopEndsTheRead;
    procedure AFileWantedElsewhereIsNotOpened;
    procedure TheServiceKeepsThePlayingAndTheNextTrack;
    procedure AReadThatSteppedAsideIsDoneAgain;
  end;

  TTestWaveSeek = class(TTestCase)
  published
    procedure TheSeekBarDrawsTheShape;
    procedure TheRemainingTimeAndThePositionMakeTheLength;
  end;

implementation

uses
  TestHelpers, AuAudioTypes, ALCueSheet, AuGfx, AuTheme, AuControls, AuTransport;

var
  BusyName: string = '';     // the file the made-up tag writer wants
  BusyAsked: Integer = 0;
  BusyFrom: Integer = 0;     // wanted from this question on (0: from the first)

function MadeUpBusy(const AFile: string): Boolean;
begin
  Inc(BusyAsked);
  Result := (BusyName <> '') and SameText(AFile, BusyName) and (BusyAsked > BusyFrom);
end;

// the level of column ACol of a file of ACols steps
function StepLevel(ACol, ACols: Integer): Double;
begin
  Result := (ACol + 1) / (ACols + 1);
end;

{ TTestWaveform }

procedure TTestWaveform.SetUp;
begin
  FDir := CreateTestDir;
  BusyName := '';
  BusyAsked := 0;
  BusyFrom := 0;
  WaveformFileBusy := nil;
  ForgetCueSheets;
  CueFilesEnabled := True;
end;

procedure TTestWaveform.TearDown;
begin
  WaveformFileBusy := nil;
  ForgetCueSheets;
  RemoveTestDir(FDir);
end;

function TTestWaveform.StopLater: Boolean;
begin
  Inc(FStopCalls);
  Result := FStopCalls > FStopAfter;
end;

// A WAV file of ACols parts of AFramesPerCol frames: part K is a square wave
// at StepLevel(K), so its peak and its RMS level are both that level. With
// more than one channel only the LAST channel carries it; the others are silent.
procedure TTestWaveform.WriteSteps(const AFile: string; ACols, AFramesPerCol, ABits, AChannels: Integer);
var
  D: TBytes = nil;
  Col, Fr, Ch, V, P, BytesPer: Integer;
begin
  BytesPer := ABits div 8;
  SetLength(D, ACols * AFramesPerCol * AChannels * BytesPer);
  P := 0;
  for Col := 0 to ACols - 1 do
    for Fr := 0 to AFramesPerCol - 1 do
      for Ch := 0 to AChannels - 1 do
      begin
        V := 0;
        if Ch = AChannels - 1 then
        begin
          if ABits = 16 then V := Round(StepLevel(Col, ACols) * 32767)
          else V := Round(StepLevel(Col, ACols) * 8388607);
          if Odd(Fr div 8) then V := -V;
        end;
        D[P] := Byte(V and $FF);
        D[P + 1] := Byte((V shr 8) and $FF);
        if BytesPer = 3 then D[P + 2] := Byte((V shr 16) and $FF);
        Inc(P, BytesPer);
      end;
  WriteWavData(AFile, 44100, ABits, AChannels, D);
end;

procedure TTestWaveform.AFileGivesItsLevelsColumnByColumn;
const
  COLS = 40;
var
  W: TWaveform;
  Bits, I: Integer;
  F: string;
begin
  for Bits in [16, 24] do
  begin
    F := FDir + 'steps' + IntToStr(Bits) + '.wav';
    WriteSteps(F, COLS, 1000, Bits, 2);
    W := TWaveform.Create(F, COLS);
    try
      ReadWaveform(W, nil);
      AssertTrue(IntToStr(Bits) + ' bit: done', W.State = wsDone);
      AssertEquals(IntToStr(Bits) + ' bit: every column ready', COLS, W.Filled);
      for I := 0 to COLS - 1 do
      begin
        AssertEquals(Format('%d bit: peak of column %d', [Bits, I]), StepLevel(I, COLS), W.Peak(I), 0.0001);
        // two channels, one of them silent: half the power
        AssertEquals(Format('%d bit: RMS of column %d', [Bits, I]), StepLevel(I, COLS) / Sqrt(2), W.Rms(I), 0.0001);
      end;
      AssertEquals('A column that is not there', 0.0, W.Peak(COLS), 0);
    finally
      W.Free;
    end;
  end;
end;

// Six channels with the sound in the last one alone: nothing is mixed away
// and no channel is left out
procedure TTestWaveform.EveryChannelCounts;
const
  COLS = 10;
var
  W: TWaveform;
  I: Integer;
begin
  WriteSteps(FDir + 'six.wav', COLS, 2000, 16, 6);
  W := TWaveform.Create(FDir + 'six.wav', COLS);
  try
    ReadWaveform(W, nil);
    AssertTrue('Done', W.State = wsDone);
    for I := 0 to COLS - 1 do
      AssertEquals('Peak of column ' + IntToStr(I), StepLevel(I, COLS), W.Peak(I), 0.0001);
  finally
    W.Free;
  end;
  // one channel
  WriteSteps(FDir + 'mono.wav', COLS, 2000, 16, 1);
  W := TWaveform.Create(FDir + 'mono.wav', COLS);
  try
    ReadWaveform(W, nil);
    AssertTrue('Mono: done', W.State = wsDone);
    for I := 0 to COLS - 1 do
      AssertEquals('Mono: RMS of column ' + IntToStr(I), StepLevel(I, COLS), W.Rms(I), 0.0001);
  finally
    W.Free;
  end;
end;

// An image of ten seconds in ten steps, its second track from 0:04 to 0:07:
// the track's shape holds the steps 5, 6 and 7 of the file and nothing else
procedure TTestWaveform.ACueTrackGivesItsOwnPart;
const
  COLS = 3;
var
  W: TWaveform;
  I: Integer;
begin
  WriteSteps(FDir + 'Album.wav', 10, 44100, 16, 2);
  WriteFileBytes(FDir + 'Album.cue', BytesOf(
    'FILE "Album.wav" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:04:00'#13#10 +
    '  TRACK 03 AUDIO'#13#10'    INDEX 01 00:07:00'#13#10));
  W := TWaveform.Create(CueTrackPath(FDir + 'Album.wav', 2), COLS);
  try
    ReadWaveform(W, nil);
    AssertTrue('Done', W.State = wsDone);
    for I := 0 to COLS - 1 do
      AssertEquals('Column ' + IntToStr(I) + ' is step ' + IntToStr(5 + I) + ' of the file',
        StepLevel(4 + I, 10), W.Peak(I), 0.0001);
  finally
    W.Free;
  end;
end;

// The square wave of the test files is six or two ones of eight bits: half
// scale. A DSF and a DFF file of the same bits give the same shape.
procedure TTestWaveform.ADsdFileIsReadByItsBits;
const
  COLS = 20;
var
  A, B: TWaveform;
  I: Integer;
begin
  WriteTestDsf(FDir + 'square.dsf', 176 * 400, dpSquare);
  WriteTestDff(FDir + 'square.dff', 176 * 400, dpSquare);
  A := TWaveform.Create(FDir + 'square.dsf', COLS);
  B := TWaveform.Create(FDir + 'square.dff', COLS);
  try
    ReadWaveform(A, nil);
    ReadWaveform(B, nil);
    AssertTrue('DSF done', A.State = wsDone);
    AssertTrue('DFF done', B.State = wsDone);
    AssertEquals('Every column ready', COLS, A.Filled);
    for I := 0 to COLS - 1 do
    begin
      AssertEquals('Peak of column ' + IntToStr(I), 0.5, A.Peak(I), 0.0001);
      AssertTrue('RMS of column ' + IntToStr(I) + ' a little below the peak',
        (A.Rms(I) > 0.4) and (A.Rms(I) <= 0.5));
    end;
    // the DSF file is padded to whole blocks with silence, the DFF file is
    // not: the columns of the two do not lie at the same bytes, so only the
    // level is compared
    for I := 0 to COLS - 2 do
      AssertEquals('DFF peak of column ' + IntToStr(I), 0.5, B.Peak(I), 0.0001);
  finally
    A.Free;
    B.Free;
  end;
end;

procedure TTestWaveform.AFileShorterThanItsColumnsFillsThemAll;
var
  W: TWaveform;
  I: Integer;
begin
  // five frames for forty columns
  WriteSteps(FDir + 'tiny.wav', 5, 1, 16, 1);
  W := TWaveform.Create(FDir + 'tiny.wav', 40);
  try
    ReadWaveform(W, nil);
    AssertTrue('Done', W.State = wsDone);
    AssertEquals('Every column ready', 40, W.Filled);
    // each frame stands for eight columns
    for I := 0 to 39 do
      AssertEquals('Column ' + IntToStr(I), StepLevel(I div 8, 5), W.Peak(I), 0.0001);
  finally
    W.Free;
  end;
end;

procedure TTestWaveform.AFileThatIsNotThereFails;
var
  W: TWaveform;
begin
  W := TWaveform.Create(FDir + 'nothing.flac');
  try
    ReadWaveform(W, nil);
    AssertTrue('Failed, and nothing raised', W.State = wsFailed);
    AssertEquals(0, W.Filled);
  finally
    W.Free;
  end;
  W := TWaveform.Create(FDir + 'text.txt');
  try
    ReadWaveform(W, nil);
    AssertTrue('A kind of file that is not played fails', W.State = wsFailed);
  finally
    W.Free;
  end;
end;

procedure TTestWaveform.AStopEndsTheRead;
var
  W: TWaveform;
begin
  // 40 blocks of 16384 frames
  WriteSteps(FDir + 'long.wav', 40, 16384, 16, 2);
  FStopAfter := 3;
  FStopCalls := 0;
  W := TWaveform.Create(FDir + 'long.wav', 40);
  try
    ReadWaveform(W, @StopLater);
    AssertTrue('Stopped', W.State = wsStopped);
    AssertTrue('Some columns are ready', W.Filled > 0);
    AssertTrue('Not all of them', W.Filled < 40);
    AssertEquals('Not asked again after the yes', 4, FStopCalls);
  finally
    W.Free;
  end;
end;

procedure TTestWaveform.AFileWantedElsewhereIsNotOpened;
var
  W: TWaveform;
  H: TFileStream;
begin
  WriteSteps(FDir + 'Album.wav', 10, 4410, 16, 2);
  WriteFileBytes(FDir + 'Album.cue', BytesOf(
    'FILE "Album.wav" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:00:37'#13#10));
  WaveformFileBusy := @MadeUpBusy;
  // asked by the name of the real file, also for a cue track
  BusyName := FDir + 'Album.wav';
  W := TWaveform.Create(CueTrackPath(FDir + 'Album.wav', 2), 10);
  // held so that nobody else can open it: the read must not even try
  H := TFileStream.Create(FDir + 'Album.wav', fmOpenReadWrite or fmShareExclusive);
  try
    ReadWaveform(W, nil);
    AssertTrue('Stopped, not failed', W.State = wsStopped);
    AssertEquals(0, W.Filled);
  finally
    H.Free;
    W.Free;
  end;
  // free again: read
  BusyName := '';
  W := TWaveform.Create(FDir + 'Album.wav', 10);
  try
    ReadWaveform(W, nil);
    AssertTrue('Done once the file is free', W.State = wsDone);
    AssertTrue('Asked between the blocks too', BusyAsked >= 3);
  finally
    W.Free;
  end;
end;

function TTestWaveform.WaitDone(S: TWaveformService; const APath: string; AMs: Integer): TWaveform;
var
  Until_: QWord;
begin
  Until_ := GetTickCount64 + QWord(AMs);
  repeat
    Result := S.Find(APath);
    if (Result <> nil) and (Result.State <> wsWorking) then Exit;
    Sleep(5);
  until GetTickCount64 > Until_;
  Result := S.Find(APath);
end;

procedure TTestWaveform.TheServiceKeepsThePlayingAndTheNextTrack;
var
  S: TWaveformService;
  A, B, C: string;
  WA, WB, WB2, WC: TWaveform;
begin
  A := FDir + 'a.wav';
  B := FDir + 'b.wav';
  C := FDir + 'c.wav';
  WriteSteps(A, 10, 2000, 16, 2);
  WriteSteps(B, 10, 2000, 24, 2);
  WriteSteps(C, 10, 2000, 16, 1);
  S := TWaveformService.Create(10);
  try
    AssertTrue('Nothing before anything is wanted', S.Find(A) = nil);
    S.Want(A, B);
    WA := WaitDone(S, A, 10000);
    AssertTrue('The playing track has its shape', (WA <> nil) and (WA.State = wsDone));
    AssertEquals(StepLevel(9, 10), WA.Peak(9), 0.0001);
    WB := WaitDone(S, B, 10000);
    AssertTrue('The next track too', (WB <> nil) and (WB.State = wsDone));
    AssertTrue('A track that is not wanted has none', S.Find(C) = nil);

    // the next track becomes the playing one: its shape is kept, not read again
    S.Want(B, C);
    AssertTrue('The track left has none any more', S.Find(A) = nil);
    WB2 := S.Find(B);
    AssertTrue('The same shape as before', WB2 = WB);
    WC := WaitDone(S, C, 10000);
    AssertTrue('The new next track', (WC <> nil) and (WC.State = wsDone));

    // nothing wanted: everything goes
    S.Want('', '');
    AssertTrue(S.Find(B) = nil);
    AssertTrue(S.Find(C) = nil);

    // the same track as playing and next is read once
    S.Want(A, A);
    WA := WaitDone(S, A, 10000);
    AssertTrue((WA <> nil) and (WA.State = wsDone));
  finally
    S.Free;
  end;
end;

procedure TTestWaveform.AReadThatSteppedAsideIsDoneAgain;
var
  S: TWaveformService;
  A: string;
  W: TWaveform;
  I: Integer;
begin
  A := FDir + 'a.wav';
  WriteSteps(A, 10, 2000, 16, 2);
  WaveformFileBusy := @MadeUpBusy;
  BusyName := A;
  S := TWaveformService.Create(10);
  try
    S.Want(A, '');
    for I := 1 to 20 do
    begin
      S.Tick;
      Sleep(5);
    end;
    W := S.Find(A);
    AssertTrue('No shape while the file is wanted elsewhere', (W = nil) or (W.State <> wsDone));
    BusyName := '';
    W := WaitDone(S, A, 10000);
    AssertTrue('Read once the file is free', (W <> nil) and (W.State = wsDone));
    AssertEquals(10, W.Filled);

    // wanted in the middle of the read: the read ends there, and is done
    // again from the start once the file is free
    WriteSteps(FDir + 'long.wav', 40, 16384, 16, 2);
    BusyAsked := 0;
    BusyFrom := 5;
    BusyName := FDir + 'long.wav';
    S.Want(FDir + 'long.wav', '');
    for I := 1 to 400 do
    begin
      if BusyAsked > BusyFrom then Break;
      Sleep(5);
    end;
    AssertTrue('The read met the wish', BusyAsked > BusyFrom);
    for I := 1 to 20 do
    begin
      S.Tick;
      Sleep(5);
    end;
    W := S.Find(FDir + 'long.wav');
    AssertTrue('No finished shape of a read that was broken off', (W = nil) or (W.State <> wsDone));
    BusyName := '';
    W := WaitDone(S, FDir + 'long.wav', 10000);
    AssertTrue('Read again once the file is free', (W <> nil) and (W.State = wsDone));
    AssertEquals(10, W.Filled);
    // ten columns over forty steps: the first holds the steps 1 to 4
    AssertEquals('From its first column on', StepLevel(3, 40), W.Peak(0), 0.0001);
  finally
    S.Free;
  end;
end;

{ TTestWaveSeek }

// The rows of column X that are not the background
function BarHeight(B: TGfxBitmap; X: Integer; ABack: TARGB): Integer;
var
  Y: Integer;
begin
  Result := 0;
  for Y := 0 to B.Height - 1 do
    if B.Row(Y)[X] <> ABack then Inc(Result);
end;

// How many rows of column X have the colour C
function RowsOf(B: TGfxBitmap; X: Integer; C: TARGB): Integer;
var
  Y: Integer;
begin
  Result := 0;
  for Y := 0 to B.Height - 1 do
    if B.Row(Y)[X] = C then Inc(Result);
end;

{ A bar 600 px wide over a shape whose first half is loud and whose second
  half is quiet; the position at a quarter. Read: the first 300 of 400
  columns. So: the loud bars are taller than the quiet ones, the played bars
  have the accent colour and the others do not, and the last quarter is the
  plain line of 4 px. }
procedure TTestWaveSeek.TheSeekBarDrawsTheShape;
var
  Seek: TWaveSeek;
  W: TWaveform;
  G: TGfx;
  B: TGfxBitmap;
  I, X, Loud, Quiet, Played, Plain, XPlayed, XUnplayed: Integer;
  Back: TARGB;
begin
  CurDpi := 96;
  Seek := TWaveSeek.Create(nil);
  W := TWaveform.Create('', 400);
  try
    Seek.SetBounds(0, 0, 622, 26);
    Seek.SetRange(0, 1);
    Seek.AlwaysAccent := True;
    Seek.Position := 0.25;
    for I := 0 to 299 do
      if I < 200 then W.PutColumn(I, 1.0, 0.5) else W.PutColumn(I, 0.05, 0.02);
    Seek.Wave := W;
    G := TGfx.CreateBitmap(Seek.Width, Seek.Height, True);
    try
      Seek.RenderTo(G);
      B := G.ToBitmap;
    finally
      G.Free;
    end;
    try
      Back := B.Row(0)[2];
      { the track runs from 11 to 611: a bar every 3 px }
      XPlayed := 11 + 30 * 3;       // in the loud half, played
      XUnplayed := 11 + 90 * 3;     // in the loud half, not played
      Loud := BarHeight(B, XUnplayed, Back);
      Quiet := BarHeight(B, 11 + 140 * 3, Back);
      Plain := BarHeight(B, 11 + 190 * 3, Back);
      Played := RowsOf(B, XPlayed, clAccent);
      AssertTrue(Format('A loud bar (%d rows) is much taller than a quiet one (%d)', [Loud, Quiet]),
        Loud > 3 * Quiet);
      AssertTrue('A quiet bar is still drawn', Quiet > 0);
      AssertTrue('The played bar has the accent colour', Played > 4);
      AssertEquals('A bar not played has none', 0, RowsOf(B, XUnplayed, clAccent));
      AssertEquals('What is not read yet is the plain line', 4, Plain);
      X := 11 + 600 div 4;
      AssertTrue('The position has its line', (RowsOf(B, X, clText) > 10) or (RowsOf(B, X - 1, clText) > 10));
    finally
      DisposeBitmap(B);
    end;
    { without a shape: the plain slider again }
    Seek.Wave := nil;
    G := TGfx.CreateBitmap(Seek.Width, Seek.Height, True);
    try
      Seek.RenderTo(G);
      B := G.ToBitmap;
    finally
      G.Free;
    end;
    try
      AssertEquals('The plain line', 4, BarHeight(B, XUnplayed, B.Row(0)[2]));
    finally
      DisposeBitmap(B);
    end;
  finally
    Seek.Free;
    W.Free;
  end;
end;

{ the time right of the seek bar counting down: at every place of a track
  the position shown and the rest shown add up to the length within a second,
  the rest never grows, it is 0 at the end and never negative (a position
  read a little past the end) }
procedure TTestWaveSeek.TheRemainingTimeAndThePositionMakeTheLength;
const
  DURS: array[0..4] of Double = (0.4, 59.5, 301.53, 3599.9, 4000);
var
  D, K, Sum, Last, R: Integer;
  Prog, Dur: Double;
begin
  for D := 0 to High(DURS) do
  begin
    Dur := DURS[D];
    Last := MaxInt;
    for K := 0 to 1000 do
    begin
      Prog := K / 1000;
      R := RemainingSeconds(Prog, Dur);
      Sum := Trunc(Prog * Dur) + R;
      AssertTrue(Format('%.2f s at %.3f: %d', [Dur, Prog, Sum]), (Sum >= Trunc(Dur)) and (Sum <= Trunc(Dur) + 1));
      AssertTrue(Format('%.2f s at %.3f: the rest does not grow', [Dur, Prog]), R <= Last);
      Last := R;
    end;
    AssertEquals('Nothing left at the end', 0, RemainingSeconds(1, Dur));
    AssertEquals('Never negative', 0, RemainingSeconds(1.01, Dur));
  end;
  AssertEquals('The whole track at the start', 302, RemainingSeconds(0, 301.53));
  AssertEquals('A whole second is not one more', 300, RemainingSeconds(0, 300));
end;

initialization
  RegisterTest(TTestWaveform);
  RegisterTest(TTestWaveSeek);

end.
