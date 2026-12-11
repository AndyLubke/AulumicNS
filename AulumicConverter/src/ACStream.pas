unit ACStream;

{ ==============================================================================
  Aulumic Converter - ACStream
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What makes several tracks one stream, and what watches its level.

  TJoinedSource hands out the samples of its sources one after another, as if
  they were one file: a resampler behind it never sees where one track ends
  and the next begins. It knows the frame each track ended at, so that the
  stream can be cut there again, and it can add silence after the last track:
  a resampler holds back its last outputs for a track that may follow, and
  the silence brings them out.

  ResamplerDelay says how many frames late the resampler hands out its sound
  (its filters are causal unless their phase is linear): a file is made
  without that delay, so the music starts and ends where it did.

  TLevel applies a gain to samples on their way to the file, notes the highest
  level it saw and counts the samples that did not fit. It is the gain stage
  of a resampler (Hook) or works on 32-bit samples (TLevelSource).
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, ALAudioTypes, ALReaders;

type
  { TLevel }

  TLevel = class
  private
    FGain: Double;
    FLimit: Double;
    FUnlimited: Boolean;
    FPeak: Double;
    FClipped: Int64;
    FSeed: Cardinal;
    function Dither: Double; inline;
  public
    constructor Create(AGain: Double);
    { AUnlimited: the reader takes what lies above full scale (up to ALimit,
      1 = full scale), so nothing is cut off here; samples above ALimit are
      counted. Else samples are held at full scale and those are counted. }
    procedure SetTarget(AUnlimited: Boolean; ALimit: Double);
    { The gain stage of a resampler: samples of -1 .. +1 in, samples on the
      scale of OutBits out; rounded to fewer than 32 bits with dither }
    procedure Hook(Buffer: PDouble; FrameCount, Channels, OutBits: Integer; out OutClipped: Boolean);
    procedure Ints32(ABuf: PInteger; ACount: Integer);
    property Gain: Double read FGain;
    { the highest level after the gain, 1 = full scale }
    property Peak: Double read FPeak;
    property Limit: Double read FLimit;
    property ClippedSamples: Int64 read FClipped;
  end;

  { TLevelSource: 32-bit samples through a TLevel }

  TLevelSource = class(TAudioSource)
  private
    FBase: TAudioSource;
    FLevel: TLevel;
  public
    { takes ABase over (32 bit); ALevel stays the caller's }
    constructor Create(ABase: TAudioSource; ALevel: TLevel);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; override;
    procedure Seek(Percent: double); override;
    function CheckClipping: boolean; override;
  end;

  { TJoinedSource }

  TJoinedSource = class(TAudioSource)
  private
    FItems: array of TAudioSource;
    FEnds: array of Int64;
    FCount: Integer;
    FCur: Integer;
    FFrameBytes: Integer;
    FFramesIn: Int64;          // frames taken from the sources
    FEstimate: Double;         // frames of all sources, as they say
    FTailLeft: Int64;
    FAhead: array of Byte;     // read from the sources, not handed out yet
    FAheadPos, FAheadLen: Integer;
    FEnded: Boolean;
    procedure Fill;
  public
    destructor Destroy; override;
    { takes ASource over (also when it does not fit: it is freed and an
      exception raised). Every source has the format of the first. }
    procedure Add(ASource: TAudioSource);
    { the frame of the stream track AIndex ended at; -1 while that is not
      known. It is known when the last frame of the track has been handed
      out. }
    function EndOf(AIndex: Integer): Int64;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; override;
    procedure Seek(Percent: double); override;
    function CheckClipping: boolean; override;
    procedure SetDSDGain(GainDB: double); override;
    { frames of silence after the last source }
    property TailFrames: Int64 read FTailLeft write FTailLeft;
    property Count: Integer read FCount;
  end;

{ The frames (at AOutRate) by which the sound of a resampler with these
  settings comes late: where the top of a single sample's answer lies. }
function ResamplerDelay(AInRate, AOutRate: Integer; const AConfig: TResamplerConfig): Integer;

implementation

const
  AHEAD_FRAMES = 16384;
  SCALE32 = 2147483648.0;
  DITHER_SEED = 20261211;
  MSG_FORMAT = 'The tracks of one stream have different formats.';

type
  { one sample at half of full scale, then silence }
  TImpulseSource = class(TAudioSource)
  private
    FRate: Integer;
    FPos, FTotal: Int64;
  public
    constructor Create(ARate: Integer);
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; override;
    procedure Seek(Percent: double); override;
  end;

constructor TImpulseSource.Create(ARate: Integer);
begin
  inherited Create;
  FRate := ARate;
  { longer than any filter of the resampler }
  FTotal := ARate;
end;

function TImpulseSource.GetSampleRate: cardinal;
begin
  Result := FRate;
end;

function TImpulseSource.GetChannels: word;
begin
  Result := 1;
end;

function TImpulseSource.GetBitsPerSample: word;
begin
  Result := 32;
end;

function TImpulseSource.GetProgress: double;
begin
  Result := FPos / FTotal;
end;

function TImpulseSource.GetDuration: double;
begin
  Result := 1.0;
end;

function TImpulseSource.ReadData(Buffer: Pointer; BytesToRead: integer): integer;
var
  N: Int64;
begin
  N := BytesToRead div 4;
  if N > FTotal - FPos then N := FTotal - FPos;
  if N <= 0 then Exit(0);
  FillChar(Buffer^, N * 4, 0);
  if FPos = 0 then PInteger(Buffer)^ := 1 shl 30;
  Inc(FPos, N);
  Result := Integer(N * 4);
end;

procedure TImpulseSource.Seek(Percent: double);
begin
end;

function ResamplerDelay(AInRate, AOutRate: Integer; const AConfig: TResamplerConfig): Integer;
var
  Res: TResamplerSource;
  Buf: array[0..4095] of Double;
  Got, I: Integer;
  At: Int64;
  Top: Double;
begin
  Result := 0;
  if (AInRate <= 0) or (AOutRate <= 0) or (AInRate = AOutRate) then Exit;
  Res := TResamplerSource.Create(TImpulseSource.Create(AInRate), AOutRate, AConfig);
  try
    Res.FloatOut := True;
    At := 0;
    Top := 0;
    repeat
      Got := Res.ReadData(@Buf[0], SizeOf(Buf)) div SizeOf(Double);
      for I := 0 to Got - 1 do
        if Abs(Buf[I]) > Top then
        begin
          Top := Abs(Buf[I]);
          Result := Integer(At + I);
        end;
      Inc(At, Got);
    until Got <= 0;
  finally
    Res.Free;
  end;
end;

{ TLevel }

constructor TLevel.Create(AGain: Double);
begin
  inherited Create;
  FGain := AGain;
  FLimit := 1.0;
  FSeed := DITHER_SEED;
end;

procedure TLevel.SetTarget(AUnlimited: Boolean; ALimit: Double);
begin
  FUnlimited := AUnlimited;
  FLimit := ALimit;
end;

{ triangular, one step wide to each side }
function TLevel.Dither: Double;
var
  A, B: Cardinal;
begin
  {$push}{$R-}{$Q-}
  FSeed := FSeed * 1664525 + 1013904223;
  A := FSeed shr 8;
  FSeed := FSeed * 1664525 + 1013904223;
  B := FSeed shr 8;
  {$pop}
  Result := (Double(A) + Double(B)) / 16777216.0 - 1.0;
end;

procedure TLevel.Hook(Buffer: PDouble; FrameCount, Channels, OutBits: Integer; out OutClipped: Boolean);
var
  I: Integer;
  V, A, Scale, Top, S: Double;
begin
  OutClipped := False;
  if FUnlimited then
  begin
    for I := 0 to FrameCount * Channels - 1 do
    begin
      V := Buffer[I] * FGain;
      A := Abs(V);
      if A > FPeak then FPeak := A;
      if A > FLimit then
      begin
        Inc(FClipped);
        OutClipped := True;
      end;
      Buffer[I] := V * SCALE32;
    end;
    Exit;
  end;
  case OutBits of
    16: Scale := 32768.0;
    24: Scale := 8388608.0;
  else
    Scale := SCALE32;
  end;
  Top := Scale - 1.0;
  for I := 0 to FrameCount * Channels - 1 do
  begin
    V := Buffer[I] * FGain;
    A := Abs(V);
    if A > FPeak then FPeak := A;
    S := V * Scale;
    if OutBits < 32 then S := S + Dither;
    if S > Top then
    begin
      S := Top;
      Inc(FClipped);
      OutClipped := True;
    end
    else if S < -Scale then
    begin
      S := -Scale;
      Inc(FClipped);
      OutClipped := True;
    end;
    Buffer[I] := S;
  end;
end;

procedure TLevel.Ints32(ABuf: PInteger; ACount: Integer);
var
  I: Integer;
  V, A, S: Double;
begin
  for I := 0 to ACount - 1 do
  begin
    V := (ABuf[I] / SCALE32) * FGain;
    A := Abs(V);
    if A > FPeak then FPeak := A;
    S := V * SCALE32;
    if S > SCALE32 - 1.0 then
    begin
      S := SCALE32 - 1.0;
      Inc(FClipped);
    end
    else if S < -SCALE32 then
    begin
      S := -SCALE32;
      Inc(FClipped);
    end;
    ABuf[I] := Round(S);
  end;
end;

{ TLevelSource }

constructor TLevelSource.Create(ABase: TAudioSource; ALevel: TLevel);
begin
  inherited Create;
  FBase := ABase;
  FLevel := ALevel;
  if (FBase = nil) or (FBase.GetBitsPerSample <> 32) then
  begin
    FreeAndNil(FBase);
    raise EArgumentException.Create('The level stage takes 32-bit samples.');
  end;
end;

destructor TLevelSource.Destroy;
begin
  FBase.Free;
  inherited Destroy;
end;

function TLevelSource.GetSampleRate: cardinal;
begin
  Result := FBase.GetSampleRate;
end;

function TLevelSource.GetChannels: word;
begin
  Result := FBase.GetChannels;
end;

function TLevelSource.GetBitsPerSample: word;
begin
  Result := 32;
end;

function TLevelSource.GetProgress: double;
begin
  Result := FBase.GetProgress;
end;

function TLevelSource.GetDuration: double;
begin
  Result := FBase.GetDuration;
end;

function TLevelSource.ReadData(Buffer: Pointer; BytesToRead: integer): integer;
begin
  Result := FBase.ReadData(Buffer, BytesToRead - BytesToRead mod 4);
  if Result > 0 then FLevel.Ints32(PInteger(Buffer), Result div 4);
end;

procedure TLevelSource.Seek(Percent: double);
begin
  FBase.Seek(Percent);
end;

function TLevelSource.CheckClipping: boolean;
begin
  Result := FBase.CheckClipping;
end;

{ TJoinedSource }

destructor TJoinedSource.Destroy;
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do FItems[I].Free;
  inherited Destroy;
end;

procedure TJoinedSource.Add(ASource: TAudioSource);
begin
  if ASource = nil then Exit;
  if (FCount > 0) and ((ASource.GetSampleRate <> FItems[0].GetSampleRate) or
     (ASource.GetChannels <> FItems[0].GetChannels) or
     (ASource.GetBitsPerSample <> FItems[0].GetBitsPerSample)) then
  begin
    ASource.Free;
    raise EArgumentException.Create(MSG_FORMAT);
  end;
  if FCount >= Length(FItems) then
  begin
    SetLength(FItems, FCount + 16);
    SetLength(FEnds, FCount + 16);
  end;
  FItems[FCount] := ASource;
  FEnds[FCount] := -1;
  Inc(FCount);
  if FCount = 1 then
  begin
    FFrameBytes := ASource.GetChannels * (ASource.GetBitsPerSample div 8);
    SetLength(FAhead, AHEAD_FRAMES * FFrameBytes);
  end;
  FEstimate := FEstimate + ASource.GetDuration * ASource.GetSampleRate;
end;

function TJoinedSource.EndOf(AIndex: Integer): Int64;
begin
  if (AIndex < 0) or (AIndex >= FCount) then Exit(-1);
  Result := FEnds[AIndex];
end;

{ The next piece into FAhead. A source that gives nothing has ended: its end
  is noted and the next one continues its filters. }
procedure TJoinedSource.Fill;
var
  Got: Integer;
begin
  FAheadPos := 0;
  FAheadLen := 0;
  while (FAheadLen = 0) and not FEnded do
  begin
    if FCur < FCount then
    begin
      Got := FItems[FCur].ReadData(@FAhead[0], Length(FAhead));
      if Got > 0 then Got := Got - Got mod FFrameBytes;
      if Got > 0 then
      begin
        FAheadLen := Got;
        Inc(FFramesIn, Got div FFrameBytes);
      end
      else
      begin
        FEnds[FCur] := FFramesIn;
        Inc(FCur);
        if FCur < FCount then FItems[FCur].PrepareGapless(FItems[FCur - 1]);
      end;
    end
    else if FTailLeft > 0 then
    begin
      Got := AHEAD_FRAMES;
      if Got > FTailLeft then Got := Integer(FTailLeft);
      FillChar(FAhead[0], Got * FFrameBytes, 0);
      FAheadLen := Got * FFrameBytes;
      Dec(FTailLeft, Got);
    end
    else
      FEnded := True;
  end;
end;

function TJoinedSource.ReadData(Buffer: Pointer; BytesToRead: integer): integer;
var
  N: Integer;
begin
  Result := 0;
  if FCount = 0 then Exit;
  BytesToRead := BytesToRead - BytesToRead mod FFrameBytes;
  while Result < BytesToRead do
  begin
    if FAheadPos >= FAheadLen then
    begin
      if FEnded then Break;
      Fill;
      if FAheadLen = 0 then Break;
    end;
    N := FAheadLen - FAheadPos;
    if N > BytesToRead - Result then N := BytesToRead - Result;
    Move(FAhead[FAheadPos], (PByte(Buffer) + Result)^, N);
    Inc(FAheadPos, N);
    Inc(Result, N);
    { read on at once: when the last frame of a track goes out, its end is
      known }
    if (FAheadPos >= FAheadLen) and not FEnded then Fill;
  end;
end;

function TJoinedSource.GetSampleRate: cardinal;
begin
  if FCount > 0 then Result := FItems[0].GetSampleRate else Result := 0;
end;

function TJoinedSource.GetChannels: word;
begin
  if FCount > 0 then Result := FItems[0].GetChannels else Result := 0;
end;

function TJoinedSource.GetBitsPerSample: word;
begin
  if FCount > 0 then Result := FItems[0].GetBitsPerSample else Result := 0;
end;

function TJoinedSource.GetProgress: double;
begin
  if FEstimate <= 0 then Exit(0);
  Result := FFramesIn / FEstimate;
  if Result > 1 then Result := 1;
end;

function TJoinedSource.GetDuration: double;
begin
  if (FCount > 0) and (FItems[0].GetSampleRate > 0) then Result := FEstimate / FItems[0].GetSampleRate
  else Result := 0;
end;

{ a stream of several files is read from its start to its end }
procedure TJoinedSource.Seek(Percent: double);
begin
end;

function TJoinedSource.CheckClipping: boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to FCount - 1 do
    if FItems[I].CheckClipping then Result := True;
end;

procedure TJoinedSource.SetDSDGain(GainDB: double);
var
  I: Integer;
begin
  for I := 0 to FCount - 1 do FItems[I].SetDSDGain(GainDB);
end;

end.
