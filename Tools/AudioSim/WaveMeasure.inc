{%MainUnit AudioSim.lpr}
{ ==============================================================================
  AulumicNS tools - WaveMeasure.inc
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What a waveform of a track costs (AudioSim wave <file>): the loudness shape
  of a file as a row of columns (cols=400), each with its peak and its RMS
  level, worked out in up to four ways and timed:

    full          every sample of the file through the engine's chain (no
                  resampler; a DSD file converted to PCM): the reference
    sparse        a seek to the start of every column and only a part of the
                  column read (slice=0.1 of its length, at least minframes=4096)
    bits          DSD only: no conversion; the ones of every window of DSD
                  bits counted (dsdwin=256 bits at DSD64, in proportion at the
                  higher rates), which is the signal through a plain averaging
                  filter
    bits-sparse   the same with a seek per column

  Each way but the first is compared with "full", column by column, in dB:
  offset (the mean difference: a constant one does not change the shape),
  spread (the standard deviation around it) and maxdev (the largest), over
  the columns the reference has above -60 dB. floor_db is the quietest column
  of that way (what its own noise leaves of a silent passage).

  The times include opening the file; a file read for the first time also
  includes the disk, so run a file twice to tell the two apart.
  ============================================================================}

type
  TWaveCols = record
    Peak, Rms: array of Double;   // linear, 1 = full scale
    Sum: array of Double;
    Cnt: array of Int64;
    Us: Int64;
    Ok: Boolean;
  end;

procedure WaveInit(out W: TWaveCols; ACols: Integer);
begin
  W := Default(TWaveCols);
  SetLength(W.Peak, ACols);
  SetLength(W.Rms, ACols);
  SetLength(W.Sum, ACols);
  SetLength(W.Cnt, ACols);
end;

procedure WaveDone(var W: TWaveCols);
var
  I: Integer;
begin
  for I := 0 to High(W.Rms) do
    if W.Cnt[I] > 0 then W.Rms[I] := Sqrt(W.Sum[I] / W.Cnt[I]) else W.Rms[I] := 0;
  W.Ok := True;
end;

{ ASamples 32-bit samples of one column }
procedure WaveAdd32(var W: TWaveCols; ACol: Integer; P: PLongInt; ASamples: Integer);
const
  SCALE = 1.0 / 2147483648.0;
var
  I: Integer;
  V, Pk, S: Double;
begin
  Pk := W.Peak[ACol];
  S := 0;
  for I := 0 to ASamples - 1 do
  begin
    V := P[I] * SCALE;
    S := S + V * V;
    V := Abs(V);
    if V > Pk then Pk := V;
  end;
  W.Peak[ACol] := Pk;
  W.Sum[ACol] := W.Sum[ACol] + S;
  Inc(W.Cnt[ACol], ASamples);
end;

function WaveSource(const AFile: string; out ATotal: Int64): TAudioSource;
var
  C: TPlayThreadConfig;
  InRate, OutRate: Integer;
begin
  C := BuildConfig(AFile);
  C.UseDoP := False;
  C.ResamplePCM := False;
  C.PcmToDsd44 := 0;
  C.PcmToDsd48 := 0;
  Result := CreateSourceFor(C, 0, nil, AFile, InRate, OutRate);
  ATotal := 0;
  if Result = nil then Exit;
  Result.SetTargetBitDepth(32);
  if Result.GetBitsPerSample <> 32 then Result := TBitDepthConverterSource.Create(Result, 32);
  ATotal := Round(Result.GetDuration * Result.GetSampleRate);
end;

{ every sample (ASlice >= 1) or a part of every column behind a seek }
procedure WavePcm(const AFile: string; ACols: Integer; ASlice: Double; AMinFrames: Integer;
  out W: TWaveCols);
const
  CHUNK = 16384;
var
  Src: TAudioSource;
  Total, Pos, Edge, PerCol, Need, Got: Int64;
  Ch, N, Frames, Col, Take, Off: Integer;
  Buf: TBytes;
  T: Int64;
begin
  WaveInit(W, ACols);
  T := NowUs;
  Src := WaveSource(AFile, Total);
  if (Src = nil) or (Total <= 0) then
  begin
    Src.Free;
    Exit;
  end;
  try
    Ch := Src.GetChannels;
    SetLength(Buf, CHUNK * Ch * 4);
    if ASlice >= 1 then
    begin
      Pos := 0;
      repeat
        N := Src.ReadData(@Buf[0], Length(Buf));
        if N <= 0 then Break;
        Frames := N div (Ch * 4);
        Off := 0;
        while Frames > 0 do
        begin
          Col := Integer(Pos * ACols div Total);
          if Col >= ACols then Col := ACols - 1;
          Edge := (Int64(Col + 1) * Total + ACols - 1) div ACols;   // first frame of the next column
          if (Col = ACols - 1) or (Edge - Pos > Frames) then Take := Frames
          else Take := Integer(Edge - Pos);
          if Take <= 0 then Take := 1;
          WaveAdd32(W, Col, PLongInt(@Buf[Off * Ch * 4]), Take * Ch);
          Inc(Off, Take);
          Inc(Pos, Take);
          Dec(Frames, Take);
        end;
      until False;
    end
    else
    begin
      PerCol := Total div ACols;
      Need := Round(PerCol * ASlice);
      if Need < AMinFrames then Need := AMinFrames;
      if Need > PerCol then Need := PerCol;
      if Need < 1 then Need := 1;
      for Col := 0 to ACols - 1 do
      begin
        Src.Seek(Col / ACols);
        Got := 0;
        while Got < Need do
        begin
          Take := CHUNK;
          if Need - Got < Take then Take := Integer(Need - Got);
          N := Src.ReadData(@Buf[0], Take * Ch * 4);
          if N <= 0 then Break;
          WaveAdd32(W, Col, PLongInt(@Buf[0]), N div 4);
          Inc(Got, N div (Ch * 4));
        end;
      end;
    end;
    WaveDone(W);
  finally
    Src.Free;
  end;
  W.Us := NowUs - T;
end;

{ DSD without a conversion: the ones of every window of AWinBits bits }
procedure WaveDsdBits(const AFile: string; ACols: Integer; ASlice: Double; AWinBits: Integer;
  out W: TWaveCols);
const
  CHUNK_WINDOWS = 512;
var
  R: TDsfReader;
  Ones: array[0..255] of Byte;
  Total, Pos, PerCol, Need, Got: Int64;
  Ch, WB, I, C, K, N, Col, Wins, Take: Integer;
  Buf: TBytes;
  P: PByte;
  Cnt: Integer;
  V, S: Double;
  T: Int64;

  procedure AddWindows(ACol, AWins: Integer);
  var
    Wi, Ci, Bi: Integer;
  begin
    for Wi := 0 to AWins - 1 do
      for Ci := 0 to Ch - 1 do
      begin
        P := @Buf[(Wi * WB) * Ch + Ci];
        Cnt := 0;
        for Bi := 0 to WB - 1 do
        begin
          Inc(Cnt, Ones[P^]);
          Inc(P, Ch);
        end;
        V := (2.0 * Cnt - AWinBits) / AWinBits;
        S := V * V;
        V := Abs(V);
        if V > W.Peak[ACol] then W.Peak[ACol] := V;
        W.Sum[ACol] := W.Sum[ACol] + S;
        Inc(W.Cnt[ACol]);
      end;
  end;

begin
  WaveInit(W, ACols);
  for I := 0 to 255 do
  begin
    K := 0;
    for C := 0 to 7 do
      if (I shr C) and 1 = 1 then Inc(K);
    Ones[I] := K;
  end;
  T := NowUs;
  R := TDsfReader.Create(AFile);
  try
    Ch := R.FileChannels;
    WB := AWinBits div 8;
    Total := R.DataSize div 2;        // bytes of one channel
    if (Ch < 1) or (WB < 1) or (Total < WB) then Exit;
    SetLength(Buf, CHUNK_WINDOWS * WB * Ch);
    if ASlice >= 1 then
    begin
      Pos := 0;
      repeat
        N := R.ReadRaw(@Buf[0], CHUNK_WINDOWS * WB);
        Wins := N div WB;
        if Wins <= 0 then Break;
        { a chunk goes to the column its start lies in: 512 windows are a
          small part of a column }
        Col := Integer(Pos * ACols div Total);
        if Col >= ACols then Col := ACols - 1;
        AddWindows(Col, Wins);
        Inc(Pos, N);
      until N < CHUNK_WINDOWS * WB;
    end
    else
    begin
      PerCol := Total div ACols;
      Need := Round(PerCol * ASlice) div WB * WB;
      if Need < Int64(WB) * 64 then Need := Int64(WB) * 64;
      if Need > PerCol then Need := PerCol div WB * WB;
      for Col := 0 to ACols - 1 do
      begin
        R.Seek(Col / ACols);
        Got := 0;
        while Got < Need do
        begin
          Take := CHUNK_WINDOWS * WB;
          if Need - Got < Take then Take := Integer(Need - Got);
          N := R.ReadRaw(@Buf[0], Take);
          Wins := N div WB;
          if Wins <= 0 then Break;
          AddWindows(Col, Wins);
          Inc(Got, N);
        end;
      end;
    end;
    WaveDone(W);
  finally
    R.Free;
  end;
  W.Us := NowUs - T;
end;

function WaveDb(V: Double): Double;
begin
  if V < 1e-5 then V := 1e-5;
  Result := 20 * Log10(V);
end;

procedure WaveReport(const AName: string; const W, Ref: TWaveCols; ASecs: Double);
var
  I, N: Integer;
  D, MeanR, MeanP, SdR, SdP, MaxR, MaxP, Floor: Double;
  FS: TFormatSettings;
  Line: string;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  if not W.Ok then
  begin
    WriteLn('WAVE method=', AName, ' error=not_read');
    Exit;
  end;
  Floor := 0;
  for I := 0 to High(W.Rms) do
    if (I = 0) or (WaveDb(W.Rms[I]) < Floor) then Floor := WaveDb(W.Rms[I]);
  Line := 'WAVE method=' + AName + ' ms=' + FormatFloat('0.0', W.Us / 1000, FS);
  if W.Us > 0 then Line := Line + ' x_realtime=' + FormatFloat('0', ASecs * 1e6 / W.Us, FS);
  Line := Line + ' floor_db=' + FormatFloat('0.0', Floor, FS);
  if Ref.Ok and (@W <> @Ref) then
  begin
    N := 0; MeanR := 0; MeanP := 0;
    for I := 0 to High(W.Rms) do
      if WaveDb(Ref.Rms[I]) > -60 then
      begin
        MeanR := MeanR + WaveDb(W.Rms[I]) - WaveDb(Ref.Rms[I]);
        MeanP := MeanP + WaveDb(W.Peak[I]) - WaveDb(Ref.Peak[I]);
        Inc(N);
      end;
    if N > 0 then
    begin
      MeanR := MeanR / N; MeanP := MeanP / N;
      SdR := 0; SdP := 0; MaxR := 0; MaxP := 0;
      for I := 0 to High(W.Rms) do
        if WaveDb(Ref.Rms[I]) > -60 then
        begin
          D := WaveDb(W.Rms[I]) - WaveDb(Ref.Rms[I]) - MeanR;
          SdR := SdR + D * D;
          if Abs(D) > MaxR then MaxR := Abs(D);
          D := WaveDb(W.Peak[I]) - WaveDb(Ref.Peak[I]) - MeanP;
          SdP := SdP + D * D;
          if Abs(D) > MaxP then MaxP := Abs(D);
        end;
      Line := Line + ' cols=' + IntToStr(N)
        + ' rms_offset_db=' + FormatFloat('0.00', MeanR, FS)
        + ' rms_spread_db=' + FormatFloat('0.00', Sqrt(SdR / N), FS)
        + ' rms_maxdev_db=' + FormatFloat('0.00', MaxR, FS)
        + ' peak_offset_db=' + FormatFloat('0.00', MeanP, FS)
        + ' peak_spread_db=' + FormatFloat('0.00', Sqrt(SdP / N), FS)
        + ' peak_maxdev_db=' + FormatFloat('0.00', MaxP, FS);
    end;
  end;
  WriteLn(Line);
end;

{ The program's own reader (AuWaveform) on its background thread: the time
  until every column is ready, and its columns as a TWaveCols }
procedure WaveByUnit(const AFile: string; ACols: Integer; out W: TWaveCols);
var
  Th: TWaveformThread;
  T: Int64;
  I: Integer;
begin
  WaveInit(W, ACols);
  T := NowUs;
  Th := TWaveformThread.Create(AFile, ACols);
  try
    Th.WaitFor;
    W.Us := NowUs - T;
    for I := 0 to ACols - 1 do
    begin
      W.Peak[I] := Th.Wave.Peak(I);
      W.Rms[I] := Th.Wave.Rms(I);
    end;
    W.Ok := Th.Wave.State = wsDone;
  finally
    Th.Free;
  end;
end;

procedure WaveMeasure(const AFile: string);
var
  ByUnit: TWaveCols;
  Cols, MinFrames, WinBits, Mult: Integer;
  Slice, Secs: Double;
  Full, Sparse, Bits, BitsSparse: TWaveCols;
  Src: TAudioSource;
  Total: Int64;
  R: TDsfReader;
  FS: TFormatSettings;
begin
  FS := DefaultFormatSettings;
  FS.DecimalSeparator := '.';
  Cols := OptInt('cols', 400);
  Slice := OptFloat('slice', 0.1);
  MinFrames := OptInt('minframes', 4096);
  Src := WaveSource(AFile, Total);
  if Src = nil then
  begin
    WriteLn('WAVE error=unsupported');
    Exit;
  end;
  Secs := Src.GetDuration;
  WriteLn('WAVE file=', StringReplace(ExtractFileName(AFile), ' ', '_', [rfReplaceAll]),
    ' rate=', Src.GetSampleRate, ' ch=', Src.GetChannels,
    ' secs=', FormatFloat('0.0', Secs, FS), ' cols=', Cols,
    ' slice=', FormatFloat('0.00', Slice, FS));
  Src.Free;
  if OptInt('full', 1) = 1 then
  begin
    WavePcm(AFile, Cols, 1, MinFrames, Full);
    WaveReport('full', Full, Full, Secs);
  end
  else
    Full := Default(TWaveCols);
  if OptInt('sparse', 1) = 1 then
  begin
    WavePcm(AFile, Cols, Slice, MinFrames, Sparse);
    WaveReport('sparse', Sparse, Full, Secs);
  end;
  { unit=1: the program's own reader on its background thread, against 'full'
    (for DSD it counts bits: compare with 'bits') }
  if OptInt('unit', 0) = 1 then
  begin
    WaveByUnit(AFile, Cols, ByUnit);
    WaveReport('unit', ByUnit, Full, Secs);
  end;
  if IsDsd(AFile) then
  begin
    R := TDsfReader.Create(AFile);
    Mult := Integer(Int64(R.GetSampleRate) * 16 div 2822400);
    R.Free;
    if Mult < 1 then Mult := 1;
    WinBits := OptInt('dsdwin', 256) * Mult;
    WriteLn('WAVE dsd_multiple=', Mult * 64, ' window_bits=', WinBits);
    WaveDsdBits(AFile, Cols, 1, WinBits, Bits);
    WaveReport('bits', Bits, Full, Secs);
    WaveDsdBits(AFile, Cols, Slice, WinBits, BitsSparse);
    WaveReport('bits-sparse', BitsSparse, Full, Secs);
  end;
end;
