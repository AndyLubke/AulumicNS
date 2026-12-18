unit AuSpectrum;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - AuSpectrum
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  A spectrum display's two halves.

  TSpectrumTap - the samples, on the play thread. Beside its peak meter pass
  the play thread hands every output frame to Add (the mean of the two
  channels, -1 .. +1); every FDecim-th mean is stored in a ring. FDecim brings
  the stream's rate down to 44.1 .. 48 kHz (a plain mean of the frames in
  between: what it folds back from above 22 kHz is far below what a display
  shows). One writer, one reader, no lock: the writer stores the sample and
  then counts it; a reader copies the window it wants and checks afterwards
  that the writer did not come round to it meanwhile. Nothing is stored unless
  SpectrumTapOn is set (by whoever shows a spectrum).

  TSpectrumAnalyser - the picture, on the UI thread. Analyse takes
  SPECTRUM_N samples, puts a Hann window on them and makes one FFT; the power
  of the bins is summed into bands of a third of an octave (SPECTRUM_BANDS)
  or a sixth (SPECTRUM_FINE_BANDS) from 20 Hz to 20 kHz, each in dB relative
  to a sine at full scale. Bands of a
  third of an octave show pink noise - and so most music - as a level line.
  Step moves what is shown: up at once, down at SPECTRUM_FALL_DB a second,
  with a peak that holds for SPECTRUM_HOLD_MS before it falls. Level and Peak
  are 0 .. 1 of SPECTRUM_RANGE_DB below full scale.
  ============================================================================}

interface

uses
  Classes, SysUtils, AuResample;

const
  SPECTRUM_N        = 4096;     // samples of one picture (93 ms at 44.1 kHz)
  SPECTRUM_BANDS    = 31;       // thirds of an octave from 20 Hz
  SPECTRUM_FINE_BANDS = 61;     // sixths of an octave from 20 Hz
  SPECTRUM_RANGE_DB = 60;
  SPECTRUM_FALL_DB  = 40;       // a second
  SPECTRUM_HOLD_MS  = 700;
  SPECTRUM_PEAK_FALL_DB = 25;   // a second, after the hold
  SPECTRUM_RING     = 131072;   // samples the tap keeps (2.7 s: more than the meter's slices and a long device buffer lag behind)

type
  { TSpectrumTap }

  TSpectrumTap = class
  private
    FRing: array[0..SPECTRUM_RING - 1] of Single;
    FWrite: LongInt;          // samples stored so far (wraps)
    FStreamRate: Cardinal;
    FDecim, FFill: Integer;
    FAcc, FInvDecim: Double;
    FRate: Double;            // of the samples in the ring
  public
    { play thread }
    // The rate of the frames that follow (a new rate starts a new mean)
    procedure SetStreamRate(ARate: Cardinal);
    // One frame: the mean of its channels, -1 .. +1
    procedure Add(V: Double); inline;
    { any thread }
    // Samples stored so far: a position in the stream of samples (it wraps)
    function WritePos: LongInt;
    // The ACount samples that end at position AEnd. False when they are not
    // there any more (the ring came round) or not yet
    function Read(AEnd: LongInt; ACount: Integer; ADest: PSingle): Boolean;
    property Rate: Double read FRate;
  end;

  { TSpectrumGate - which windows of the tap may be analysed. The tap's
    position only counts within one stream and only while the tap is on, so
    the first position seen after Reset is the mark, and a window counts once
    it lies wholly behind it. Whoever shows a spectrum calls Reset when the
    tap is switched on and when a new stream or a seek begins. }

  TSpectrumGate = class
  private
    FMark: LongInt;
    FSet: Boolean;
  public
    procedure Reset;
    // AEnd: where a window would end (a slice's TapPos)
    function Allows(AEnd: LongInt): Boolean;
  end;

  { TSpectrumAnalyser }

  TSpectrumAnalyser = class
  private
    FPlan: TAuFftPlan;
    FRe, FIm, FWin: array of Double;
    FRate: Double;
    FPerOctave, FBands: Integer;
    FLo, FHi: array of Integer;
    FDb: array of Double;              // of the last Analyse
    FShown, FPeak: array of Double;    // 0 .. 1
    FHold: array of Double;            // ms the peak still holds
    procedure SetRate(ARate: Double);
  public
    // APerOctave 3 (thirds, SPECTRUM_BANDS) or 6 (sixths, SPECTRUM_FINE_BANDS)
    constructor Create(APerOctave: Integer = 3);
    function BandHz(ABand: Integer): Double;
    property Bands: Integer read FBands;
    destructor Destroy; override;
    // SPECTRUM_N samples at ARate
    procedure Analyse(ASamples: PSingle; ARate: Double);
    // Nothing to analyse (a pause, silence): the bands are empty
    procedure AnalyseNothing;
    // What is shown moves towards the last analysis; ADtMs since the last Step
    procedure Step(ADtMs: Double);
    procedure Reset;
    // dB relative to a sine at full scale (-200: nothing)
    function BandDb(ABand: Integer): Double;
    function Level(ABand: Integer): Single;
    function Peak(ABand: Integer): Single;
  end;

var
  // Set while a spectrum is shown: the play thread stores samples only then
  SpectrumTapOn: Boolean = False;

// The centre frequency of a band
function SpectrumBandHz(ABand: Integer): Double;
// The band a frequency lies in (the nearest centre; -1 outside 20 Hz .. 20 kHz)
function SpectrumBandOf(AHz: Double): Integer;

implementation

uses
  Math;

const
  RING_MASK = SPECTRUM_RING - 1;
  NOTHING_DB = -200;

function SpectrumBandHz(ABand: Integer): Double;
begin
  Result := 20 * Power(2, ABand / 3);
end;

function SpectrumBandOf(AHz: Double): Integer;
begin
  if AHz <= 0 then Exit(-1);
  Result := Round(3 * Log2(AHz / 20));
  if (Result < 0) or (Result >= SPECTRUM_BANDS) then Result := -1;
end;

{ TSpectrumTap }

procedure TSpectrumTap.SetStreamRate(ARate: Cardinal);
var
  D: Integer;
begin
  if (ARate = FStreamRate) or (ARate = 0) then Exit;
  FStreamRate := ARate;
  D := 1;
  while ARate div Cardinal(D + 1) >= 44100 do Inc(D);
  FDecim := D;
  FInvDecim := 1.0 / D;
  FAcc := 0;
  FFill := 0;
  FRate := ARate / D;
end;

{$PUSH}{$Q-}{$R-}
procedure TSpectrumTap.Add(V: Double);
begin
  FAcc := FAcc + V;
  Inc(FFill);
  if FFill >= FDecim then
  begin
    { the sample first, its count after it: a reader never sees a count
      whose sample is not written }
    FRing[FWrite and (SPECTRUM_RING - 1)] := FAcc * FInvDecim;
    Inc(FWrite);
    FAcc := 0;
    FFill := 0;
  end;
end;

function TSpectrumTap.WritePos: LongInt;
begin
  Result := FWrite;
end;

function TSpectrumTap.Read(AEnd: LongInt; ACount: Integer; ADest: PSingle): Boolean;
const
  MARGIN = 256;     // the writer may store this many while the window is copied
var
  W, First, I: LongInt;
begin
  Result := False;
  if (ACount <= 0) or (ACount > SPECTRUM_RING - MARGIN) or (ADest = nil) then Exit;
  W := FWrite;
  { the differences are taken on the wrapping counts }
  if LongInt(W - AEnd) < 0 then Exit;                               // not written yet
  First := AEnd - ACount;
  if LongInt(W - First) > SPECTRUM_RING - MARGIN then Exit;         // gone
  for I := 0 to ACount - 1 do
    ADest[I] := FRing[(First + I) and RING_MASK];
  W := FWrite;
  Result := LongInt(W - First) < SPECTRUM_RING;                     // not overwritten meanwhile
end;
{$POP}

{ TSpectrumGate }

procedure TSpectrumGate.Reset;
begin
  FSet := False;
end;

{$PUSH}{$Q-}{$R-}
function TSpectrumGate.Allows(AEnd: LongInt): Boolean;
begin
  if not FSet then
  begin
    FMark := AEnd;
    FSet := True;
  end;
  { on the wrapping counts }
  Result := LongInt(AEnd - FMark) >= SPECTRUM_N;
end;
{$POP}

{ TSpectrumAnalyser }

constructor TSpectrumAnalyser.Create(APerOctave: Integer);
var
  I: Integer;
begin
  inherited Create;
  if APerOctave >= 6 then FPerOctave := 6 else FPerOctave := 3;
  FBands := 10 * FPerOctave + 1;
  SetLength(FLo, FBands);
  SetLength(FHi, FBands);
  SetLength(FDb, FBands);
  SetLength(FShown, FBands);
  SetLength(FPeak, FBands);
  SetLength(FHold, FBands);
  FPlan := TAuFftPlan.Create(SPECTRUM_N);
  SetLength(FRe, SPECTRUM_N);
  SetLength(FIm, SPECTRUM_N);
  SetLength(FWin, SPECTRUM_N);
  for I := 0 to SPECTRUM_N - 1 do
    FWin[I] := 0.5 - 0.5 * Cos(2 * Pi * I / SPECTRUM_N);
  Reset;
end;

destructor TSpectrumAnalyser.Destroy;
begin
  FPlan.Free;
  inherited Destroy;
end;

procedure TSpectrumAnalyser.Reset;
var
  B: Integer;
begin
  for B := 0 to FBands - 1 do
  begin
    FDb[B] := NOTHING_DB;
    FShown[B] := 0;
    FPeak[B] := 0;
    FHold[B] := 0;
  end;
end;

function TSpectrumAnalyser.BandHz(ABand: Integer): Double;
begin
  Result := 20 * Power(2, ABand / FPerOctave);
end;

// The bins of each band: from its lower to its upper edge (its part of an
// octave around its centre), at least one bin; neighbouring bands share the
// bin on their edge, and the lowest bands, narrower than a bin, share theirs.
// A band above half the rate has none
procedure TSpectrumAnalyser.SetRate(ARate: Double);
var
  B, Lo, Hi, Top: Integer;
  Fc, W: Double;
begin
  if ARate = FRate then Exit;
  FRate := ARate;
  Top := SPECTRUM_N div 2 - 1;
  W := Power(2, 1 / (2 * FPerOctave));
  for B := 0 to FBands - 1 do
  begin
    Fc := BandHz(B);
    Lo := Round(Fc / W * SPECTRUM_N / ARate);
    Hi := Round(Fc * W * SPECTRUM_N / ARate);
    if Lo < 1 then Lo := 1;
    if Hi < Lo then Hi := Lo;
    if Fc >= ARate / 2 then
    begin
      Lo := 1;
      Hi := 0;
    end
    else if Hi > Top then Hi := Top;
    FLo[B] := Lo;
    FHi[B] := Hi;
  end;
end;

procedure TSpectrumAnalyser.Analyse(ASamples: PSingle; ARate: Double);
const
  { a sine at full scale under a Hann window: its three bins hold
    1.5 x (N / 4) squared }
  FULL = 1.5 * (SPECTRUM_N / 4.0) * (SPECTRUM_N / 4.0);
var
  I, B: Integer;
  P: Double;
begin
  if (ASamples = nil) or (ARate <= 0) then
  begin
    AnalyseNothing;
    Exit;
  end;
  SetRate(ARate);
  for I := 0 to SPECTRUM_N - 1 do
  begin
    FRe[I] := ASamples[I] * FWin[I];
    FIm[I] := 0;
  end;
  FPlan.Forward(@FRe[0], @FIm[0]);
  for B := 0 to FBands - 1 do
  begin
    P := 0;
    for I := FLo[B] to FHi[B] do
      P := P + FRe[I] * FRe[I] + FIm[I] * FIm[I];
    if P > 1e-20 * FULL then FDb[B] := 10 * Log10(P / FULL) else FDb[B] := NOTHING_DB;
  end;
end;

procedure TSpectrumAnalyser.AnalyseNothing;
var
  B: Integer;
begin
  for B := 0 to FBands - 1 do FDb[B] := NOTHING_DB;
end;

procedure TSpectrumAnalyser.Step(ADtMs: Double);
var
  B: Integer;
  L, Fall, PeakFall: Double;
begin
  if ADtMs < 0 then ADtMs := 0;
  if ADtMs > 1000 then ADtMs := 1000;
  Fall := SPECTRUM_FALL_DB / SPECTRUM_RANGE_DB * ADtMs / 1000;
  PeakFall := SPECTRUM_PEAK_FALL_DB / SPECTRUM_RANGE_DB * ADtMs / 1000;
  for B := 0 to FBands - 1 do
  begin
    L := (FDb[B] + SPECTRUM_RANGE_DB) / SPECTRUM_RANGE_DB;
    if L < 0 then L := 0;
    if L > 1 then L := 1;
    if L >= FShown[B] then FShown[B] := L
    else
    begin
      FShown[B] := FShown[B] - Fall;
      if FShown[B] < L then FShown[B] := L;
    end;
    if FShown[B] >= FPeak[B] then
    begin
      FPeak[B] := FShown[B];
      FHold[B] := SPECTRUM_HOLD_MS;
    end
    else if FHold[B] > 0 then
      FHold[B] := FHold[B] - ADtMs
    else
    begin
      FPeak[B] := FPeak[B] - PeakFall;
      if FPeak[B] < FShown[B] then FPeak[B] := FShown[B];
    end;
  end;
end;

function TSpectrumAnalyser.BandDb(ABand: Integer): Double;
begin
  if (ABand >= 0) and (ABand < FBands) then Result := FDb[ABand] else Result := NOTHING_DB;
end;

function TSpectrumAnalyser.Level(ABand: Integer): Single;
begin
  if (ABand >= 0) and (ABand < FBands) then Result := FShown[ABand] else Result := 0;
end;

function TSpectrumAnalyser.Peak(ABand: Integer): Single;
begin
  if (ABand >= 0) and (ABand < FBands) then Result := FPeak[ABand] else Result := 0;
end;

end.
