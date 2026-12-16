{%MainUnit AudioSim.lpr}
{ ==============================================================================
  AulumicNS tools - ResMeasure.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The resampler, measured (AudioSim resmeasure): test tones go through the
  resampler of AuResample (TAuStreamResampler, as the play thread uses it,
  in 64-bit floating point, nothing rounded to a word length), and what comes
  out is analysed at the output rate with one FFT of RES_N points.

  Coherent sampling, no window: every tone lies exactly on a bin of that FFT
  (its frequency is a whole number of bins at the output rate), so a tone
  leaks nothing into the other bins and the analysis sees down to about
  -300 dB. A window would not: even a Kaiser window of beta 30 shows lines
  near -160 dB of its own at this length. The input tone is computed with a
  whole-number phase (m x out rate x n modulo RES_N x in rate), so it is as
  exact at the input rate as a Double allows.

  For every conversion, phase and quality:
    pass band  tones near 20 Hz, 1 kHz, 10 kHz and 20 kHz (7/8 of the lower
               Nyquist frequency where 20 kHz does not fit) at -1 dBFS; "flat"
               is the largest difference between a tone's level out and in
    images     the strongest bin of the whole output band that is not the
               tone (images of upsampling, what a conversion down folds back,
               distortion), in dB relative to full scale, as a sine. Images
               that fall between two bins (conversions between the rate
               families) show up to 4 dB lower than they are; "noise" holds
               their whole power
    noise      everything but the tone in 20 Hz .. 20 kHz, in dB relative to
               full scale, the worst of the four tones
    stop       conversions down only: a tone between the new and the old
               Nyquist frequency, which must not come through; the strongest
               bin it leaves anywhere in the output
  "floor" is an ideal sine at the output rate through the same analysis: the
  least the measurement can see.
  ============================================================================= }

type
  TResTone = record
    LevelDb: Double;   // the tone out, relative to the tone in
    SpurDb: Double;    // the strongest other bin, dBFS as a sine
    SpurHz: Double;
    NoiseDb: Double;   // everything but the tone in 20 Hz .. 20 kHz, dBFS
  end;

const
  RES_N = 1 shl 18;                    // FFT points at the output rate
  RES_SKIP = 32768;                    // output frames left out at the start (the filters settle)
  RES_LEVEL = 0.89125093813374556;     // -1 dBFS
  RES_PASS_TONES: array[0..3] of Integer = (20, 1000, 10000, 20000);
  RES_PHASE_NAMES: array[0..2] of string = ('linear', 'intermediate', 'minimum');
  RES_OUT_RATES: array[0..8] of Integer = (44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600);

{ the bin of the output FFT nearest to AHz }
function ResBinOf(AHz: Double; AOutRate: Integer): Integer;
begin
  Result := Max(1, Round(AHz * RES_N / AOutRate));
end;

{ The tone of output bin ABin at input frame N: its frequency is
  ABin x AOutRate / RES_N, so its phase at the input rate is
  ABin x AOutRate x N / (RES_N x AInRate) - taken modulo that denominator in
  whole numbers, so the argument of Sin stays below 2 pi. }
function ResToneAt(ABin, AOutRate, AInRate: Integer; N: Int64): Double; inline;
var
  D, A: Int64;
begin
  D := Int64(RES_N) * AInRate;
  A := (Int64(ABin) * AOutRate) mod D;
  Result := RES_LEVEL * Sin(2 * Pi * ((A * N) mod D) / D);
end;

var
  ResCos, ResSin: array of Double;   // the factors of ResFft, for RES_N

{ An in-place radix-2 FFT whose factors are each computed directly
  (cos / sin of 2 pi k / N, the argument below 2 pi), not by a recurrence:
  its own error stays near the last bit of a Double, far below what is
  measured with it. }
procedure ResFft(var Re, Im: array of Double; N: Integer);
var
  I, J, K, M, Half, Step: Integer;
  T, Tr, Ti, Wr, Wi: Double;
begin
  if Length(ResCos) <> N div 2 then
  begin
    SetLength(ResCos, N div 2);
    SetLength(ResSin, N div 2);
    for K := 0 to N div 2 - 1 do
    begin
      ResCos[K] := Cos(2 * Pi * K / N);
      ResSin[K] := -Sin(2 * Pi * K / N);
    end;
  end;
  J := 0;
  for I := 0 to N - 2 do
  begin
    if I < J then
    begin
      T := Re[I]; Re[I] := Re[J]; Re[J] := T;
      T := Im[I]; Im[I] := Im[J]; Im[J] := T;
    end;
    M := N shr 1;
    while (M >= 1) and (J and M <> 0) do
    begin
      J := J xor M;
      M := M shr 1;
    end;
    J := J or M;
  end;
  M := 2;
  while M <= N do
  begin
    Half := M shr 1;
    Step := N div M;
    I := 0;
    while I < N do
    begin
      for K := 0 to Half - 1 do
      begin
        Wr := ResCos[K * Step];
        Wi := ResSin[K * Step];
        Tr := Wr * Re[I + K + Half] - Wi * Im[I + K + Half];
        Ti := Wr * Im[I + K + Half] + Wi * Re[I + K + Half];
        Re[I + K + Half] := Re[I + K] - Tr;
        Im[I + K + Half] := Im[I + K] - Ti;
        Re[I + K] := Re[I + K] + Tr;
        Im[I + K] := Im[I + K] + Ti;
      end;
      Inc(I, M);
    end;
    M := M shl 1;
  end;
end;

{ ARe: RES_N samples at ARate (overwritten); AToneBin: the bin the tone is
  on, 0 = none expected (the stop band test: every bin counts) }
function AnalyzeRes(var ARe, AIm: array of Double; ARate, AToneBin: Integer): TResTone;
var
  K, Hi, Lo: Integer;
  P, Ref, PNoise, Best: Double;
begin
  Result := Default(TResTone);
  for K := 0 to RES_N - 1 do AIm[K] := 0;
  ResFft(ARe, AIm, RES_N);
  { a sine of amplitude 1 on a bin: |X| = N / 2 }
  Ref := Sqr(RES_N / 2);
  PNoise := 0;
  Best := 0;
  Lo := Max(1, Ceil(20.0 * RES_N / ARate));
  Hi := RES_N div 2 - 1;
  for K := 1 to Hi do
  begin
    P := Sqr(ARe[K]) + Sqr(AIm[K]);
    if K = AToneBin then Continue;
    if (K >= Lo) and (K * ARate <= 20000.0 * RES_N) then PNoise := PNoise + P;
    if P > Best then
    begin
      Best := P;
      Result.SpurHz := K * ARate / RES_N;
    end;
  end;
  if AToneBin > 0 then
  begin
    P := Sqr(ARe[AToneBin]) + Sqr(AIm[AToneBin]);
    if P > 0 then Result.LevelDb := 10 * Log10(P / (Ref * Sqr(RES_LEVEL))) else Result.LevelDb := -999;
  end;
  if PNoise > 0 then Result.NoiseDb := 10 * Log10(PNoise / Ref) else Result.NoiseDb := -999;
  if Best > 0 then Result.SpurDb := 10 * Log10(Best / Ref) else Result.SpurDb := -999;
end;

{ the tone of output bin ABin through the resampler from AIn to AOut; RES_N
  frames of the left channel after RES_SKIP are analysed (AToneOut: the bin
  expected out, 0 = none) }
function ResMeasureTone(AIn, AOut, ABin: Integer; const AConfig: TResamplerConfig; AToneOut: Integer): TResTone;
const
  BLOCK = 4096;
var
  R: TAuStreamResampler;
  InBuf, OutBuf: array of Double;
  Re, Im: array of Double;
  Got, Need, I, InDone, OutDone, Fed: Integer;
  N: Int64;
  V: Double;
begin
  Need := RES_SKIP + RES_N;
  Re := nil;
  Im := nil;
  SetLength(Re, RES_N);
  SetLength(Im, RES_N);
  InBuf := nil;
  OutBuf := nil;
  SetLength(InBuf, BLOCK * 2);
  SetLength(OutBuf, BLOCK * 2);
  R := TAuStreamResampler.Create(AIn, AOut, 2, AConfig);
  try
    N := 0;
    Got := 0;
    while Got < Need do
    begin
      for I := 0 to BLOCK - 1 do
      begin
        V := ResToneAt(ABin, AOut, AIn, N + I);
        InBuf[2 * I] := V;
        InBuf[2 * I + 1] := V;
      end;
      Fed := 0;
      while Fed < BLOCK do
      begin
        R.Process(@InBuf[2 * Fed], BLOCK - Fed, InDone, @OutBuf[0], BLOCK, OutDone);
        Inc(Fed, InDone);
        for I := 0 to OutDone - 1 do
        begin
          if (Got >= RES_SKIP) and (Got < Need) then Re[Got - RES_SKIP] := OutBuf[2 * I];
          Inc(Got);
        end;
        if (InDone = 0) and (OutDone = 0) then Break;
      end;
      Inc(N, BLOCK);
    end;
  finally
    R.Free;
  end;
  Result := AnalyzeRes(Re, Im, AOut, AToneOut);
end;

procedure ResMeasure(const AWhich: string);
type
  TPair = record
    InRate, OutRate: Integer;
    Group: string;
  end;
const
  PAIRS: array[0..15] of TPair = (
    (InRate: 44100; OutRate: 88200; Group: 'up'),
    (InRate: 44100; OutRate: 176400; Group: 'up'),
    (InRate: 44100; OutRate: 352800; Group: 'up'),
    (InRate: 44100; OutRate: 705600; Group: 'up'),
    (InRate: 48000; OutRate: 96000; Group: 'up'),
    (InRate: 48000; OutRate: 384000; Group: 'up'),
    (InRate: 88200; OutRate: 176400; Group: 'up'),
    (InRate: 96000; OutRate: 192000; Group: 'up'),
    (InRate: 44100; OutRate: 48000; Group: 'cross'),
    (InRate: 48000; OutRate: 44100; Group: 'cross'),
    (InRate: 32000; OutRate: 44100; Group: 'cross'),
    (InRate: 88200; OutRate: 44100; Group: 'down'),
    (InRate: 96000; OutRate: 48000; Group: 'down'),
    (InRate: 96000; OutRate: 44100; Group: 'down'),
    (InRate: 176400; OutRate: 44100; Group: 'down'),
    (InRate: 192000; OutRate: 48000; Group: 'down'));
var
  Cfg: TResamplerConfig;
  P, Ph, Q, T, Bin, Phase0, Phase1, I: Integer;
  Qs: array of Integer;
  Res, Floor: TResTone;
  Flat, Spur, SpurHz, Noise, StopDb, Hz, Nyq: Double;
  Re, Im: array of Double;
  Line: string;
  Fs: TFormatSettings;

  function Rate(R: Integer): string;
  begin
    Result := FormatFloat('0.#', R / 1000, Fs);
  end;

begin
  Fs := DefaultFormatSettings;
  Fs.DecimalSeparator := '.';
  { the qualities: "q=0,2" or one (default: 32 and 24 bit) }
  Qs := nil;
  Line := Opt('q', '0,2');
  for I := 1 to Length(Line) do
    if Line[I] in ['0'..'4'] then
    begin
      SetLength(Qs, Length(Qs) + 1);
      Qs[High(Qs)] := Ord(Line[I]) - Ord('0');
    end;
  Phase0 := OptInt('phase', -1);
  if Phase0 < 0 then begin Phase0 := 0; Phase1 := 2; end else Phase1 := Phase0;

  { the analysis's own floor: an ideal sine on a bin at each output rate }
  Re := nil;
  Im := nil;
  SetLength(Re, RES_N);
  SetLength(Im, RES_N);
  for P := 0 to High(RES_OUT_RATES) do
  begin
    Bin := ResBinOf(1000, RES_OUT_RATES[P]);
    for I := 0 to RES_N - 1 do Re[I] := ResToneAt(Bin, RES_OUT_RATES[P], RES_OUT_RATES[P], I);
    Floor := AnalyzeRes(Re, Im, RES_OUT_RATES[P], Bin);
    WriteLn(Format('FLOOR rate=%s images_dbfs=%s noise_dbfs=%s level_db=%s',
      [Rate(RES_OUT_RATES[P]), FormatFloat('0.0', Floor.SpurDb, Fs), FormatFloat('0.0', Floor.NoiseDb, Fs),
       FormatFloat('0.000000', Floor.LevelDb, Fs)]));
  end;

  for Q in Qs do
    for Ph := Phase0 to Phase1 do
      for P := 0 to High(PAIRS) do
      begin
        if (AWhich <> '') and (AWhich <> 'all') and (AWhich <> PAIRS[P].Group) then Continue;
        Cfg := DefaultResamplerConfig;
        Cfg.Quality := Q;
        Cfg.UpsamplePhase := Ph;
        Cfg.DownsamplePhase := Ph;
        Cfg.Bandwidth := OptFloat('bw', VAL_DEF_BANDWIDTH_FLOAT);
        Cfg.AntiAlias := OptFloat('aa', 100);
        Flat := 0;
        Spur := -999;
        SpurHz := 0;
        Noise := -999;
        for T := 0 to High(RES_PASS_TONES) do
        begin
          { the top tone stays inside both rates' bands: 20 kHz where it fits,
            else 7/8 of the lower Nyquist frequency (14 kHz for 32 kHz) }
          Hz := RES_PASS_TONES[T];
          Nyq := Min(PAIRS[P].InRate, PAIRS[P].OutRate) / 2;
          if Hz > 0.91 * Nyq then Hz := 0.875 * Nyq;
          Bin := ResBinOf(Hz, PAIRS[P].OutRate);
          Res := ResMeasureTone(PAIRS[P].InRate, PAIRS[P].OutRate, Bin, Cfg, Bin);
          if Abs(Res.LevelDb) > Abs(Flat) then Flat := Res.LevelDb;
          if Res.SpurDb > Spur then begin Spur := Res.SpurDb; SpurHz := Res.SpurHz; end;
          if Res.NoiseDb > Noise then Noise := Res.NoiseDb;
        end;
        StopDb := -999;
        if PAIRS[P].OutRate < PAIRS[P].InRate then
        begin
          { halfway between the new and the old Nyquist frequency }
          Bin := ResBinOf((PAIRS[P].OutRate + PAIRS[P].InRate) / 4, PAIRS[P].OutRate);
          Res := ResMeasureTone(PAIRS[P].InRate, PAIRS[P].OutRate, Bin, Cfg, 0);
          StopDb := Res.SpurDb;
        end;
        Line := Format('RES q=%d phase=%s %s>%s group=%s flat_db=%s images_dbfs=%s images_hz=%d noise_dbfs=%s',
          [Q, RES_PHASE_NAMES[Ph], Rate(PAIRS[P].InRate), Rate(PAIRS[P].OutRate), PAIRS[P].Group,
           FormatFloat('0.000000', Flat, Fs), FormatFloat('0.0', Spur, Fs), Round(SpurHz),
           FormatFloat('0.0', Noise, Fs)]);
        if StopDb > -999 then Line := Line + ' stop_dbfs=' + FormatFloat('0.0', StopDb, Fs);
        WriteLn(Line);
        Flush(Output);
      end;
end;
