{%MainUnit AudioSim.lpr}
{ ==============================================================================
  AulumicNS tools - DsdMeasure.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  PCM to DSD, measured (AudioSim dsdmod): test signals at 352.8 kHz go
  through the converter of AuDsdModulator, and the 1-bit stream itself is
  analysed at its own rate - one long windowed FFT, so nothing a decimation
  filter would do stands between the modulator and the numbers.
  All levels are in dB relative to a PCM sine at full scale, which the
  converter puts at "level" of the full modulation (0.5 = 6 dB below it).
  =============================================================================}

{ the modified Bessel function of the first kind, order 0 (the Kaiser window) }
function BesselI0(X: Double): Double;
var
  T, S: Double;
  K: Integer;
begin
  S := 1;
  T := 1;
  for K := 1 to 200 do
  begin
    T := T * Sqr(X / (2 * K));
    S := S + T;
    if T < S * 1e-17 then Break;
  end;
  Result := S;
end;

type
  { what a stretch of a DSD stream holds }
  TDsdSpectrum = record
    ToneDb: Double;          // the test tone itself
    NoiseAudioDb: Double;    // 20 Hz .. 20 kHz without the tone and its harmonics
    HarmonicsDb: Double;     // the harmonics 2 .. inside 20 kHz
    Noise20to50Db: Double;
    Noise50to100Db: Double;
    SpurDb: Double;          // the strongest single line in 20 Hz .. 20 kHz, as a sine
    SpurHz: Double;
  end;

const
  DSDMOD_PCM_RATE = 352800;      // the PCM the converter is fed with
  KAISER_BETA = 30;              // side lobes below -200 dB: the ultrasonic noise stays out of the audio band
  LOBE_BINS = 28;                // half the width taken for a tone

{ ARe: N samples of the stream as +1 / -1 (overwritten); AIm: work space }
function AnalyzeDsd(var ARe, AIm: array of Double; N: Integer; ARate, ALevel, AToneHz: Double): TDsdSpectrum;
var
  I, K, H, Lo, Hi, ToneBin: Integer;
  W, SumW, SumW2, I0B, X, P, Ref, PTone, PNoise, PHarm, P1, P2, Best: Double;
  Skip: Boolean;

  function BinOf(AHz: Double): Integer;
  begin
    Result := Round(AHz * N / ARate);
  end;

  function InLobe(ABin, ACentre: Integer): Boolean;
  begin
    Result := Abs(ABin - ACentre) <= LOBE_BINS;
  end;

begin
  Result := Default(TDsdSpectrum);
  I0B := BesselI0(KAISER_BETA);
  SumW := 0;
  SumW2 := 0;
  for I := 0 to N - 1 do
  begin
    X := 2.0 * I / (N - 1) - 1.0;
    { (no Max(0, ..) here: with an integer in it the single precision one is
      taken, and the window's rounding becomes a noise floor of -135 dB) }
    X := 1.0 - X * X;
    if X < 0 then X := 0;
    W := BesselI0(KAISER_BETA * Sqrt(X)) / I0B;
    SumW := SumW + W;
    SumW2 := SumW2 + W * W;
    ARe[I] := ARe[I] * W;
    AIm[I] := 0;
  end;
  Fft(ARe, AIm, N);
  { the power in a band (one side counted twice), relative to a full-scale
    PCM sine }
  Ref := Sqr(ALevel) / 2 * N * SumW2 / 2;
  ToneBin := BinOf(AToneHz);
  PTone := 0;
  PNoise := 0;
  PHarm := 0;
  P1 := 0;
  P2 := 0;
  Best := 0;
  Lo := Max(1, BinOf(20));
  Hi := BinOf(100000);
  for K := Lo to Hi do
  begin
    P := Sqr(ARe[K]) + Sqr(AIm[K]);
    if K > BinOf(50000) then
    begin
      P2 := P2 + P;
      Continue;
    end;
    if K > BinOf(20000) then
    begin
      P1 := P1 + P;
      Continue;
    end;
    Skip := False;
    if AToneHz > 0 then
    begin
      if InLobe(K, ToneBin) then
      begin
        PTone := PTone + P;
        Skip := True;
      end
      else
        for H := 2 to Trunc(20000 / AToneHz) do
          if InLobe(K, ToneBin * H) then
          begin
            PHarm := PHarm + P;
            Skip := True;
            Break;
          end;
    end;
    if Skip then Continue;
    PNoise := PNoise + P;
    if P > Best then
    begin
      Best := P;
      Result.SpurHz := K * ARate / N;
    end;
  end;
  if PTone > 0 then Result.ToneDb := 10 * Log10(PTone / Ref) else Result.ToneDb := -999;
  if PNoise > 0 then Result.NoiseAudioDb := 10 * Log10(PNoise / Ref) else Result.NoiseAudioDb := -999;
  if PHarm > 0 then Result.HarmonicsDb := 10 * Log10(PHarm / Ref) else Result.HarmonicsDb := -999;
  if P1 > 0 then Result.Noise20to50Db := 10 * Log10(P1 / Ref) else Result.Noise20to50Db := -999;
  if P2 > 0 then Result.Noise50to100Db := 10 * Log10(P2 / Ref) else Result.Noise50to100Db := -999;
  { a line of this height as a sine: its amplitude is 2 |X| / sum(w) }
  if Best > 0 then Result.SpurDb := 20 * Log10(2 * Sqrt(Best) / SumW / ALevel) else Result.SpurDb := -999;
end;

{ AMultiple: 64, 128, 256 or 512 (the DSD rate over 44.1 kHz) }
procedure DsdModMeasure(AMultiple: Integer);
var
  Design: TDsdModDesign;
  Rate, Level, Band, Gain, Dither: Double;
  Order, Factor, N, Warm: Integer;
  Re, Im: array of Double;
  Pcm: array of Double;
  Bits: TBytes;
  FS: TFormatSettings;
  Mask: QWord;

  function F1(V: Double): string;
  begin
    Result := FormatFloat('0.0', V, FS);
  end;

  { a sine of AHz at ADb (PCM full scale = 0; AHz = 0: a constant) through
    the converter; ACount DSD samples after the warm-up into Re as +1 / -1.
    The modulator's resets and largest state come back. }
  procedure Run(AHz, ADb: Double; ACount: Integer; out AResets: Integer; out AMaxState: Double);
  var
    Conv: TPcmToDsd;
    PcmN, I, B, K: Integer;
    Amp, Step: Double;
  begin
    Conv := TPcmToDsd.Create(Design, Factor, Level);
    try
      Conv.Modulator.Dither := Dither;
      PcmN := (ACount + Warm) div Factor + 1;
      if Length(Pcm) < PcmN then SetLength(Pcm, PcmN);
      if ADb <= -900 then Amp := 0 else Amp := Power(10, ADb / 20);
      Step := 2 * Pi * AHz / DSDMOD_PCM_RATE;
      for I := 0 to PcmN - 1 do
        if AHz > 0 then Pcm[I] := Amp * Sin(Step * I) else Pcm[I] := Amp;
      if Length(Bits) < PcmN * (Factor div 8) then SetLength(Bits, PcmN * (Factor div 8));
      Conv.Process(@Pcm[0], PcmN, 1, @Bits[0], 1);
      K := 0;
      for I := Warm div 8 to Warm div 8 + ACount div 8 - 1 do
        for B := 0 to 7 do
        begin
          if (Bits[I] shr B) and 1 = 1 then Re[K] := 1 else Re[K] := -1;
          Inc(K);
        end;
      AResets := Conv.Modulator.Resets;
      AMaxState := Conv.Modulator.MaxState;
    finally
      Conv.Free;
    end;
  end;

  { two sines of AHz1 and AHz2, each at ADb, through the converter (as Run) }
  procedure RunTwin(AHz1, AHz2, ADb: Double; ACount: Integer; out AResets: Integer);
  var
    Conv: TPcmToDsd;
    PcmN, I, B, K: Integer;
    Amp: Double;
  begin
    Conv := TPcmToDsd.Create(Design, Factor, Level);
    try
      PcmN := (ACount + Warm) div Factor + 1;
      if Length(Pcm) < PcmN then SetLength(Pcm, PcmN);
      Amp := Power(10, ADb / 20);
      for I := 0 to PcmN - 1 do
        Pcm[I] := Amp * (Sin(2 * Pi * AHz1 * I / DSDMOD_PCM_RATE) + Sin(2 * Pi * AHz2 * I / DSDMOD_PCM_RATE));
      if Length(Bits) < PcmN * (Factor div 8) then SetLength(Bits, PcmN * (Factor div 8));
      Conv.Process(@Pcm[0], PcmN, 1, @Bits[0], 1);
      K := 0;
      for I := Warm div 8 to Warm div 8 + ACount div 8 - 1 do
        for B := 0 to 7 do
        begin
          if (Bits[I] shr B) and 1 = 1 then Re[K] := 1 else Re[K] := -1;
          Inc(K);
        end;
      AResets := Conv.Modulator.Resets;
    finally
      Conv.Free;
    end;
  end;

  { the highest level (dB, PCM full scale = 0) at which a sine of AHz (0: a
    constant) leaves the loop stable: no reset and no state far beyond the
    quiet ones }
  function HighestStable(AHz: Double): Double;
  var
    Db, Quiet, MaxS: Double;
    Res, ShortN: Integer;
  begin
    ShortN := N div 4;
    Run(AHz, -20, ShortN, Res, Quiet);
    Result := -20;
    Db := -12;
    while Db <= 6.0001 do
    begin
      { beyond the full modulation there is nothing to ask }
      if Level * Power(10, Db / 20) >= 0.999 then Break;
      Run(AHz, Db, ShortN, Res, MaxS);
      if (Res > 0) or (MaxS > Quiet * 1000) then Break;
      Result := Db;
      Db := Db + 0.5;
    end;
  end;

var
  S: TDsdSpectrum;
  Res, I: Integer;
  MaxS, Tone, Secs, Twin1: Double;
  T0: Int64;
  Stereo: TPcmToDsdStereo;
  BitsR: TBytes;
  PcmN: Integer;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  if (AMultiple <> 64) and (AMultiple <> 128) and (AMultiple <> 256) and (AMultiple <> 512) then
  begin
    WriteLn('RESULT mode=dsdmod error=the_rate_is_64_128_256_or_512');
    Exit;
  end;
  Mask := StrToQWordDef(Opt('affinity', '0'), 0);
  if Mask <> 0 then SetProcessAffinityMask(GetCurrentProcess, PtrUInt(Mask));
  Order := OptInt('order', 5);
  Gain := OptFloat('gain', 1.5);
  Band := OptFloat('band', 20000);
  Dither := OptFloat('dither', 0);
  Level := OptFloat('level', 0.5);
  Rate := 44100.0 * AMultiple;
  Factor := Round(Rate / DSDMOD_PCM_RATE);
  if not DesignDsdModulator(Order, Rate, Band, Gain, Design) then
  begin
    WriteLn('RESULT mode=dsdmod error=no_design order=', Order);
    Exit;
  end;
  { about three quarters of a second of the stream, a power of two }
  N := (1 shl 21) * (AMultiple div 64);
  Warm := 65536 * (AMultiple div 64);
  SetLength(Re, N);
  SetLength(Im, N);
  WriteLn(Format('PCM to DSD%d, order %d: shaping gain at most %.3f, zeros up to %.0f Hz, level %.2f, dither %.2f',
    [AMultiple, Order, Design.MaxGain, Band, Level, Dither], FS));
  Write('weights:');
  for I := 0 to Order - 1 do Write(' ', FloatToStrF(Design.A[I], ffExponent, 5, 2, FS));
  WriteLn;
  WriteLn(Format('design error %.1e; noise left at 1 kHz %.1f dB, at 20 kHz %.1f dB, at 100 kHz %.1f dB',
    [Design.Error, 20 * Log10(DsdModNoiseGain(Design, Rate, 1000)), 20 * Log10(DsdModNoiseGain(Design, Rate, 20000)),
     20 * Log10(DsdModNoiseGain(Design, Rate, 100000))], FS));
  { the tone on a bin, near 1 kHz }
  Tone := Round(1000 * N / Rate) * Rate / N;
  { the analyser's own floor: an ideal sine at the DSD rate in place of the
    stream. What it shows as noise is the least this measurement can see. }
  for I := 0 to N - 1 do Re[I] := Level * Sin(2 * Pi * Tone * I / Rate);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, Tone);
  WriteLn(Format('analyser floor:  tone %s  noise 20 Hz-20 kHz %s  20-50 kHz %s (an ideal sine)',
    [F1(S.ToneDb), F1(S.NoiseAudioDb), F1(S.Noise20to50Db)], FS));

  Run(Tone, 0, N, Res, MaxS);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, Tone);
  WriteLn(Format('1 kHz at 0 dB:   tone %s  noise 20 Hz-20 kHz %s  harmonics %s  20-50 kHz %s  50-100 kHz %s  resets %d  state %.3g',
    [F1(S.ToneDb), F1(S.NoiseAudioDb), F1(S.HarmonicsDb), F1(S.Noise20to50Db), F1(S.Noise50to100Db), Res, MaxS], FS));
  WriteLn('RESULT mode=dsdmod dsd=', AMultiple, ' order=', Order, ' gain=', F1(Design.MaxGain * 100),
    ' tone0=', F1(S.ToneDb), ' noise0=', F1(S.NoiseAudioDb), ' harm0=', F1(S.HarmonicsDb),
    ' n20_50=', F1(S.Noise20to50Db), ' n50_100=', F1(S.Noise50to100Db), ' resets0=', Res);

  Run(Tone, -60, N, Res, MaxS);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, Tone);
  WriteLn(Format('1 kHz at -60 dB: tone %s  noise 20 Hz-20 kHz %s  harmonics %s',
    [F1(S.ToneDb), F1(S.NoiseAudioDb), F1(S.HarmonicsDb)], FS));
  WriteLn('RESULT2 tone60=', F1(S.ToneDb), ' noise60=', F1(S.NoiseAudioDb));

  Run(0, -999, N, Res, MaxS);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, 0);
  WriteLn(Format('silence:         noise 20 Hz-20 kHz %s  strongest line %s at %.0f Hz  20-50 kHz %s',
    [F1(S.NoiseAudioDb), F1(S.SpurDb), S.SpurHz, F1(S.Noise20to50Db)], FS));
  WriteLn('RESULT3 noisesil=', F1(S.NoiseAudioDb), ' spur=', F1(S.SpurDb), ' spurhz=', Round(S.SpurHz));

  { a very small constant: where idle tones show }
  Run(0, -80, N, Res, MaxS);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, 0);
  WriteLn(Format('constant -80 dB: noise 20 Hz-20 kHz %s  strongest line %s at %.0f Hz',
    [F1(S.NoiseAudioDb), F1(S.SpurDb), S.SpurHz], FS));
  WriteLn('RESULT4 noisedc=', F1(S.NoiseAudioDb), ' spurdc=', F1(S.SpurDb));

  { two tones near the top of the band, together just below full scale: what
    a non-linear stage would put at their difference (1 kHz) and beside them
    (18 kHz). Both are whole multiples of the 1 kHz tone, so everything lies
    on a bin. }
  RunTwin(19 * Tone, 20 * Tone, -7, N, Res);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, Tone);
  Twin1 := S.ToneDb;
  RunTwin(19 * Tone, 20 * Tone, -7, N, Res);
  S := AnalyzeDsd(Re, Im, N, Rate, Level, 18 * Tone);
  WriteLn(Format('19 + 20 kHz at -7 dB each: at 1 kHz %s  at 18 kHz %s  resets %d (what is there besides the noise)',
    [F1(Twin1), F1(S.ToneDb), Res], FS));
  WriteLn('RESULT6 twin1k=', F1(Twin1), ' twin18k=', F1(S.ToneDb));

  WriteLn(Format('highest stable level: 1 kHz %s dB, 15 kHz %s dB, constant %s dB (PCM full scale = 0)',
    [F1(HighestStable(Tone)), F1(HighestStable(15000)), F1(HighestStable(0))], FS));

  { the speed: four seconds of stereo, both channels through one loop }
  Stereo := TPcmToDsdStereo.Create(Design, Factor, Level);
  try
    PcmN := DSDMOD_PCM_RATE;
    SetLength(Pcm, PcmN * 2);
    for I := 0 to PcmN - 1 do
    begin
      Pcm[2 * I] := 0.5 * Sin(2 * Pi * 997 * I / DSDMOD_PCM_RATE);
      Pcm[2 * I + 1] := 0.5 * Sin(2 * Pi * 1499 * I / DSDMOD_PCM_RATE);
    end;
    SetLength(Bits, PcmN * (Factor div 8));
    SetLength(BitsR, PcmN * (Factor div 8));
    T0 := NowUs;
    for I := 1 to 4 do Stereo.Process(@Pcm[0], PcmN, @Bits[0], @BitsR[0]);
    Secs := (NowUs - T0) / 1e6;
    WriteLn(Format('speed: %.1f x real time (stereo, one core, %s)',
      [4 / Secs, BoolToStr(Stereo.Vectorized, 'sse2', 'pascal')], FS));
    WriteLn('RESULT5 xrealtime=', F1(4 / Secs));
  finally
    Stereo.Free;
  end;
end;

{ AudioSim todsd <music file> --out=<file.dsf> [--dsd=64|128|256|512]
  [--order=5|7] [--gain=1.4] [--level=0.5] [--secs=0]: a PCM file
  through the engine's own chain to 352.8 kHz (the resampler
  with its settings), then through the converter into a DSF file. Prints the
  highest peak the converter was given (in dB, PCM full scale = 0: above 0
  after upsampling when the music is mastered to the limit), how often a
  modulator ran away, and the speed. }
procedure PcmToDsdFile(const AFile: string);
const
  BLOCK = 4096;               // bytes per channel and block (DSF)
var
  C: TPlayThreadConfig;
  Src: TAudioSource;
  Design: TDsdModDesign;
  Conv: TPcmToDsdStereo;
  Hash: QWord;
  FS: TFileStream;
  OutName: string;
  InRate, OutRate, Ch, Multiple, Order, Factor, Frames, N, I, K, Got, Fill, PerFrame: Integer;
  Level, Gain, Peak, V, Secs: Double;
  Limit, Done, BitsPerCh: Int64;
  Buf: TBytes;
  Pcm: array of Double;
  Dsd: array[0..1] of TBytes;       // what one read becomes
  Blk: array[0..1] of TBytes;       // the block being filled
  T0: Int64;
  Fmt: TFormatSettings;
  { --null=<seconds>: from there the left channel's output less its input }
  NullAt: Int64;
  NullN, NullK, J: Integer;
  NullE, NullIm: array of Double;
  NullPrev, NullCur, NullU, MusicPow: Double;
  NullS: TDsdSpectrum;

  procedure Tag(const S: AnsiString);
  begin
    FS.WriteBuffer(S[1], 4);
  end;

  procedure I32(V32: Integer);
  begin
    FS.WriteBuffer(V32, 4);
  end;

  procedure I64(V64: Int64);
  begin
    FS.WriteBuffer(V64, 8);
  end;

  procedure Header(ADataBytes, ASamples: Int64);
  begin
    FS.Position := 0;
    Tag('DSD '); I64(28); I64(28 + 52 + 12 + ADataBytes); I64(0);
    Tag('fmt '); I64(52); I32(1); I32(0); I32(2); I32(2); I32(44100 * Multiple); I32(1);
    I64(ASamples); I32(BLOCK); I32(0);
    Tag('data'); I64(12 + ADataBytes);
  end;

  procedure FlushBlocks;
  begin
    FS.WriteBuffer(Blk[0][0], BLOCK);
    FS.WriteBuffer(Blk[1][0], BLOCK);
    Fill := 0;
  end;

begin
  Fmt := DefaultFormatSettings;
  Fmt.DecimalSeparator := '.';
  OutName := Opt('out', '');
  Multiple := OptInt('dsd', 256);
  Order := OptInt('order', 7);
  Gain := OptFloat('gain', 1.4);
  Level := OptFloat('level', 0.5);
  if (OutName = '') or ((Multiple <> 64) and (Multiple <> 128) and (Multiple <> 256) and (Multiple <> 512)) then
  begin
    WriteLn('RESULT mode=todsd error=needs_out_and_dsd_64_128_256_or_512');
    Exit;
  end;
  if not DesignDsdModulator(Order, 44100.0 * Multiple, OptFloat('band', 20000), Gain, Design) then
  begin
    WriteLn('RESULT mode=todsd error=no_design');
    Exit;
  end;
  C := BuildConfig(AFile);
  C.ResamplePCM := True;
  { every rate ends at the converter's PCM rate: the 44.1 kHz family by a
    whole factor, the 48 kHz family by a fraction (48 kHz: 147 : 20) }
  for I := 0 to High(C.RateMaps) do C.RateMaps[I].OutRate := DSDMOD_PCM_RATE;
  Src := CreateSourceFor(C, C.DsdGainDB, nil, AFile, InRate, OutRate);
  if Src = nil then
  begin
    WriteLn('RESULT mode=todsd error=unsupported');
    Exit;
  end;
  Conv := nil;
  FS := nil;
  Hash := QWord($CBF29CE484222325);
  try
    Src.SetTargetBitDepth(32);
    if Src.GetBitsPerSample <> 32 then Src := TBitDepthConverterSource.Create(Src, 32);
    Ch := Src.GetChannels;
    OutRate := Src.GetSampleRate;
    if (OutRate <> DSDMOD_PCM_RATE) or (Ch < 1) or (Ch > 2) then
    begin
      WriteLn('RESULT mode=todsd error=the_chain_must_end_at_352800_Hz_mono_or_stereo rate=', OutRate, ' ch=', Ch);
      Exit;
    end;
    Factor := 44100 * Multiple div DSDMOD_PCM_RATE;
    PerFrame := Factor div 8;
    Conv := TPcmToDsdStereo.Create(Design, Factor, Level);
    Frames := DSDMOD_PCM_RATE div 10;
    SetLength(Buf, Frames * Ch * 4);
    SetLength(Pcm, Frames * 2);
    SetLength(Dsd[0], Frames * PerFrame);
    SetLength(Dsd[1], Frames * PerFrame);
    SetLength(Blk[0], BLOCK);
    SetLength(Blk[1], BLOCK);
    Secs := OptFloat('secs', 0);
    if Secs > 0 then Limit := Round(Secs * DSDMOD_PCM_RATE) else Limit := High(Int64);
    NullN := 0;
    NullK := 0;
    NullAt := High(Int64);
    NullPrev := 0;
    MusicPow := 0;
    if OptFloat('null', -1) >= 0 then
    begin
      NullAt := Round(OptFloat('null', 0) * DSDMOD_PCM_RATE);
      NullN := (1 shl 21) * (Multiple div 64);
      SetLength(NullE, NullN);
      SetLength(NullIm, NullN);
    end;
    FS := TFileStream.Create(OutName, fmCreate);
    Header(0, 0);
    Done := 0;
    Fill := 0;
    Peak := 0;
    T0 := NowUs;
    while Done < Limit do
    begin
      Got := Src.ReadData(@Buf[0], Length(Buf));
      if Got <= 0 then Break;
      N := Got div (Ch * 4);
      if Done + N > Limit then N := Integer(Limit - Done);
      for I := 0 to N - 1 do
        for K := 0 to 1 do
        begin
          if K < Ch then V := PLongInt(@Buf[(I * Ch + K) * 4])^ / 2147483648.0
          else V := Pcm[I * 2];
          Pcm[I * 2 + K] := V;
          if Abs(V) > Peak then Peak := Abs(V);
        end;
      Conv.Process(@Pcm[0], N, @Dsd[0][0], @Dsd[1][0]);
      { the null test: what the modulator was given (the straight line from
        frame to frame, as the converter draws it) taken off what it put out }
      if NullN > 0 then
        for I := 0 to N - 1 do
        begin
          NullCur := Pcm[I * 2] * Level;
          if (Done + I >= NullAt) and (NullK < NullN) then
            for J := 1 to Factor do
            begin
              if NullK >= NullN then Break;
              NullU := NullPrev + (NullCur - NullPrev) * J / Factor;
              if (Dsd[0][I * PerFrame + (J - 1) div 8] shr ((J - 1) and 7)) and 1 = 1 then NullE[NullK] := 1 - NullU
              else NullE[NullK] := -1 - NullU;
              MusicPow := MusicPow + NullU * NullU;
              Inc(NullK);
            end;
          NullPrev := NullCur;
        end;
      for I := 0 to N * PerFrame - 1 do
      begin
        {$push}{$R-}{$Q-}
        Hash := ((Hash xor Dsd[0][I]) * QWord($100000001B3) xor Dsd[1][I]) * QWord($100000001B3);
        {$pop}
        Blk[0][Fill] := Dsd[0][I];
        Blk[1][Fill] := Dsd[1][I];
        Inc(Fill);
        if Fill = BLOCK then FlushBlocks;
      end;
      Inc(Done, N);
    end;
    BitsPerCh := Done * Factor;
    if Fill > 0 then
    begin
      { the rest of the last block: the DSD idle pattern }
      for I := Fill to BLOCK - 1 do
      begin
        Blk[0][I] := $69;
        Blk[1][I] := $69;
      end;
      FlushBlocks;
    end;
    Header(FS.Size - (28 + 52 + 12), BitsPerCh);
    if (NullN > 0) and (NullK = NullN) then
    begin
      NullS := AnalyzeDsd(NullE, NullIm, NullN, 44100.0 * Multiple, Level, 0);
      WriteLn(Format('null test, left channel, %.2f s from %.1f s: output less input in 20 Hz-20 kHz %.1f dB, ' +
        'the music there %.1f dB (PCM full scale = 0)',
        [NullN / (44100.0 * Multiple), OptFloat('null', 0), NullS.NoiseAudioDb,
         10 * Log10(Max(MusicPow / NullN, 1e-30) / (Sqr(Level) / 2))], Fmt));
    end
    else if NullN > 0 then
      WriteLn('null test: the file ended before the stretch was full');
    Secs := (NowUs - T0) / 1e6;
    if Peak > 0 then V := 20 * Log10(Peak) else V := -999;
    WriteLn(Format('RESULT mode=todsd dsd=%d order=%d gain=%.2f level=%.2f seconds=%.1f peak_db=%.2f resets_l=%d resets_r=%d ' +
      'xrealtime=%.1f mb=%.0f simd=%s hash=%s',
      [Multiple, Order, Design.MaxGain, Level, Done / DSDMOD_PCM_RATE, V, Conv.Resets[0],
       Conv.Resets[1], (Done / DSDMOD_PCM_RATE) / Max(Secs, 1e-6), FS.Size / 1048576.0,
       BoolToStr(Conv.Vectorized, 'sse2', 'pascal'), IntToHex(Hash, 16)], Fmt));
  finally
    FS.Free;
    Conv.Free;
    Src.Free;
  end;
end;

{ AudioSim dsdtones <folder>: sine files for todsd - 997 Hz at -1 dB, 24 bit,
  20 s, at 44.1, 48, 88.2, 96, 176.4 and 192 kHz }
procedure MakeDsdTones(const ADir: string);
const
  RATES: array[0..5] of Integer = (44100, 48000, 88200, 96000, 176400, 192000);
var
  D: string;
  I: Integer;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  ForceDirectories(D);
  for I := 0 to High(RATES) do
    WriteToneWav(D + Format('sine997_24_%d.wav', [RATES[I]]), RATES[I], 24, 997, -1, 20);
  WriteLn('RESULT mode=dsdtones dir=', D);
end;

{ AudioSim dsdfile <file.dsf> [--tone=997] [--level=0.5] [--channel=0]: the
  stream of a DSF file, analysed as dsdmod does it - a stretch from the
  middle of the file. With --tone the tone and its harmonics are taken out
  of the noise; "strongest line" is then what else stands out (what a
  resampler in front of the modulator may have left). }
procedure AnalyzeDsfFile(const AFile: string);
const
  BLOCK = 4096;
var
  FS: TFileStream;
  Hdr: array[0..91] of Byte;
  Rate, Channels, Channel, Multiple, N, I, B, K: Integer;
  SampleCount, DataStart, FirstBlock, BlocksNeeded, TotalBlocks: Int64;
  Raw: TBytes;
  Re, Im: array of Double;
  S: TDsdSpectrum;
  Level, Tone: Double;
  Fmt: TFormatSettings;

  function F1(V: Double): string;
  begin
    Result := FormatFloat('0.0', V, Fmt);
  end;

begin
  Fmt := DefaultFormatSettings;
  Fmt.DecimalSeparator := '.';
  Level := OptFloat('level', 0.5);
  Tone := OptFloat('tone', 0);
  Channel := OptInt('channel', 0);
  FS := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
  try
    if (FS.Read(Hdr[0], 92) <> 92) or (Hdr[0] <> Ord('D')) or (Hdr[1] <> Ord('S')) or (Hdr[2] <> Ord('D')) then
    begin
      WriteLn('RESULT mode=dsdfile error=not_a_dsf_file');
      Exit;
    end;
    { the fmt chunk begins at 28: channels at 52, the rate at 56, the samples
      per channel at 64; the data chunk's bytes begin at 92 }
    Channels := PLongInt(@Hdr[52])^;
    Rate := PLongInt(@Hdr[56])^;
    SampleCount := PInt64(@Hdr[64])^;
    DataStart := 92;
    Multiple := Rate div 44100;
    if (Channels < 1) or (Channel >= Channels) or (Multiple < 64) then
    begin
      WriteLn('RESULT mode=dsdfile error=unexpected_format rate=', Rate, ' channels=', Channels);
      Exit;
    end;
    N := (1 shl 21) * (Multiple div 64);
    BlocksNeeded := (N div 8 + BLOCK - 1) div BLOCK;
    TotalBlocks := SampleCount div 8 div BLOCK;
    if TotalBlocks < BlocksNeeded + 2 then
    begin
      WriteLn('RESULT mode=dsdfile error=the_file_is_too_short');
      Exit;
    end;
    FirstBlock := (TotalBlocks - BlocksNeeded) div 2;
    SetLength(Raw, BlocksNeeded * BLOCK);
    for I := 0 to BlocksNeeded - 1 do
    begin
      FS.Position := DataStart + ((FirstBlock + I) * Channels + Channel) * BLOCK;
      FS.ReadBuffer(Raw[I * BLOCK], BLOCK);
    end;
  finally
    FS.Free;
  end;
  SetLength(Re, N);
  SetLength(Im, N);
  K := 0;
  for I := 0 to N div 8 - 1 do
    for B := 0 to 7 do
    begin
      if (Raw[I] shr B) and 1 = 1 then Re[K] := 1 else Re[K] := -1;
      Inc(K);
    end;
  S := AnalyzeDsd(Re, Im, N, Rate, Level, Tone);
  WriteLn(Format('DSD%d: tone %s  noise 20 Hz-20 kHz %s  harmonics %s  strongest other line %s at %.0f Hz  20-50 kHz %s  50-100 kHz %s',
    [Multiple, F1(S.ToneDb), F1(S.NoiseAudioDb), F1(S.HarmonicsDb), F1(S.SpurDb), S.SpurHz, F1(S.Noise20to50Db),
     F1(S.Noise50to100Db)], Fmt));
  WriteLn('RESULT mode=dsdfile dsd=', Multiple, ' tone=', F1(S.ToneDb), ' noise=', F1(S.NoiseAudioDb), ' harm=', F1(S.HarmonicsDb),
    ' spur=', F1(S.SpurDb), ' spurhz=', Round(S.SpurHz), ' n20_50=', F1(S.Noise20to50Db), ' n50_100=', F1(S.Noise50to100Db));
end;
