{ =============================================================================
  AulumicNS tests - TestDsdModulator
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  PCM to DSD: the modulator's design (the weights realize the poles asked
  for, the noise shaping is as deep as its order allows), the stream it
  makes (its mean is the input, it stays stable at full level and recovers
  when driven beyond it) and that the output does not change unnoticed.
  =============================================================================}
unit TestDsdModulator;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, fpcunit, testregistry, AuDsdModulator;

type
  TTestDsdModulator = class(TTestCase)
  private
    function MeanOfBits(const ABits: TBytes): Double;
    function HashOf(const ABits: TBytes): QWord;
  published
    procedure TheDesignRealizesItsPoles;
    procedure OnlyOddOrdersInTheBandAreDesigned;
    procedure TheShapingIsDeepInTheAudioBand;
    procedure AHigherRateShapesDeeper;
    procedure TheMeanOfTheBitsIsTheInput;
    procedure AFullScaleSineLeavesItStable;
    procedure DrivenTooHardItRecovers;
    procedure TheStreamDoesNotChange;
    procedure TheFactorMustBeAMultipleOfEight;
    procedure TheAssemblerLoopGivesThePascalBits;
  end;

implementation

const
  DSD64 = 2822400.0;
  PCM_RATE = 352800;

function TTestDsdModulator.MeanOfBits(const ABits: TBytes): Double;
var
  I, B, Ones: Integer;
begin
  Ones := 0;
  for I := 0 to High(ABits) do
    for B := 0 to 7 do Inc(Ones, (ABits[I] shr B) and 1);
  Result := 2 * Ones / (Length(ABits) * 8) - 1;
end;

function TTestDsdModulator.HashOf(const ABits: TBytes): QWord;
var
  I: Integer;
begin
  Result := QWord($CBF29CE484222325);
  {$push}{$R-}{$Q-}
  for I := 0 to High(ABits) do Result := (Result xor ABits[I]) * QWord($100000001B3);
  {$pop}
end;

procedure TTestDsdModulator.TheDesignRealizesItsPoles;
var
  D: TDsdModDesign;
  Order: Integer;
begin
  for Order in [3, 5, 7] do
  begin
    AssertTrue('order ' + IntToStr(Order), DesignDsdModulator(Order, DSD64, 20000, 1.4, D));
    AssertEquals(Order, D.Order);
    AssertTrue('the weights give the poles asked for, order ' + IntToStr(Order), D.Error < 1e-8);
    AssertEquals('the shaping gain is the one asked for', 1.4, D.MaxGain, 0.002);
    AssertTrue('the first weight is the largest', D.A[0] > D.A[1]);
  end;
end;

procedure TTestDsdModulator.OnlyOddOrdersInTheBandAreDesigned;
var
  D: TDsdModDesign;
begin
  AssertFalse('an even order', DesignDsdModulator(4, DSD64, 20000, 1.4, D));
  AssertFalse('order 9', DesignDsdModulator(9, DSD64, 20000, 1.4, D));
  AssertFalse('a band beyond a quarter of the rate', DesignDsdModulator(5, DSD64, 800000, 1.4, D));
  AssertFalse('no shaping gain', DesignDsdModulator(5, DSD64, 20000, 1.0, D));
end;

procedure TTestDsdModulator.TheShapingIsDeepInTheAudioBand;
var
  D: TDsdModDesign;
begin
  AssertTrue(DesignDsdModulator(5, DSD64, 20000, 1.4, D));
  AssertTrue('order 5 at 1 kHz', 20 * Log10(DsdModNoiseGain(D, DSD64, 1000)) < -95);
  AssertTrue('order 5 at 20 kHz', 20 * Log10(DsdModNoiseGain(D, DSD64, 20000)) < -70);
  AssertTrue('the noise is pushed up, not removed', DsdModNoiseGain(D, DSD64, 1000000) > 1);
  AssertTrue('never above the gain asked for', DsdModNoiseGain(D, DSD64, DSD64 / 2) <= 1.41);
  AssertTrue(DesignDsdModulator(7, DSD64, 20000, 1.3, D));
  AssertTrue('order 7 at 1 kHz', 20 * Log10(DsdModNoiseGain(D, DSD64, 1000)) < -95);
end;

procedure TTestDsdModulator.AHigherRateShapesDeeper;
var
  D64, D256: TDsdModDesign;
  G64, G256: Double;
begin
  AssertTrue(DesignDsdModulator(5, DSD64, 20000, 1.4, D64));
  AssertTrue(DesignDsdModulator(5, DSD64 * 4, 20000, 1.4, D256));
  G64 := 20 * Log10(DsdModNoiseGain(D64, DSD64, 1000));
  G256 := 20 * Log10(DsdModNoiseGain(D256, DSD64 * 4, 1000));
  { four times the rate: 12 dB for each of the five integrators }
  AssertEquals('60 dB deeper at four times the rate', 60, G64 - G256, 3);
end;

procedure TTestDsdModulator.TheMeanOfTheBitsIsTheInput;
var
  D: TDsdModDesign;
  Conv: TPcmToDsd;
  Pcm: array of Double;
  Bits: TBytes;
  I, Order: Integer;
begin
  for Order in [3, 5, 7] do
  begin
    AssertTrue(DesignDsdModulator(Order, DSD64, 20000, 1.4, D));
    Conv := TPcmToDsd.Create(D, 8, 0.5);
    try
      SetLength(Pcm, PCM_RATE div 10);
      for I := 0 to High(Pcm) do Pcm[I] := 0.4;
      SetLength(Bits, Length(Pcm));
      Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
      { PCM 0.4 at the level 0.5 is 0.2 of the full modulation }
      AssertEquals('order ' + IntToStr(Order), 0.2, MeanOfBits(Bits), 0.002);
      AssertEquals(0, Conv.Modulator.Resets);
    finally
      Conv.Free;
    end;
  end;
end;

procedure TTestDsdModulator.AFullScaleSineLeavesItStable;
const
  SETS: array[0..1, 0..1] of Double = ((5, 1.4), (7, 1.3));
var
  D: TDsdModDesign;
  Conv: TPcmToDsd;
  Pcm: array of Double;
  Bits: TBytes;
  I, S, Factor: Integer;
begin
  for S := 0 to 1 do
    for Factor in [8, 32] do
    begin
      AssertTrue(DesignDsdModulator(Round(SETS[S, 0]), PCM_RATE * Factor, 20000, SETS[S, 1], D));
      Conv := TPcmToDsd.Create(D, Factor, 0.5);
      try
        SetLength(Pcm, PCM_RATE div 4);
        for I := 0 to High(Pcm) do Pcm[I] := Sin(2 * Pi * 1000 * I / PCM_RATE);
        SetLength(Bits, Length(Pcm) * (Factor div 8));
        Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
        AssertEquals(Format('order %d, factor %d: no reset at full scale', [D.Order, Factor]), 0, Conv.Modulator.Resets);
        AssertEquals('a sine has no mean', 0, MeanOfBits(Bits), 0.002);
      finally
        Conv.Free;
      end;
    end;
end;

procedure TTestDsdModulator.DrivenTooHardItRecovers;
var
  D: TDsdModDesign;
  Conv: TPcmToDsd;
  Pcm: array of Double;
  Bits: TBytes;
  I, After: Integer;
begin
  AssertTrue(DesignDsdModulator(7, DSD64, 20000, 1.3, D));
  Conv := TPcmToDsd.Create(D, 8, 1.0);
  try
    { far beyond what a single-bit loop can follow }
    SetLength(Pcm, PCM_RATE div 4);
    for I := 0 to High(Pcm) do Pcm[I] := 0.99;
    SetLength(Bits, Length(Pcm));
    Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
    AssertTrue('it ran away and was caught', Conv.Modulator.Resets > 0);
    { quiet input again: no further reset, and the stream follows it }
    for I := 0 to High(Pcm) do Pcm[I] := 0.1;
    Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
    After := Conv.Modulator.Resets;
    Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
    AssertEquals('no reset on quiet input', After, Conv.Modulator.Resets);
    AssertEquals('the stream is the input again', 0.1, MeanOfBits(Bits), 0.002);
  finally
    Conv.Free;
  end;
end;

{ the bits of a fixed signal: a change of the loop's arithmetic shows here }
procedure TTestDsdModulator.TheStreamDoesNotChange;
var
  D: TDsdModDesign;
  Conv: TPcmToDsd;
  Pcm: array of Double;
  Bits: TBytes;
  I: Integer;
  H5, H7: QWord;
begin
  SetLength(Pcm, 20000);
  for I := 0 to High(Pcm) do Pcm[I] := 0.7 * Sin(2 * Pi * 997 * I / PCM_RATE) + 0.2 * Sin(2 * Pi * 7919 * I / PCM_RATE);
  SetLength(Bits, Length(Pcm) * 2);
  AssertTrue(DesignDsdModulator(5, PCM_RATE * 16.0, 20000, 1.4, D));
  Conv := TPcmToDsd.Create(D, 16, 0.5);
  try
    Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
    H5 := HashOf(Bits);
  finally
    Conv.Free;
  end;
  AssertTrue(DesignDsdModulator(7, PCM_RATE * 16.0, 20000, 1.3, D));
  Conv := TPcmToDsd.Create(D, 16, 0.5);
  try
    Conv.Process(@Pcm[0], Length(Pcm), 1, @Bits[0], 1);
    H7 := HashOf(Bits);
  finally
    Conv.Free;
  end;
  AssertEquals('order 5', '4CF541D5DC9AA60C', IntToHex(H5, 16));
  AssertEquals('order 7', '6EF296B863CB7364', IntToHex(H7, 16));
end;

procedure TTestDsdModulator.TheFactorMustBeAMultipleOfEight;
var
  D: TDsdModDesign;
  Raised: Boolean;
begin
  AssertTrue(DesignDsdModulator(5, DSD64, 20000, 1.4, D));
  Raised := False;
  try
    TPcmToDsd.Create(D, 12, 0.5).Free;
  except
    on EArgumentException do Raised := True;
  end;
  AssertTrue(Raised);
end;

{ two channels through the assembler loop, through the Pascal loop of the
  stereo converter and through two single converters: the same bytes, also
  while a channel is driven until it runs away }
procedure TTestDsdModulator.TheAssemblerLoopGivesThePascalBits;
const
  SETS: array[0..1, 0..1] of Double = ((5, 1.4), (7, 1.3));
  FRAMES = 30000;
var
  D: TDsdModDesign;
  Pcm, Left, Right: array of Double;
  AsmL, AsmR, PasL, PasR, OneL, OneR: TBytes;
  St: TPcmToDsdStereo;
  M: TPcmToDsd;
  I, S, Factor, N: Integer;
  Where: string;
begin
  SetLength(Pcm, FRAMES * 2);
  SetLength(Left, FRAMES);
  SetLength(Right, FRAMES);
  for I := 0 to FRAMES - 1 do
  begin
    Left[I] := 0.8 * Sin(2 * Pi * 997 * I / PCM_RATE) + 0.15 * Sin(2 * Pi * 15013 * I / PCM_RATE);
    { the right channel: quiet, then far too loud for a while, then quiet }
    if (I > 12000) and (I < 15000) then Right[I] := 1.99
    else Right[I] := 0.3 * Sin(2 * Pi * 4001 * I / PCM_RATE);
    Pcm[2 * I] := Left[I];
    Pcm[2 * I + 1] := Right[I];
  end;
  for S := 0 to 1 do
    for Factor in [8, 16, 32] do
    begin
      Where := Format(' (order %d, factor %d)', [Round(SETS[S, 0]), Factor]);
      AssertTrue(DesignDsdModulator(Round(SETS[S, 0]), PCM_RATE * Factor, 20000, SETS[S, 1], D));
      N := FRAMES * (Factor div 8);
      SetLength(AsmL, N); SetLength(AsmR, N);
      SetLength(PasL, N); SetLength(PasR, N);
      SetLength(OneL, N); SetLength(OneR, N);
      SetDsdModSimd(True);
      St := TPcmToDsdStereo.Create(D, Factor, 0.5);
      try
        {$ifdef CPUX86_64}
        AssertTrue('the assembler loop is used' + Where, St.Vectorized);
        {$endif}
        St.Process(@Pcm[0], FRAMES, @AsmL[0], @AsmR[0]);
        AssertEquals('the left channel never ran away' + Where, 0, St.Resets[0]);
        AssertTrue('the right channel ran away and was caught' + Where, St.Resets[1] > 0);
      finally
        St.Free;
      end;
      SetDsdModSimd(False);
      try
        St := TPcmToDsdStereo.Create(D, Factor, 0.5);
        try
          AssertFalse(St.Vectorized);
          St.Process(@Pcm[0], FRAMES, @PasL[0], @PasR[0]);
        finally
          St.Free;
        end;
      finally
        SetDsdModSimd(True);
      end;
      M := TPcmToDsd.Create(D, Factor, 0.5);
      try
        M.Process(@Left[0], FRAMES, 1, @OneL[0], 1);
      finally
        M.Free;
      end;
      M := TPcmToDsd.Create(D, Factor, 0.5);
      try
        M.Process(@Right[0], FRAMES, 1, @OneR[0], 1);
      finally
        M.Free;
      end;
      AssertTrue('left: assembler = Pascal' + Where, CompareMem(@AsmL[0], @PasL[0], N));
      AssertTrue('right: assembler = Pascal' + Where, CompareMem(@AsmR[0], @PasR[0], N));
      AssertTrue('left: stereo = single' + Where, CompareMem(@AsmL[0], @OneL[0], N));
      AssertTrue('right: stereo = single' + Where, CompareMem(@AsmR[0], @OneR[0], N));
    end;
end;

initialization  RegisterTest(TTestDsdModulator);

end.
