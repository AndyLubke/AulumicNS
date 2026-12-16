unit TestParamEq;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestParamEq
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The parametric equalizer (AuParamEq): a profile that does nothing leaves
  the samples bit for bit; every kind of filter measures as its curve and as
  the known values of its formula; the preamp; left and right with their own
  filters; what is left out at a sample rate; a change while samples run
  moves in without a step and a change during such a move arrives after it;
  SaveState / RestoreState put everything back; values out of range.
  =============================================================================}

interface

uses
  Classes, SysUtils, Math, fpcunit, testregistry, AuParamEq;

type
  TTestParamEq = class(TTestCase)
  published
    procedure AProfileThatDoesNothingLeavesTheSamples;
    procedure EveryKindMeasuresAsItsCurve;
    procedure TheCurveHasTheValuesOfTheFormulas;
    procedure ThePreampIsApplied;
    procedure LeftAndRightHaveTheirOwnFilters;
    procedure AFilterThatCannotWorkIsLeftOut;
    procedure AChangeWhilePlayingMovesInWithoutAStep;
    procedure AChangeBeforeAnySampleArrivesAtOnce;
    procedure AChangeDuringAMoveArrivesAfterIt;
    procedure SwitchingOffMovesBackToTheSamples;
    procedure SaveAndRestorePutEverythingBack;
    procedure TheBlockAndTheSampleWayAgree;
    procedure ValuesOutOfRangeAreBroughtIn;
    procedure TheSamplesOfAProfileStayAsTheyAre;
    procedure AnEditKeepsTheBassFiltersSettled;
    procedure TheFiltersCountedAreThoseThatWork;
    procedure TheCurveOfAnUncheckedProfileIsThatPlayed;
    procedure TheAssemblerLoopGivesThePascalBits;
  end;

implementation

const
  RATE = 48000;

type
  TDoubles = array of Double;

{ a profile with the usual mix of filters, as a headphone profile has them }
function HeadphoneProfile: TEqProfile;
begin
  Result := EqFlatProfile;
  Result.PreampDB := -6.2;
  EqAdd(Result.Left, EqFilter(ekLowShelf, 105, 6.5, 0.7));
  EqAdd(Result.Left, EqFilter(ekPeak, 178, -2.1, 0.85));
  EqAdd(Result.Left, EqFilter(ekPeak, 1450, 1.8, 1.2));
  EqAdd(Result.Left, EqFilter(ekPeak, 3200, -3.4, 2.5));
  EqAdd(Result.Left, EqFilter(ekPeak, 5900, 4.0, 4.0));
  EqAdd(Result.Left, EqFilter(ekHighShelf, 10000, -2.5, 0.7));
end;

function Noise(ACount: Integer): TDoubles;
var
  I: Integer;
  Seed: Cardinal;
begin
  Result := nil;
  SetLength(Result, ACount);
  Seed := 12345;
  for I := 0 to ACount - 1 do
  begin
    {$push}{$R-}{$Q-}
    Seed := Seed * 1664525 + 1013904223;
    {$pop}
    Result[I] := (Integer(Seed shr 8) - 8388608) / 16777216.0;
  end;
end;

function SameBits(const A, B: TDoubles): Boolean;
begin
  Result := (Length(A) = Length(B)) and
    ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A) * SizeOf(Double)));
end;

{ the level, in dB, at which a sine of AFreq comes out of the equalizer's
  left (or right) channel once it has settled }
function MeasuredDB(const AProfile: TEqProfile; ARight: Boolean; AFreq: Integer): Double;
const
  SETTLE = RATE * 2;
  WINDOW = RATE div 10;      // whole periods of every multiple of 10 Hz
var
  Eq: TParamEq;
  I: Integer;
  L, R, V, Sum: Double;
begin
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(AProfile, True);
    Sum := 0.0;
    for I := 0 to SETTLE + WINDOW - 1 do
    begin
      V := 0.25 * Sin(2.0 * Pi * AFreq * I / RATE);
      L := V;
      R := V;
      Eq.ProcessStereo(L, R);
      if I >= SETTLE then
        if ARight then Sum := Sum + R * R else Sum := Sum + L * L;
    end;
    Result := 10.0 * Log10(2.0 * Sum / WINDOW / (0.25 * 0.25));
  finally
    Eq.Free;
  end;
end;

function OneFilter(AKind: TEqKind; AHz, AGainDB, AQ: Double): TEqProfile;
begin
  Result := EqFlatProfile;
  EqAdd(Result.Left, EqFilter(AKind, AHz, AGainDB, AQ));
end;

procedure TTestParamEq.AProfileThatDoesNothingLeavesTheSamples;
var
  Eq: TParamEq;
  Src, Buf: TDoubles;
  P: TEqProfile;
begin
  Src := Noise(4000);
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    { no profile at all }
    AssertFalse('Nothing set: not active', Eq.IsActive);
    Buf := Copy(Src);
    Eq.ProcessBlock(@Buf[0], 2000, 2);
    AssertTrue('Nothing set: the samples', SameBits(Src, Buf));
    { a profile with filters, switched off }
    Eq.SetProfile(HeadphoneProfile, False);
    AssertFalse('Off: not active', Eq.IsActive);
    Buf := Copy(Src);
    Eq.ProcessBlock(@Buf[0], 2000, 2);
    AssertTrue('Off: the samples', SameBits(Src, Buf));
    { on, but every filter is off or at 0 dB and the preamp is 0 }
    P := EqFlatProfile;
    EqAdd(P.Left, EqFilter(ekPeak, 1000, 0.0, 1.0));
    EqAdd(P.Left, EqFilter(ekLowShelf, 100, 0.0, 0.7));
    EqAdd(P.Left, EqFilter(ekPeak, 2000, 6.0, 1.0));
    P.Left.Filters[2].Enabled := False;
    AssertTrue(EqDoesNothing(P, RATE));
    Eq.SetProfile(P, True);
    AssertFalse('Nothing to do: not active', Eq.IsActive);
    Buf := Copy(Src);
    Eq.ProcessBlock(@Buf[0], 2000, 2);
    AssertTrue('Nothing to do: the samples', SameBits(Src, Buf));
  finally
    Eq.Free;
  end;
end;

procedure TTestParamEq.EveryKindMeasuresAsItsCurve;
const
  FREQS: array[0..7] of Integer = (40, 100, 300, 1000, 2500, 6000, 12000, 18000);
var
  K: TEqKind;
  P: TEqProfile;
  I: Integer;
  Want, Got: Double;
begin
  for K := Low(TEqKind) to High(TEqKind) do
  begin
    P := OneFilter(K, 1500, 7.5, 1.3);
    P.PreampDB := -3.0;
    for I := 0 to High(FREQS) do
    begin
      Want := EqResponseDB(P, False, RATE, FREQS[I]);
      Got := MeasuredDB(P, False, FREQS[I]);
      AssertEquals(Format('Kind %d at %d Hz', [Ord(K), FREQS[I]]), Want, Got, 0.01);
    end;
  end;
  { the whole headphone profile }
  P := HeadphoneProfile;
  for I := 0 to High(FREQS) do
    AssertEquals(Format('Profile at %d Hz', [FREQS[I]]),
      EqResponseDB(P, False, RATE, FREQS[I]), MeasuredDB(P, False, FREQS[I]), 0.01);
end;

procedure TTestParamEq.TheCurveHasTheValuesOfTheFormulas;
var
  P: TEqProfile;
begin
  { a peak has its gain at its frequency, and nothing far from it }
  P := OneFilter(ekPeak, 1000, 6.0, 2.0);
  AssertEquals('Peak at its frequency', 6.0, EqResponseDB(P, False, RATE, 1000), 1e-9);
  AssertEquals('Peak far below', 0.0, EqResponseDB(P, False, RATE, 20), 0.01);
  P := OneFilter(ekPeak, 1000, -9.0, 0.7);
  AssertEquals('A cut at its frequency', -9.0, EqResponseDB(P, False, RATE, 1000), 1e-9);
  { a shelf has its gain on its side, half of it at its frequency, nothing on the other side }
  P := OneFilter(ekLowShelf, 200, 8.0, EQ_DEFAULT_Q);
  AssertEquals('Low shelf far below', 8.0, EqResponseDB(P, False, RATE, 10.5), 0.02);
  AssertEquals('Low shelf at its frequency', 4.0, EqResponseDB(P, False, RATE, 200), 1e-6);
  AssertEquals('Low shelf far above', 0.0, EqResponseDB(P, False, RATE, 15000), 0.01);
  P := OneFilter(ekHighShelf, 4000, -6.0, EQ_DEFAULT_Q);
  AssertEquals('High shelf far above', -6.0, EqResponseDB(P, False, RATE, 23500), 0.02);
  AssertEquals('High shelf at its frequency', -3.0, EqResponseDB(P, False, RATE, 4000), 1e-6);
  AssertEquals('High shelf far below', 0.0, EqResponseDB(P, False, RATE, 30), 0.01);
  { a low or high pass of Q = 1 / sqrt 2 is 3.01 dB down at its frequency; its gain is not used }
  P := OneFilter(ekLowPass, 5000, 12.0, EQ_DEFAULT_Q);
  AssertEquals('Low pass at its frequency', -3.0103, EqResponseDB(P, False, RATE, 5000), 1e-3);
  AssertEquals('Low pass far below', 0.0, EqResponseDB(P, False, RATE, 50), 0.001);
  AssertTrue('Low pass far above', EqResponseDB(P, False, RATE, 20000) < -24.0);
  P := OneFilter(ekHighPass, 80, 0.0, EQ_DEFAULT_Q);
  AssertEquals('High pass at its frequency', -3.0103, EqResponseDB(P, False, RATE, 80), 1e-3);
  AssertEquals('High pass far above', 0.0, EqResponseDB(P, False, RATE, 8000), 0.001);
  AssertTrue('High pass far below', EqResponseDB(P, False, RATE, 10.5) < -30.0);
  { a notch lets nothing through at its frequency }
  P := OneFilter(ekNotch, 1000, 0.0, 5.0);
  AssertTrue('Notch at its frequency', EqResponseDB(P, False, RATE, 1000) < -100.0);
  AssertEquals('Notch far away', 0.0, EqResponseDB(P, False, RATE, 100), 0.01);
  { the same filter gives the same curve at another sample rate, away from the top }
  P := OneFilter(ekPeak, 1000, 6.0, 2.0);
  AssertEquals('At 44.1 kHz', 6.0, EqResponseDB(P, False, 44100, 1000), 1e-9);
  AssertEquals('At 352.8 kHz', 6.0, EqResponseDB(P, False, 352800, 1000), 1e-9);
  AssertEquals('Beside the peak, two rates', EqResponseDB(P, False, 96000, 700),
    EqResponseDB(P, False, 352800, 700), 0.01);
end;

procedure TTestParamEq.ThePreampIsApplied;
var
  P: TEqProfile;
begin
  P := EqFlatProfile;
  P.PreampDB := -6.0;
  AssertFalse(EqDoesNothing(P, RATE));
  AssertEquals('Measured', -6.0, MeasuredDB(P, False, 1000), 0.0001);
  AssertEquals('In the curve', -6.0, EqResponseDB(P, False, RATE, 1000), 1e-9);
  AssertEquals('Left out of the curve when asked', 0.0, EqResponseDB(P, False, RATE, 1000, False), 1e-9);
  P := OneFilter(ekPeak, 1000, 5.0, 1.0);
  P.PreampDB := -5.0;
  AssertEquals('A boost and its preamp', 0.0, MeasuredDB(P, False, 1000), 0.001);
end;

procedure TTestParamEq.LeftAndRightHaveTheirOwnFilters;
var
  P: TEqProfile;
begin
  P := OneFilter(ekPeak, 1000, 6.0, 2.0);
  { without Split the left filters are those of both channels }
  EqAdd(P.Right, EqFilter(ekPeak, 1000, -12.0, 2.0));
  AssertEquals('Right as left', 6.0, MeasuredDB(P, True, 1000), 0.001);
  AssertEquals('Right as left, the curve', 6.0, EqResponseDB(P, True, RATE, 1000), 1e-9);
  P.Split := True;
  AssertEquals('Left', 6.0, MeasuredDB(P, False, 1000), 0.001);
  AssertEquals('Right', -12.0, MeasuredDB(P, True, 1000), 0.001);
  AssertEquals('Right, the curve', -12.0, EqResponseDB(P, True, RATE, 1000), 1e-9);
  { a right side without filters is a right channel left as it is }
  P.Right.Count := 0;
  AssertEquals('Right untouched', 0.0, MeasuredDB(P, True, 1000), 0.0001);
end;

procedure TTestParamEq.AFilterThatCannotWorkIsLeftOut;
var
  F: TEqFilter;
  P: TEqProfile;
begin
  F := EqFilter(ekPeak, 19000, 6.0, 2.0);
  AssertTrue('19 kHz at 44.1 kHz', EqFilterWorks(F, 44100));
  AssertFalse('19 kHz at 32 kHz', EqFilterWorks(F, 32000));
  AssertFalse('No rate', EqFilterWorks(F, 0));
  F.Enabled := False;
  AssertFalse('Switched off', EqFilterWorks(F, 44100));
  AssertFalse('A peak of 0 dB', EqFilterWorks(EqFilter(ekPeak, 1000, 0.0, 1.0), RATE));
  AssertFalse('A shelf of 0 dB', EqFilterWorks(EqFilter(ekHighShelf, 1000, 0.0, 1.0), RATE));
  AssertTrue('A low pass has no gain to be 0', EqFilterWorks(EqFilter(ekLowPass, 1000, 0.0, 1.0), RATE));
  AssertTrue('A notch', EqFilterWorks(EqFilter(ekNotch, 1000, 0.0, 1.0), RATE));
  { the filter above the rate's reach changes nothing there, the others still work }
  P := OneFilter(ekPeak, 19000, 6.0, 2.0);
  EqAdd(P.Left, EqFilter(ekPeak, 1000, 4.0, 1.0));
  AssertEquals('At 32 kHz only the second', 4.0, EqResponseDB(P, False, 32000, 1000), 1e-6);
  AssertEquals('Nothing at 12 kHz', 0.0, EqResponseDB(P, False, 32000, 12000), 0.05);
  AssertTrue('At 44.1 kHz the first works', EqResponseDB(P, False, 44100, 19000) > 5.9);
end;

procedure TTestParamEq.AChangeWhilePlayingMovesInWithoutAStep;
var
  Eq: TParamEq;
  P: TEqProfile;
  I, Len: Integer;
  L, R, Prev, Step, MaxStep: Double;
begin
  P := EqFlatProfile;
  P.PreampDB := -6.0206;      // half
  Len := RATE * EQ_FADE_MS div 1000;
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(EqFlatProfile, True);
    L := 0.5; R := 0.5;
    Eq.ProcessStereo(L, R);
    Eq.MarkPlayed;
    Eq.SetProfile(P, True);
    AssertTrue('A move began', Eq.Moving);
    Prev := 0.5;
    MaxStep := 0.0;
    for I := 1 to Len do
    begin
      L := 0.5; R := 0.5;
      Eq.ProcessStereo(L, R);
      AssertTrue('Never above where it began', L <= 0.5 + 1e-12);
      AssertTrue('Never below where it ends', L >= 0.25 - 1e-6);
      Step := Abs(L - Prev);
      if Step > MaxStep then MaxStep := Step;
      Prev := L;
      AssertEquals('Both channels the same', L, R, 0.0);
    end;
    AssertFalse('The move has ended', Eq.Moving);
    AssertEquals('At the new level', 0.25, L, 1e-5);
    { an eased move of a quarter over Len samples: its steepest step is 1.5 x the even one }
    AssertTrue(Format('Steepest step %g', [MaxStep]), MaxStep <= 0.25 / Len * 1.51);
    AssertTrue('And it did move', MaxStep > 0.25 / Len);
  finally
    Eq.Free;
  end;
end;

procedure TTestParamEq.AChangeBeforeAnySampleArrivesAtOnce;
var
  Eq: TParamEq;
  P: TEqProfile;
  L, R: Double;
begin
  P := EqFlatProfile;
  P.PreampDB := -6.0206;
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(P, True);
    AssertFalse('Nothing played yet: no move', Eq.Moving);
    L := 0.5; R := 0.5;
    Eq.ProcessStereo(L, R);
    AssertEquals(0.25, L, 1e-5);
    { after a reset too }
    Eq.MarkPlayed;
    Eq.Reset;
    Eq.SetProfile(EqFlatProfile, True);
    AssertFalse('After a reset: no move', Eq.Moving);
    AssertFalse(Eq.IsActive);
  finally
    Eq.Free;
  end;
end;

procedure TTestParamEq.AChangeDuringAMoveArrivesAfterIt;
var
  Eq: TParamEq;
  A, B: TEqProfile;
  I, Len: Integer;
  L, R: Double;
begin
  A := EqFlatProfile;
  A.PreampDB := -6.0206;
  B := EqFlatProfile;
  B.PreampDB := -12.0412;     // a quarter
  Len := RATE * EQ_FADE_MS div 1000;
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.MarkPlayed;
    Eq.SetProfile(A, True);
    for I := 1 to Len div 2 do
    begin
      L := 0.8; R := 0.8;
      Eq.ProcessStereo(L, R);
    end;
    { in the middle of the first move: two more changes, the last one counts }
    Eq.SetProfile(EqFlatProfile, True);
    Eq.SetProfile(B, True);
    for I := 1 to Len div 2 do
    begin
      L := 0.8; R := 0.8;
      Eq.ProcessStereo(L, R);
    end;
    AssertEquals('The first move ends where it was going', 0.4, L, 1e-5);
    AssertTrue('The next one has begun', Eq.Moving);
    for I := 1 to Len do
    begin
      L := 0.8; R := 0.8;
      Eq.ProcessStereo(L, R);
      AssertTrue('Downwards only', (L <= 0.4 + 1e-9) and (L >= 0.2 - 1e-6));
    end;
    AssertFalse(Eq.Moving);
    AssertEquals('The last profile asked for', 0.2, L, 1e-5);
    { asking for what is being moved to changes nothing }
    Eq.SetProfile(A, True);
    Eq.SetProfile(A, True);
    L := 0.8; R := 0.8;
    Eq.ProcessStereo(L, R);
    Eq.SetProfile(B, True);
    Eq.SetProfile(A, True);
    for I := 1 to Len do
    begin
      L := 0.8; R := 0.8;
      Eq.ProcessStereo(L, R);
    end;
    AssertFalse('One move, nothing waiting', Eq.Moving);
    AssertEquals(0.4, L, 1e-5);
  finally
    Eq.Free;
  end;
end;

procedure TTestParamEq.SwitchingOffMovesBackToTheSamples;
var
  Eq: TParamEq;
  Src, Buf: TDoubles;
  Len: Integer;
begin
  Len := RATE * EQ_FADE_MS div 1000;
  Src := Noise(2 * (Len + 500));
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(HeadphoneProfile, True);
    Buf := Copy(Src);
    Eq.ProcessBlock(@Buf[0], 500, 2);
    Eq.MarkPlayed;
    AssertFalse('The profile changed the samples', SameBits(Src, Buf));
    Eq.SetProfile(HeadphoneProfile, False);
    AssertTrue('Still active while it moves', Eq.IsActive);
    Buf := Copy(Src);
    Eq.ProcessBlock(@Buf[0], Len, 2);
    AssertFalse('The move is over', Eq.IsActive);
    { from here on the samples are not touched }
    Eq.ProcessBlock(@Buf[2 * Len], 500, 2);
    AssertTrue('Bit for bit after the move',
      CompareMem(@Src[2 * Len], @Buf[2 * Len], 1000 * SizeOf(Double)));
    { the last samples of the move are next to the plain ones }
    AssertEquals(Src[2 * Len - 2], Buf[2 * Len - 2], 1e-9);
  finally
    Eq.Free;
  end;
end;

procedure TTestParamEq.SaveAndRestorePutEverythingBack;
var
  Eq: TParamEq;
  Src, First, Second: TDoubles;
  State: TEqSnapshot;
  P: TEqProfile;
  Round: Integer;
begin
  Src := Noise(6000);
  P := HeadphoneProfile;
  P.PreampDB := -1.0;
  for Round := 0 to 1 do
  begin
    Eq := TParamEq.Create;
    try
      Eq.SetSampleRate(RATE);
      Eq.SetProfile(HeadphoneProfile, True);
      First := Copy(Src);
      Eq.ProcessBlock(@First[0], 500, 2);
      Eq.MarkPlayed;
      if Round = 1 then
      begin
        { in the middle of a move, with another change waiting }
        Eq.SetProfile(P, True);
        Eq.ProcessBlock(@First[1000], 300, 2);
        Eq.SetProfile(EqFlatProfile, True);
      end;
      Eq.SaveState(State);
      First := Copy(Src);
      Eq.ProcessBlock(@First[0], 3000, 2);
      Eq.RestoreState(State);
      Second := Copy(Src);
      Eq.ProcessBlock(@Second[0], 3000, 2);
      AssertTrue(Format('Round %d: the same samples again', [Round]), SameBits(First, Second));
      AssertFalse('And they were changed', SameBits(First, Src));
    finally
      Eq.Free;
    end;
  end;
end;

procedure TTestParamEq.TheBlockAndTheSampleWayAgree;
var
  A, B: TParamEq;
  Src, ByBlock, BySample, Mono, MonoBlock: TDoubles;
  P: TEqProfile;
  I, Done, N: Integer;
begin
  Src := Noise(8000);
  P := HeadphoneProfile;
  P.Split := True;
  EqAdd(P.Right, EqFilter(ekPeak, 800, -4.0, 3.0));
  EqAdd(P.Right, EqFilter(ekHighPass, 30, 0.0, 0.7));
  A := TParamEq.Create;
  B := TParamEq.Create;
  try
    A.SetSampleRate(RATE);
    B.SetSampleRate(RATE);
    A.SetProfile(P, True);
    B.SetProfile(P, True);
    ByBlock := Copy(Src);
    BySample := Copy(Src);
    { blocks of odd sizes against one sample at a time, with a change on the way }
    Done := 0;
    N := 1;
    while Done < 4000 do
    begin
      if Done + N > 4000 then N := 4000 - Done;
      A.ProcessBlock(@ByBlock[2 * Done], N, 2);
      A.MarkPlayed;
      for I := Done to Done + N - 1 do
        B.ProcessStereo(BySample[2 * I], BySample[2 * I + 1]);
      B.MarkPlayed;
      Inc(Done, N);
      if (Done > 1000) and (Done < 1000 + 2 * N) then
      begin
        A.SetProfile(HeadphoneProfile, True);
        B.SetProfile(HeadphoneProfile, True);
      end;
      N := N * 3 mod 97 + 1;
    end;
    AssertTrue('Stereo', SameBits(ByBlock, BySample));
    { one channel uses the left filters }
    A.Reset;
    B.Reset;
    A.SetProfile(P, True);
    B.SetProfile(P, True);
    Mono := Copy(Src, 0, 3000);
    MonoBlock := Copy(Src, 0, 3000);
    A.ProcessBlock(@MonoBlock[0], 3000, 1);
    for I := 0 to 2999 do B.ProcessMono(Mono[I]);
    AssertTrue('Mono', SameBits(MonoBlock, Mono));
    AssertFalse('Mono was changed', SameBits(Mono, Copy(Src, 0, 3000)));
    { and one channel is what the left channel of two would be, through a
      change of profile too }
    A.Reset;
    B.Reset;
    A.SetProfile(P, True);
    B.SetProfile(P, True);
    Mono := Copy(Src, 0, 6000);
    SetLength(ByBlock, 12000);
    for I := 0 to 5999 do
    begin
      ByBlock[2 * I] := Mono[I];
      ByBlock[2 * I + 1] := Mono[I];
    end;
    for I := 0 to 5999 do
    begin
      if I = 2000 then
      begin
        A.MarkPlayed;
        B.MarkPlayed;
        { to a profile whose sides differ as well }
        P.PreampDB := -2.0;
        P.Right.Filters[0].GainDB := 5.0;
        A.SetProfile(P, True);
        B.SetProfile(P, True);
        AssertTrue(A.Moving and B.Moving);
      end;
      A.ProcessMono(Mono[I]);
      B.ProcessStereo(ByBlock[2 * I], ByBlock[2 * I + 1]);
      if not (Mono[I] = ByBlock[2 * I]) then
        Fail(Format('Mono is not the left channel at sample %d', [I]));
    end;
    AssertFalse('The right channel had its own filters', Mono[1500] = ByBlock[2 * 1500 + 1]);
  finally
    A.Free;
    B.Free;
  end;
end;

procedure TTestParamEq.ValuesOutOfRangeAreBroughtIn;
var
  P, Q: TEqProfile;
  Eq: TParamEq;
  Buf: TDoubles;
  I: Integer;
begin
  P := HeadphoneProfile;
  AssertFalse('A good profile stays', EqSanitize(P));
  AssertTrue(EqSameProfile(P, HeadphoneProfile));
  P.PreampDB := NaN;
  P.Left.Filters[0].Hz := 1.0e9;
  P.Left.Filters[1].Q := 0.0;
  P.Left.Filters[2].GainDB := -500.0;
  P.Left.Filters[3].Hz := Infinity;
  P.Left.Count := 500;
  P.Right.Count := -3;
  AssertTrue(EqSanitize(P));
  AssertEquals(0.0, P.PreampDB, 0.0);
  AssertEquals(EQ_MAX_HZ, P.Left.Filters[0].Hz, 0.0);
  AssertEquals(EQ_MIN_Q, P.Left.Filters[1].Q, 0.0);
  AssertEquals(-EQ_MAX_GAIN_DB, P.Left.Filters[2].GainDB, 0.0);
  AssertEquals(1000.0, P.Left.Filters[3].Hz, 0.0);
  AssertEquals(EQ_MAX_FILTERS, P.Left.Count);
  AssertEquals(0, P.Right.Count);
  AssertFalse('Twice changes nothing more', EqSanitize(P));
  { a profile that was never checked does no harm either: finite samples come out }
  Q := HeadphoneProfile;
  Q.PreampDB := NaN;
  Q.Left.Filters[0].Q := 0.0;
  Q.Left.Filters[1].Hz := NaN;
  Q.Left.Filters[2].GainDB := 1.0e6;
  Q.Left.Filters[3].Q := 1.0e12;
  Q.Left.Count := 1000;
  Q.Split := True;
  Q.Right.Count := -7;
  Buf := Noise(4000);
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(Q, True);
    Eq.ProcessBlock(@Buf[0], 1000, 2);
    { while samples run it is compared with what plays: no fault there either }
    Eq.MarkPlayed;
    Eq.SetProfile(Q, True);
    AssertFalse('The same profile again is no change', Eq.Moving);
    Q.Left.Filters[4].GainDB := NaN;
    Eq.SetProfile(Q, True);
    Eq.SetProfile(Q, True);
    Eq.ProcessBlock(@Buf[2000], 1000, 2);
    for I := 0 to High(Buf) do
      AssertFalse('A number', IsNan(Buf[I]) or IsInfinite(Buf[I]));
    AssertTrue('In a sane range', Abs(Buf[I]) < 1000.0);
  finally
    Eq.Free;
  end;
  { a side is full at its limit }
  P := EqFlatProfile;
  for I := 1 to EQ_MAX_FILTERS do
    AssertTrue(EqAdd(P.Left, EqFilter(ekPeak, 100 * I, 1.0)));
  AssertFalse('The twenty-first', EqAdd(P.Left, EqFilter(ekPeak, 5000, 1.0)));
  AssertEquals(EQ_MAX_FILTERS, P.Left.Count);
end;

{ the equalizer's output is held bit for bit: a change to its arithmetic
  must be meant }
procedure TTestParamEq.TheSamplesOfAProfileStayAsTheyAre;
const
  EXPECTED = '24C24FC002087C0D';
var
  Eq: TParamEq;
  Buf: TDoubles;
  P: TEqProfile;
  Hash: QWord;
  B: PByte;
  I: Integer;
begin
  Buf := Noise(20000);
  P := HeadphoneProfile;
  P.Split := True;
  EqAdd(P.Right, EqFilter(ekNotch, 60, 0.0, 8.0));
  EqAdd(P.Right, EqFilter(ekLowPass, 16000, 0.0, 0.7));
  EqAdd(P.Right, EqFilter(ekHighPass, 25, 0.0, 0.7));
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(44100);
    Eq.SetProfile(P, True);
    Eq.ProcessBlock(@Buf[0], 6000, 2);
    Eq.MarkPlayed;
    Eq.SetProfile(HeadphoneProfile, True);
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

{ the highest level of a 35 Hz tone in the 300 ms after a change, a room
  mode cut before it }
function PeakAfterChange(const ABefore, AAfter: TEqProfile; out ASettledBefore: Double): Double;
const
  Hz = 35;
var
  Eq: TParamEq;
  I, N: Integer;
  L, R: Double;
begin
  Eq := TParamEq.Create;
  try
    Eq.SetSampleRate(RATE);
    Eq.SetProfile(ABefore, True);
    ASettledBefore := 0.0;
    N := 4 * RATE;
    for I := 0 to N - 1 do
    begin
      L := Sin(2.0 * Pi * Hz * I / RATE);
      R := L;
      Eq.ProcessStereo(L, R);
      if (I > N - RATE div 10) and (Abs(L) > ASettledBefore) then ASettledBefore := Abs(L);
    end;
    Eq.MarkPlayed;
    Eq.SetProfile(AAfter, True);
    Result := 0.0;
    for I := N to N + RATE * 3 div 10 do
    begin
      L := Sin(2.0 * Pi * Hz * I / RATE);
      R := L;
      Eq.ProcessStereo(L, R);
      if Abs(L) > Result then Result := Abs(L);
    end;
  finally
    Eq.Free;
  end;
end;

{ An edit while music plays does not start the bass filters anew: a change
  of the preamp alone, or of a filter far away, keeps a deep room-mode cut
  settled; the filter that is edited itself goes on from where it was }
procedure TTestParamEq.AnEditKeepsTheBassFiltersSettled;
var
  A, B: TEqProfile;
  Before, Peak: Double;
begin
  A := EqFlatProfile;
  EqAdd(A.Left, EqFilter(ekPeak, 35, -10, 15));
  EqAdd(A.Left, EqFilter(ekPeak, 3000, 2, 1));
  { the preamp }
  B := A;
  B.PreampDB := -1.0;
  Peak := PeakAfterChange(A, B, Before);
  AssertTrue(Format('Preamp: never above the level before (%.3f / %.3f)', [Peak, Before]), Peak <= Before * 1.005);
  { a filter far away }
  B := A;
  B.Left.Filters[1].GainDB := 4;
  Peak := PeakAfterChange(A, B, Before);
  AssertTrue(Format('Another filter: never above the level before (%.3f / %.3f)', [Peak, Before]), Peak <= Before * 1.005);
  { a filter added (Add filter puts it last) }
  B := A;
  EqAdd(B.Left, EqFilter(ekHighPass, 15, 0, 0.7071));
  Peak := PeakAfterChange(A, B, Before);
  AssertTrue(Format('One more filter: no bloom (%.3f / %.3f)', [Peak, Before]), Peak <= Before * 1.1);
  { one put in front of the cut changes what reaches the cut: a smaller
    swell than a start from nothing (0.654) is all that can be had }
  B := EqFlatProfile;
  EqAdd(B.Left, EqFilter(ekHighPass, 15, 0, 0.7071));
  EqAdd(B.Left, A.Left.Filters[0]);
  EqAdd(B.Left, A.Left.Filters[1]);
  Peak := PeakAfterChange(A, B, Before);
  AssertTrue(Format('One more filter in front: less than anew (%.3f / %.3f)', [Peak, Before]), Peak <= 0.5);
  { the cut itself made a little deeper }
  B := A;
  B.Left.Filters[0].GainDB := -12;
  Peak := PeakAfterChange(A, B, Before);
  AssertTrue(Format('The cut deeper: no bloom (%.3f / %.3f)', [Peak, Before]), Peak <= Before * 1.1);
end;

procedure TTestParamEq.TheFiltersCountedAreThoseThatWork;
var
  P: TEqProfile;
begin
  P := EqFlatProfile;
  EqAdd(P.Left, EqFilter(ekPeak, 1000, 3, 1));
  EqAdd(P.Left, EqFilter(ekPeak, 25000, 3, 1));     // left out at 44.1 kHz
  EqAdd(P.Left, EqFilter(ekPeak, 500, 0, 1));       // 0 dB: nothing
  EqAdd(P.Left, EqFilter(ekLowPass, 18000, 0, 0.7));
  P.Left.Filters[3].Enabled := False;
  AssertEquals(1, EqWorkingFilters(P, 44100));
  AssertEquals(2, EqWorkingFilters(P, 96000));
  P.Split := True;
  EqAdd(P.Right, EqFilter(ekNotch, 50, 0, 10));
  AssertEquals(3, EqWorkingFilters(P, 96000));
end;

{ the curve takes a profile as the equalizer does: a value out of range is
  brought into it first }
procedure TTestParamEq.TheCurveOfAnUncheckedProfileIsThatPlayed;
var
  P, Q: TEqProfile;
begin
  P := EqFlatProfile;
  EqAdd(P.Left, EqFilter(ekPeak, 60000, 6, 1));
  Q := EqFlatProfile;
  EqAdd(Q.Left, EqFilter(ekPeak, EQ_MAX_HZ, 6, 1));
  AssertEquals(EqResponseDB(Q, False, 192000, 30000), EqResponseDB(P, False, 192000, 30000), 1e-9);
  AssertEquals(MeasuredDB(Q, False, 6000), MeasuredDB(P, False, 6000), 1e-6);
end;

{ Both channels side by side in one register give the samples of the
  Pascal loop, bit for bit: with the same number of filters left and right,
  with more on either side, with none on one side, through a change (both
  sets run while it moves) and after it; and frame by frame as the play
  thread calls it, against the two channels one after the other. }
procedure TTestParamEq.TheAssemblerLoopGivesThePascalBits;
const
  FRAMES = 30000;
var
  Shape, I, K: Integer;
  A, B: TEqProfile;
  Eq: TParamEq;
  Ref, Got, One: array of Double;
  Seed: Cardinal;
  L, R: Double;

  procedure Run(const AName: string; var AOut: array of Double; AOneByOne: Boolean);
  var
    N: Integer;
  begin
    SetEqSimd(AName);
    Seed := 4711;
    Eq := TParamEq.Create;
    try
      Eq.SetSampleRate(RATE);
      Eq.SetProfile(A, True);
      for N := 0 to FRAMES - 1 do
      begin
        if N = FRAMES div 3 then
        begin
          Eq.MarkPlayed;
          Eq.SetProfile(B, True);
        end;
        Seed := Cardinal((QWord(Seed) * 1664525 + 1013904223) and $FFFFFFFF);
        L := (Int64(Seed) - 2147483648) / 2147483648.0 * 0.3;
        Seed := Cardinal((QWord(Seed) * 1664525 + 1013904223) and $FFFFFFFF);
        R := (Int64(Seed) - 2147483648) / 2147483648.0 * 0.3;
        if AOneByOne then
        begin
          L := Eq.SampleL(L);
          R := Eq.SampleR(R);
          if Eq.Moving then Eq.Advance(1);
        end
        else
          Eq.ProcessStereo(L, R);
        AOut[2 * N] := L;
        AOut[2 * N + 1] := R;
      end;
    finally
      Eq.Free;
    end;
  end;

begin
  SetLength(Ref, FRAMES * 2);
  SetLength(Got, FRAMES * 2);
  SetLength(One, FRAMES * 2);
  try
    for Shape := 0 to 3 do
    begin
      A := EqFlatProfile;
      A.PreampDB := -3;
      A.Split := True;
      { 0: seven a side; 1: more left; 2: more right; 3: none right }
      for K := 0 to 6 do
      begin
        EqAdd(A.Left, EqFilter(ekPeak, 60 * Power(2.1, K), 4 - K, 0.8 + K * 0.4));
        if (Shape = 0) or ((Shape = 1) and (K < 3)) or (Shape = 2) then
          EqAdd(A.Right, EqFilter(ekPeak, 75 * Power(2.0, K), K - 3, 1.1 + K * 0.3));
      end;
      if Shape = 2 then
        for K := 0 to 4 do EqAdd(A.Right, EqFilter(ekLowShelf, 100 + 40 * K, 1, 0.7));
      B := A;
      B.PreampDB := -5;
      B.Left.Filters[1].GainDB := -6;
      EqAdd(B.Left, EqFilter(ekHighShelf, 9000, 2, 0.7));
      Run('pascal', Ref, False);
      Run('sse2', Got, False);
      Run('pascal', One, True);
      for I := 0 to FRAMES * 2 - 1 do
      begin
        if Got[I] <> Ref[I] then
          Fail(Format('Shape %d: sample %d differs (%.17g / %.17g)', [Shape, I, Got[I], Ref[I]]));
        if One[I] <> Ref[I] then
          Fail(Format('Shape %d: one by one, sample %d differs', [Shape, I]));
      end;
      AssertTrue('Something was played', Abs(Ref[FRAMES]) > 0);
    end;
    {$IFDEF CPUX86_64}
    SetEqSimd('sse2');
    AssertEquals('sse2', EqSimdName);
    {$ENDIF}
    SetEqSimd('pascal');
    AssertEquals('pascal', EqSimdName);
  finally
    SetEqSimd('auto');
  end;
end;

initialization
  RegisterTest(TTestParamEq);

end.
