{%MainUnit AudioSim.lpr}
{ ==============================================================================
  AulumicNS tools - SpecMeasure.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What a spectrum display costs (AudioSim specbench <rate>), in two parts:

    tap       what the play thread would pay: beside the peak of every frame
              (what the meter's pass does now) the mean of the two channels is
              added up and, every DECIM frames, stored as a Single in a ring -
              the samples a display on the UI thread analyses. Time per frame
              with and without, and what that is of one CPU at <rate>.
    analysis  what the UI thread would pay per picture: the newest N samples
              (n=2048,4096) under a Hann window, one FFT (TAuFftPlan), the
              power of the bins summed into 31 bands of a third of an octave
              (20 Hz .. 20 kHz), dB, a rise / fall step. Time per picture and
              what 20 pictures a second are of one CPU.

  The analysed rate is the stream's rate divided by a whole number so that it
  lies at 44.1 .. 48 kHz (DECIM); the bands above half of it stay empty.
  ============================================================================}

const
  SPEC_BANDS = 31;

procedure SpecBench(ARate: Integer);
const
  FRAMES = 1 shl 20;
  RING = 1 shl 16;
var
  Buf: array of LongInt;
  Ring_: array of Single;
  I, K, B, Decim, Fill, WPos, N, Rep, Lo, Hi, Pass, Reps: Integer;
  VL, VR, MaxL, MaxR: Int64;
  Acc: Double;
  T0, TPlain, TTap: Int64;
  Plan: TAuFftPlan;
  Re, Im, Win: array of Double;
  BandLo, BandHi: array[0..SPEC_BANDS - 1] of Integer;
  Level, Shown: array[0..SPEC_BANDS - 1] of Double;
  F, Fc, P, Db, ARate2, Sum: Double;
  FS: TFormatSettings;
  NsPlain, NsTap, UsPic: Double;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  if ARate < 8000 then ARate := 44100;
  Decim := 1;
  while ARate div (Decim + 1) >= 44100 do Inc(Decim);
  ARate2 := ARate / Decim;
  WriteLn('SPEC rate=', ARate, ' decim=', Decim, ' analysed_rate=', FormatFloat('0', ARate2, FS));

  { ---- the tap ---- }
  SetLength(Buf, FRAMES * 2);
  for I := 0 to FRAMES * 2 - 1 do
    Buf[I] := LongInt(Round(Sin(I * 0.001) * 1e9 + Sin(I * 0.37) * 3e8));
  SetLength(Ring_, RING);
  TPlain := High(Int64);
  TTap := High(Int64);
  MaxL := 0; MaxR := 0;
  for Pass := 1 to 7 do
  begin
    { the meter's pass as it is: the peak of both channels }
    T0 := NowUs;
    MaxL := 0; MaxR := 0;
    for I := 0 to FRAMES - 1 do
    begin
      VL := Abs(Int64(Buf[I * 2]));
      VR := Abs(Int64(Buf[I * 2 + 1]));
      if VL > MaxL then MaxL := VL;
      if VR > MaxR then MaxR := VR;
    end;
    if NowUs - T0 < TPlain then TPlain := NowUs - T0;
    { the same with the tap }
    T0 := NowUs;
    MaxL := 0; MaxR := 0;
    Acc := 0; Fill := 0; WPos := 0;
    for I := 0 to FRAMES - 1 do
    begin
      VL := Buf[I * 2];
      VR := Buf[I * 2 + 1];
      Acc := Acc + VL + VR;
      Inc(Fill);
      if Fill >= Decim then
      begin
        Ring_[WPos and (RING - 1)] := Acc * (0.5 / 2147483648.0) / Decim;
        Inc(WPos);
        Acc := 0;
        Fill := 0;
      end;
      VL := Abs(VL);
      VR := Abs(VR);
      if VL > MaxL then MaxL := VL;
      if VR > MaxR then MaxR := VR;
    end;
    if NowUs - T0 < TTap then TTap := NowUs - T0;
  end;
  if MaxL + MaxR = 0 then WriteLn('SPEC silent');
  NsPlain := TPlain * 1000.0 / FRAMES;
  NsTap := TTap * 1000.0 / FRAMES;
  WriteLn('SPEC tap ns_per_frame_meter_now=', FormatFloat('0.00', NsPlain, FS),
    ' with_tap=', FormatFloat('0.00', NsTap, FS),
    ' extra=', FormatFloat('0.00', NsTap - NsPlain, FS),
    ' extra_cpu_percent_at_rate=', FormatFloat('0.000', (NsTap - NsPlain) * ARate * 1e-7, FS));

  { ---- the analysis ---- }
  for Rep := 0 to 1 do
  begin
    if Rep = 0 then N := OptInt('n', 2048) else N := 2 * OptInt('n', 2048);
    Plan := TAuFftPlan.Create(N);
    try
      SetLength(Re, N);
      SetLength(Im, N);
      SetLength(Win, N);
      for I := 0 to N - 1 do Win[I] := 0.5 - 0.5 * Cos(2 * Pi * I / N);
      { the bins of each band: a third of an octave around 20 Hz x 2^(b/3) }
      for B := 0 to SPEC_BANDS - 1 do
      begin
        Fc := 20 * Power(2, B / 3);
        Lo := Round(Fc / Power(2, 1 / 6) * N / ARate2);
        Hi := Round(Fc * Power(2, 1 / 6) * N / ARate2);
        if Lo < 1 then Lo := 1;
        if Hi < Lo then Hi := Lo;
        if Hi > N div 2 - 1 then Hi := N div 2 - 1;
        if Lo > Hi then Lo := Hi + 1;      // above half the rate: empty
        BandLo[B] := Lo;
        BandHi[B] := Hi;
        Shown[B] := 0;
      end;
      Reps := 4000;
      T0 := NowUs;
      for K := 0 to Reps - 1 do
      begin
        { the newest N samples of the ring, under the window }
        WPos := (K * 2205) and (RING - 1);
        for I := 0 to N - 1 do
        begin
          Re[I] := Ring_[(WPos + I) and (RING - 1)] * Win[I];
          Im[I] := 0;
        end;
        Plan.Forward(@Re[0], @Im[0]);
        for B := 0 to SPEC_BANDS - 1 do
        begin
          P := 0;
          for I := BandLo[B] to BandHi[B] do
            P := P + Re[I] * Re[I] + Im[I] * Im[I];
          if P > 1e-20 then Db := 10 * Log10(P / (N * N / 16.0)) else Db := -200;
          Level[B] := (Db + 70) / 70;
          if Level[B] < 0 then Level[B] := 0;
          if Level[B] > 1 then Level[B] := 1;
          { up at once, down a step }
          if Level[B] > Shown[B] then Shown[B] := Level[B]
          else Shown[B] := Shown[B] - Math.Min(0.05, Shown[B] - Level[B]);
        end;
      end;
      UsPic := (NowUs - T0) / Reps;
      Sum := 0;
      for B := 0 to SPEC_BANDS - 1 do Sum := Sum + Shown[B];
      F := ARate2 / N;
      WriteLn('SPEC analysis n=', N, ' bin_hz=', FormatFloat('0.0', F, FS),
        ' window_ms=', FormatFloat('0', N * 1000 / ARate2, FS),
        ' us_per_picture=', FormatFloat('0.0', UsPic, FS),
        ' cpu_percent_at_20_per_s=', FormatFloat('0.000', UsPic * 20 * 1e-4, FS),
        ' bins_in_band_20hz=', BandHi[0] - BandLo[0] + 1,
        ' bins_in_band_100hz=', BandHi[7] - BandLo[7] + 1,
        ' check=', FormatFloat('0.000', Sum, FS));
    finally
      Plan.Free;
    end;
  end;
end;
