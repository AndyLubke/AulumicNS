unit TestCrossfeed;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestCrossfeed
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The crossfeed of the parametric equalizer (AuParamEq): a profile without
  it plays as before; two equal channels and a single channel come out bit
  for bit; a tone on one side measures as the design says, on its own side
  and on the other, at every sample rate; the sum of the channels stays; how
  far a peak can rise; a change while samples run moves in without a step
  and a change of the strength never swings above the new level; both inner
  loops give the same bits; SaveState / RestoreState; a strength that is
  none; the samples of a fixed input (a hash).
  =============================================================================}

interface

uses
  Classes, SysUtils, Math, fpcunit, testregistry, AuParamEq;

type
  TTestCrossfeed = class(TTestCase)
  published
    procedure AProfileWithoutItIsNotActive;
    procedure CrossfeedAloneMakesAProfileActive;
    procedure TwoEqualChannelsComeOutBitForBit;
    procedure EqualChannelsAfterStereoSoundBecomeExactAgain;
    procedure ASingleChannelIsNotTouched;
    procedure ATonOnOneSideMeasuresAsDesigned;
    procedure TheDesignHasTheValuesOfItsFormula;
    procedure TheSumOfBothChannelsStays;
    procedure APeakRisesByNoMoreThanTheDesignAllows;
    procedure SwitchingOnMovesInWithoutAStep;
    procedure AChangeOfStrengthNeverSwingsAbove;
    procedure BothLoopsGiveTheSameBits;
    procedure ItWorksBehindTheFiltersAndThePreamp;
    procedure SaveAndRestorePutEverythingBack;
    procedure AStrengthThatIsNoneIsOff;
    procedure TheSamplesStayAsTheyAre;
    procedure TheBoostLimitCountsWhatTheCrossfeedAdds;
    procedure OneChannelLeavesACrossfeedOnlyProfileInactive;
  end;

implementation

const
  RATE = 48000;
  RATES: array[0..4] of Integer = (44100, 48000, 96000, 192000, 352800);

type
  TDoubles = array of Double;

function Crossfed(ALevel: Integer): TEqProfile;
begin
  Result := EqFlatProfile;
  Result.Crossfeed := ALevel;
end;

{ stereo noise, the two channels unrelated }
function Noise(AFrames: Integer; ASeed: Cardinal = 12345): TDoubles;
var
  I: Integer;
  Seed: Cardinal;
begin
  Result := nil;
  SetLength(Result, AFrames * 2);
  Seed := ASeed;
  for I := 0 to AFrames * 2 - 1 do
  begin
    Seed := Cardinal((QWord(Seed) * 1664525 + 1013904223) and $FFFFFFFF);
    Result[I] := (Int64(Seed) - 2147483648) / 2147483648.0 * 0.5;
  end;
end;

{ a tone of AFreq on the left channel only: the level it settles at on its
  own side and on the other, in dB against the tone }
procedure MeasureOneSide(ALevel, ARate, AFreq: Integer; out AOwn, AOther: Double);
var
  Eq: TParamEq;
  I, Settle, Window: Integer;
  L, R, SumL, SumR: Double;
begin
  Settle := ARate;
  Window := ARate div 10;     // whole periods of every multiple of 10 Hz
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(ARate);
    Eq.SetProfile(Crossfed(ALevel), True);
    SumL := 0.0;
    SumR := 0.0;
    for I := 0 to Settle + Window - 1 do
    begin
      L := 0.25 * Sin(2.0 * Pi * AFreq * I / ARate);
      R := 0.0;
      Eq.ProcessStereo(L, R);
      if I >= Settle then
      begin
        SumL := SumL + L * L;
        SumR := SumR + R * R;
      end;
    end;
    AOwn := 10.0 * Log10(2.0 * SumL / Window / (0.25 * 0.25));
    AOther := 10.0 * Log10(2.0 * SumR / Window / (0.25 * 0.25));
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.AProfileWithoutItIsNotActive;
var
  Eq: TParamEq;
begin
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Crossfed(EQ_XFEED_OFF), True);
    AssertFalse('Nothing to do', Eq.IsActive);
    AssertTrue('Does nothing', EqDoesNothing(Crossfed(EQ_XFEED_OFF), RATE));
    AssertEquals('A cleared profile has none', EQ_XFEED_OFF, EqFlatProfile.Crossfeed);
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.CrossfeedAloneMakesAProfileActive;
var
  Eq: TParamEq;
  Level: Integer;
begin
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
    begin
      Eq.SetProfile(Crossfed(Level), True);
      AssertTrue('Active with strength ' + IntToStr(Level), Eq.IsActive);
      AssertFalse('It does something', EqDoesNothing(Crossfed(Level), RATE));
      AssertTrue('Works at this rate', EqCrossfeedWorks(Level, RATE));
    end;
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), False);
    AssertFalse('Switched off with the equalizer', Eq.IsActive);
    AssertFalse('Another profile', EqSameProfile(Crossfed(EQ_XFEED_LIGHT), Crossfed(EQ_XFEED_MEDIUM)));
    AssertTrue('The same profile', EqSameProfile(Crossfed(EQ_XFEED_LIGHT), Crossfed(EQ_XFEED_LIGHT)));
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.TwoEqualChannelsComeOutBitForBit;
var
  Eq: TParamEq;
  Src: TDoubles;
  I, Level: Integer;
  L, R: Double;
begin
  Src := Noise(20000);
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
  begin
    Eq := TParamEq.Create;
    try
      Eq.SetSampleRate(44100);
      Eq.SetProfile(Crossfed(Level), True);
      for I := 0 to 19999 do
      begin
        L := Src[2 * I];
        R := L;
        Eq.ProcessStereo(L, R);
        if (L <> Src[2 * I]) or (R <> Src[2 * I]) then
          Fail(Format('Strength %d, frame %d: %.17g / %.17g for %.17g', [Level, I, L, R, Src[2 * I]]));
      end;
    finally
      Eq.Free;
    end;
  end;
end;

procedure TTestCrossfeed.EqualChannelsAfterStereoSoundBecomeExactAgain;
var
  Eq: TParamEq;
  Src: TDoubles;
  I, Exact: Integer;
  L, R: Double;
begin
  Src := Noise(4000);
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(44100);
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), True);
    for I := 0 to 3999 do
    begin
      L := Src[2 * I];
      R := Src[2 * I + 1];
      Eq.ProcessStereo(L, R);
    end;
    { what the low-pass still holds dies away; then the frames are exact }
    Exact := -1;
    for I := 0 to 44100 - 1 do
    begin
      L := 0.3 * Sin(I * 0.05);
      R := L;
      Eq.ProcessStereo(L, R);
      if (L = 0.3 * Sin(I * 0.05)) and (R = L) then
      begin
        if Exact < 0 then Exact := I;
      end
      else
        Exact := -1;
    end;
    AssertTrue('Exact again within a second', (Exact >= 0) and (Exact < 44100 - 4410));
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.ASingleChannelIsNotTouched;
var
  Eq: TParamEq;
  Src: TDoubles;
  I: Integer;
  V: Double;
begin
  Src := Noise(5000);
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), True);
    for I := 0 to 4999 do
    begin
      V := Src[I];
      Eq.ProcessMono(V);
      if V <> Src[I] then Fail(Format('One channel, sample %d changed', [I]));
      if Eq.SampleL(Src[I]) <> Src[I] then Fail('SampleL changed a sample');
      if Eq.SampleR(Src[I]) <> Src[I] then Fail('SampleR changed a sample');
    end;
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.ATonOnOneSideMeasuresAsDesigned;
const
  FREQS: array[0..5] of Integer = (50, 200, 700, 2000, 6000, 15000);
var
  Level, RI, FI: Integer;
  Own, Other, WantOwn, WantOther: Double;
begin
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
    for RI := 0 to High(RATES) do
      for FI := 0 to High(FREQS) do
      begin
        MeasureOneSide(Level, RATES[RI], FREQS[FI], Own, Other);
        WantOwn := EqCrossfeedDB(Level, RATES[RI], FREQS[FI], False);
        WantOther := EqCrossfeedDB(Level, RATES[RI], FREQS[FI], True);
        AssertEquals(Format('Own side, strength %d, %d Hz at %d', [Level, FREQS[FI], RATES[RI]]),
          WantOwn, Own, 0.01);
        AssertEquals(Format('Other side, strength %d, %d Hz at %d', [Level, FREQS[FI], RATES[RI]]),
          WantOther, Other, 0.01);
      end;
end;

{ the design from its definition, not from the unit's coefficients: a
  first-order low-pass at the strength's frequency, times g = x / (1 + x) }
procedure TTestCrossfeed.TheDesignHasTheValuesOfItsFormula;
const
  HZ: array[EQ_XFEED_LIGHT..EQ_XFEED_STRONG] of Double = (650.0, 700.0, 700.0);
  DB: array[EQ_XFEED_LIGHT..EQ_XFEED_STRONG] of Double = (9.5, 6.0, 4.5);
  FREQS: array[0..4] of Double = (20.0, 100.0, 650.0, 700.0, 3000.0);
var
  Level, FI, RI: Integer;
  X, G, F, Re, Im, WantCross, WantOwn, K: Double;
begin
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
  begin
    X := Power(10.0, -DB[Level] / 20.0);
    G := X / (1.0 + X);
    for FI := 0 to High(FREQS) do
    begin
      F := FREQS[FI];
      { C = g / (1 + j f / fc) }
      K := F / HZ[Level];
      Re := G / (1.0 + K * K);
      Im := -G * K / (1.0 + K * K);
      WantCross := 10.0 * Log10(Re * Re + Im * Im);
      WantOwn := 10.0 * Log10(Sqr(1.0 - Re) + Im * Im);
      { at a high rate the digital filter is the analogue one to a hair }
      AssertEquals(Format('Crossed, strength %d, %.0f Hz', [Level, F]), WantCross,
        EqCrossfeedDB(Level, 352800, F, True), 0.01);
      AssertEquals(Format('Own, strength %d, %.0f Hz', [Level, F]), WantOwn,
        EqCrossfeedDB(Level, 352800, F, False), 0.01);
      { and close to it at every rate, below a few kHz }
      for RI := 0 to High(RATES) do
        AssertEquals(Format('Crossed, strength %d, %.0f Hz at %d', [Level, F, RATES[RI]]), WantCross,
          EqCrossfeedDB(Level, RATES[RI], F, True), 0.15);
    end;
    { far down, the crossed part lies the strength's dB below the direct one }
    AssertEquals('The level of strength ' + IntToStr(Level), -DB[Level],
      EqCrossfeedDB(Level, 96000, 20.0, True) - EqCrossfeedDB(Level, 96000, 20.0, False), 0.02);
    { far up, nothing crosses and the channel is whole }
    AssertTrue('Little crosses at 15 kHz', EqCrossfeedDB(Level, 96000, 15000.0, True) < -30.0);
    AssertEquals('Whole at 15 kHz', 0.0, EqCrossfeedDB(Level, 96000, 15000.0, False), 0.2);
  end;
  AssertTrue('Strong crosses more than medium',
    EqCrossfeedDB(EQ_XFEED_STRONG, RATE, 100.0, True) > EqCrossfeedDB(EQ_XFEED_MEDIUM, RATE, 100.0, True));
  AssertTrue('Medium crosses more than light',
    EqCrossfeedDB(EQ_XFEED_MEDIUM, RATE, 100.0, True) > EqCrossfeedDB(EQ_XFEED_LIGHT, RATE, 100.0, True));
  AssertEquals('Off: nothing crosses', -300.0, EqCrossfeedDB(EQ_XFEED_OFF, RATE, 100.0, True), 0.0);
  AssertEquals('Off: the channel is whole', 0.0, EqCrossfeedDB(EQ_XFEED_OFF, RATE, 100.0, False), 0.0);
end;

procedure TTestCrossfeed.TheSumOfBothChannelsStays;
var
  Eq: TParamEq;
  Src: TDoubles;
  I, Level: Integer;
  L, R, Worst, MovedBy: Double;
begin
  Src := Noise(30000);
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
  begin
    Eq := TParamEq.Create;
    try
      Eq.SetSampleRate(RATE);
      Eq.SetProfile(Crossfed(Level), True);
      Worst := 0.0;
      MovedBy := 0.0;
      for I := 0 to 29999 do
      begin
        L := Src[2 * I];
        R := Src[2 * I + 1];
        Eq.ProcessStereo(L, R);
        Worst := Max(Worst, Abs((L + R) - (Src[2 * I] + Src[2 * I + 1])));
        MovedBy := Max(MovedBy, Abs(L - Src[2 * I]));
      end;
      AssertTrue(Format('Strength %d: the sum moved by %.3g', [Level, Worst]), Worst < 1.0e-14);
      AssertTrue('The channels did change', MovedBy > 0.01);
    finally
      Eq.Free;
    end;
  end;
end;

procedure TTestCrossfeed.APeakRisesByNoMoreThanTheDesignAllows;
var
  Eq: TParamEq;
  Src: TDoubles;
  I, Level: Integer;
  L, R, X, G, Peak, Limit: Double;
begin
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
  begin
    X := Power(10.0, -EQ_XFEED_DB[Level] / 20.0);
    G := X / (1.0 + X);
    Limit := 1.0 + 2.0 * G;
    Eq := TParamEq.Create;
    try
      { the worst there is: the left channel jumps from one rail to the
        other after a long time there, the right one stays }
      Eq.SetSampleRate(RATE);
      Eq.SetProfile(Crossfed(Level), True);
      Peak := 0.0;
      for I := 0 to 2 * RATE - 1 do
      begin
        if I < RATE then L := -1.0 else L := 1.0;
        R := 1.0;
        Eq.ProcessStereo(L, R);
        Peak := Max(Peak, Max(Abs(L), Abs(R)));
      end;
      AssertTrue(Format('Strength %d: %.4f is within %.4f', [Level, Peak, Limit]), Peak <= Limit + 1.0e-9);
      AssertTrue('The worst case does reach above the input', Peak > 1.0 + G);
      { noise at full scale stays within the same limit }
      Eq.Reset;
      Src := Noise(60000, 99);
      Peak := 0.0;
      for I := 0 to 59999 do
      begin
        L := 2.0 * Src[2 * I];
        R := 2.0 * Src[2 * I + 1];
        Eq.ProcessStereo(L, R);
        Peak := Max(Peak, Max(Abs(L), Abs(R)));
      end;
      AssertTrue(Format('Noise, strength %d: %.4f', [Level, Peak]), Peak <= Limit);
    finally
      Eq.Free;
    end;
  end;
  AssertTrue('At most 4.9 dB with the strongest',
    20.0 * Log10(1.0 + 2.0 * Power(10.0, -4.5 / 20.0) / (1.0 + Power(10.0, -4.5 / 20.0))) < 4.9);
end;

procedure TTestCrossfeed.SwitchingOnMovesInWithoutAStep;
const
  HZ = 300;
var
  Eq: TParamEq;
  I, FadeFrames: Integer;
  L, R, PrevR, Step, Worst, Free_: Double;
begin
  { the largest step a 300 Hz tone of 0.5 takes between two samples }
  Free_ := 0.5 * 2.0 * Pi * HZ / RATE;
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Crossfed(EQ_XFEED_OFF), True);
    for I := 0 to 999 do
    begin
      L := 0.5 * Sin(2.0 * Pi * HZ * I / RATE);
      R := 0.0;
      Eq.ProcessStereo(L, R);
      AssertEquals('Nothing crosses yet', 0.0, R, 0.0);
    end;
    Eq.MarkPlayed;
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), True);
    AssertTrue('A move is in work', Eq.Moving);
    FadeFrames := RATE * EQ_FADE_MS div 1000;
    PrevR := 0.0;
    Worst := 0.0;
    for I := 1000 to 1000 + 2 * FadeFrames do
    begin
      L := 0.5 * Sin(2.0 * Pi * HZ * I / RATE);
      R := 0.0;
      Eq.ProcessStereo(L, R);
      Step := Abs(R - PrevR);
      if Step > Worst then Worst := Step;
      PrevR := R;
      if I = 1000 + FadeFrames div 2 then AssertTrue('Still moving half way', Eq.Moving);
    end;
    AssertFalse('The move has ended', Eq.Moving);
    AssertTrue('Something crosses now', Abs(PrevR) > 0.0);
    AssertTrue(Format('No step: %.5f against a tone''s own %.5f', [Worst, Free_]), Worst < Free_);
  finally
    Eq.Free;
  end;
end;

{ From one strength to another: the crossed part of a low tone on one side
  goes from its old level to its new one and never swings above it }
procedure TTestCrossfeed.AChangeOfStrengthNeverSwingsAbove;
const
  HZ = 40;
var
  Eq: TParamEq;
  I, FadeFrames, N: Integer;
  L, R, High_, Before, After: Double;
begin
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Crossfed(EQ_XFEED_MEDIUM), True);
    N := RATE;
    Before := 0.0;
    for I := 0 to N - 1 do
    begin
      L := 0.5 * Sin(2.0 * Pi * HZ * I / RATE);
      R := 0.0;
      Eq.ProcessStereo(L, R);
      if I > N - RATE div 20 then Before := Max(Before, Abs(R));
    end;
    Eq.MarkPlayed;
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), True);
    FadeFrames := RATE * EQ_FADE_MS div 1000;
    After := 0.5 * Power(10.0, EqCrossfeedDB(EQ_XFEED_STRONG, RATE, HZ, True) / 20.0);
    High_ := 0.0;
    { the peaks of the crossed tone, period by period, during the move and
      the 200 ms after it }
    N := RATE + FadeFrames + RATE div 5;
    for I := RATE to N - 1 do
    begin
      L := 0.5 * Sin(2.0 * Pi * HZ * I / RATE);
      R := 0.0;
      Eq.ProcessStereo(L, R);
      High_ := Max(High_, Abs(R));
    end;
    AssertTrue('Medium was settled', Abs(Before - 0.5 * Power(10.0,
      EqCrossfeedDB(EQ_XFEED_MEDIUM, RATE, HZ, True) / 20.0)) < 0.002);
    AssertTrue(Format('Never above the new level: %.5f / %.5f', [High_, After]), High_ <= After * 1.01);
    AssertTrue('And it arrives there', High_ >= After * 0.99);
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.BothLoopsGiveTheSameBits;
const
  FRAMES = 20000;
var
  A, B: TEqProfile;
  Ref, Got: TDoubles;
  Src: TDoubles;
  I, K: Integer;

  procedure Run(const AName: string; var AOut: TDoubles);
  var
    Eq: TParamEq;
    N: Integer;
    L, R: Double;
  begin
    SetEqSimd(AName);
    SetLength(AOut, FRAMES * 2);
    Eq := TParamEq.Create;
    try
      Eq.SetSampleRate(44100);
      Eq.SetProfile(A, True);
      for N := 0 to FRAMES - 1 do
      begin
        if N = FRAMES div 3 then
        begin
          Eq.MarkPlayed;
          Eq.SetProfile(B, True);
        end;
        L := Src[2 * N];
        R := Src[2 * N + 1];
        Eq.SamplePair(L, R);
        if Eq.Moving then Eq.Advance(1);
        AOut[2 * N] := L;
        AOut[2 * N + 1] := R;
      end;
    finally
      Eq.Free;
    end;
  end;

begin
  Src := Noise(FRAMES, 777);
  A := EqFlatProfile;
  A.PreampDB := -4;
  A.Split := True;
  A.Crossfeed := EQ_XFEED_MEDIUM;
  for K := 0 to 5 do
  begin
    EqAdd(A.Left, EqFilter(ekPeak, 70 * Power(2.2, K), 3 - K, 0.9 + K * 0.3));
    if K < 4 then EqAdd(A.Right, EqFilter(ekPeak, 90 * Power(2.0, K), K - 2, 1.0 + K * 0.2));
  end;
  B := A;
  B.Crossfeed := EQ_XFEED_LIGHT;
  B.Left.Filters[2].GainDB := -5;
  Ref := nil;
  Got := nil;
  try
    Run('pascal', Ref);
    Run('sse2', Got);
    for I := 0 to FRAMES * 2 - 1 do
      if Got[I] <> Ref[I] then
        Fail(Format('Sample %d differs (%.17g / %.17g)', [I, Got[I], Ref[I]]));
    AssertTrue('Something was played', Abs(Ref[FRAMES]) > 0);
  finally
    SetEqSimd('auto');
  end;
end;

{ a tone on the left only, a filter of the left channel alone that takes
  12 dB off at that tone, a preamp of -6 dB: what crosses is the crossfeed's
  share of the FILTERED tone, times the preamp (crossed in front of the
  filters, it would arrive 12 dB louder) }
procedure TTestCrossfeed.ItWorksBehindTheFiltersAndThePreamp;
const
  HZ = 100;
var
  Eq: TParamEq;
  P: TEqProfile;
  I, N: Integer;
  L, R, Sum, Got, Want: Double;
begin
  P := Crossfed(EQ_XFEED_STRONG);
  P.PreampDB := -6.0;
  P.Split := True;
  EqAdd(P.Left, EqFilter(ekPeak, HZ, -12.0, 1.0));
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(P, True);
    N := 2 * RATE;
    Sum := 0.0;
    for I := 0 to N + RATE div 10 - 1 do
    begin
      L := 0.25 * Sin(2.0 * Pi * HZ * I / RATE);
      R := 0.0;
      Eq.ProcessStereo(L, R);
      if I >= N then Sum := Sum + R * R;
    end;
    Got := 10.0 * Log10(2.0 * Sum / (RATE div 10) / (0.25 * 0.25));
    Want := EqResponseDB(P, False, RATE, HZ) + EqCrossfeedDB(EQ_XFEED_STRONG, RATE, HZ, True);
    AssertEquals('The crossed part of the filtered tone', Want, Got, 0.02);
    AssertEquals('The curve of a channel does not count the crossfeed',
      EqResponseDB(P, False, RATE, HZ), -18.0, 0.01);
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.SaveAndRestorePutEverythingBack;
var
  Eq: TParamEq;
  Src, A, B: TDoubles;
  State: TEqSnapshot;
  I: Integer;
  L, R: Double;
begin
  Src := Noise(9000, 31);
  SetLength(A, 6000);
  SetLength(B, 6000);
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Crossfed(EQ_XFEED_MEDIUM), True);
    for I := 0 to 2999 do
    begin
      L := Src[2 * I];
      R := Src[2 * I + 1];
      Eq.ProcessStereo(L, R);
    end;
    Eq.SaveState(State);
    for I := 3000 to 5999 do
    begin
      L := Src[2 * I];
      R := Src[2 * I + 1];
      Eq.ProcessStereo(L, R);
      A[2 * (I - 3000)] := L;
      A[2 * (I - 3000) + 1] := R;
    end;
    Eq.RestoreState(State);
    for I := 3000 to 5999 do
    begin
      L := Src[2 * I];
      R := Src[2 * I + 1];
      Eq.ProcessStereo(L, R);
      B[2 * (I - 3000)] := L;
      B[2 * (I - 3000) + 1] := R;
    end;
    AssertTrue('The same samples the second time', CompareMem(@A[0], @B[0], Length(A) * SizeOf(Double)));
    AssertTrue('They were changed', A[100] <> Src[6100]);
  finally
    Eq.Free;
  end;
end;

procedure TTestCrossfeed.AStrengthThatIsNoneIsOff;
var
  Eq: TParamEq;
  P: TEqProfile;
  Bad: Integer;
  L, R: Double;
const
  BADS: array[0..3] of Integer = (-1, 4, 255, -2147483647);
begin
  for Bad in BADS do
  begin
    P := Crossfed(Bad);
    AssertFalse('No such strength works', EqCrossfeedWorks(Bad, RATE));
    AssertEquals('Nothing crosses', -300.0, EqCrossfeedDB(Bad, RATE, 100.0, True), 0.0);
    AssertTrue('Brought in', EqSanitize(P));
    AssertEquals('Off', EQ_XFEED_OFF, P.Crossfeed);
    Eq := TParamEq.Create;
    try
      Eq.SetSampleRate(RATE);
      Eq.SetProfile(Crossfed(Bad), True);
      AssertFalse('Not active', Eq.IsActive);
      L := 0.5;
      R := -0.25;
      Eq.ProcessStereo(L, R);
      AssertEquals(0.5, L, 0.0);
      AssertEquals(-0.25, R, 0.0);
    finally
      Eq.Free;
    end;
  end;
  { a rate too low for the low-pass: none, and nothing raised }
  AssertFalse(EqCrossfeedWorks(EQ_XFEED_STRONG, 1000));
  AssertFalse(EqCrossfeedWorks(EQ_XFEED_STRONG, 0));
  AssertTrue(EqDoesNothing(Crossfed(EQ_XFEED_STRONG), 1000));
end;

procedure TTestCrossfeed.TheSamplesStayAsTheyAre;
const
  EXPECTED = 'C6DE6111C5690359';
var
  Eq: TParamEq;
  Buf: TDoubles;
  P: TEqProfile;
  Hash: QWord;
  B: PByte;
  I: Integer;
begin
  Buf := Noise(10000, 2026);
  P := Crossfed(EQ_XFEED_MEDIUM);
  P.PreampDB := -3.5;
  EqAdd(P.Left, EqFilter(ekLowShelf, 105, 5.5, 0.7));
  EqAdd(P.Left, EqFilter(ekPeak, 3200, -3.4, 2.5));
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(44100);
    Eq.SetProfile(P, True);
    Eq.ProcessBlock(@Buf[0], 6000, 2);
    Eq.MarkPlayed;
    P.Crossfeed := EQ_XFEED_STRONG;
    Eq.SetProfile(P, True);
    Eq.ProcessBlock(@Buf[12000], 4000, 2);
  finally
    Eq.Free;
  end;
  Hash := QWord($CBF29CE484222325);
  B := PByte(@Buf[0]);
  {$push}{$R-}{$Q-}
  for I := 0 to Length(Buf) * SizeOf(Double) - 1 do
    Hash := (Hash xor B[I]) * QWord($100000001B3);
  {$pop}
  AssertEquals('The hash of the samples', EXPECTED, IntToHex(Hash, 16));
end;

{ A profile may raise the level by at most EQ_MAX_BOOST_DB, its crossfeed
  included: the crossfeed can add 1 + 2g to a peak, so a profile at the limit
  gets a lower preamp when it has crossfeed; one well below it keeps its own }
procedure TTestCrossfeed.TheBoostLimitCountsWhatTheCrossfeedAdds;
var
  P: TEqProfile;
  Level: Integer;
  X, Rise: Double;
begin
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
  begin
    X := Power(10.0, -EQ_XFEED_DB[Level] / 20.0);
    Rise := 20.0 * Log10(1.0 + 2.0 * X / (1.0 + X));
    { at the limit without crossfeed }
    P := EqFlatProfile;
    EqAdd(P.Left, EqFilter(ekPeak, 100, 24.0, 1.0));
    AssertFalse('At the limit, nothing to change', EqSanitize(P));
    AssertEquals(0.0, P.PreampDB, 0.0);
    P.Crossfeed := Level;
    AssertTrue('With crossfeed it is over the limit', EqSanitize(P));
    AssertEquals(Format('The preamp comes down by what strength %d adds', [Level]), -Rise, P.PreampDB, 0.01);
    AssertEquals('The filter stays', 24.0, P.Left.Filters[0].GainDB, 0.0);
    AssertEquals('The crossfeed stays', Level, P.Crossfeed);
    { well below the limit: untouched }
    P := EqFlatProfile;
    P.PreampDB := -6.0;
    EqAdd(P.Left, EqFilter(ekPeak, 100, 12.0, 1.0));
    P.Crossfeed := Level;
    AssertFalse('Well below the limit', EqSanitize(P));
    AssertEquals(-6.0, P.PreampDB, 0.0);
  end;
  AssertTrue('Strong adds the most', 20.0 * Log10(1.0 + 2.0 * Power(10.0, -4.5 / 20.0) /
    (1.0 + Power(10.0, -4.5 / 20.0))) > 4.8);
end;

{ The play thread says how many channels it hands over. With one, the
  crossfeed has nothing to cross: a profile with only crossfeed is not
  active (the stream stays bit-perfect), one with filters is; with two it is
  active as before. }
procedure TTestCrossfeed.OneChannelLeavesACrossfeedOnlyProfileInactive;
var
  Eq: TParamEq;
  P: TEqProfile;
begin
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Crossfed(EQ_XFEED_MEDIUM), True);
    AssertTrue('Two channels by default', Eq.IsActive);
    Eq.SetChannels(1);
    AssertFalse('One channel: nothing to cross', Eq.IsActive);
    Eq.SetChannels(2);
    AssertTrue('Two again', Eq.IsActive);
    P := Crossfed(EQ_XFEED_MEDIUM);
    EqAdd(P.Left, EqFilter(ekPeak, 1000, 3.0, 1.0));
    Eq.SetProfile(P, True);
    Eq.SetChannels(1);
    AssertTrue('One channel with a filter', Eq.IsActive);
    P := Crossfed(EQ_XFEED_MEDIUM);
    P.PreampDB := -2.0;
    Eq.SetProfile(P, True);
    AssertTrue('One channel with a preamp', Eq.IsActive);
    Eq.SetProfile(Crossfed(EQ_XFEED_OFF), True);
    AssertFalse('Nothing at all', Eq.IsActive);
    { a move is active in either case, so its frames are counted }
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), True);
    Eq.MarkPlayed;
    Eq.SetProfile(P, True);
    AssertTrue('Moving', Eq.Moving);
    AssertTrue('A move counts', Eq.IsActive);
    Eq.SetChannels(5);
    Eq.FinishMove;
    Eq.SetProfile(Crossfed(EQ_XFEED_STRONG), True);
    Eq.FinishMove;
    AssertFalse('More than two channels count as not two', Eq.IsActive);
  finally
    Eq.Free;
  end;
end;

initialization
  RegisterTest(TTestCrossfeed);

end.
