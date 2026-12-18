unit ALPcmToDsdSource;

{ ==============================================================================
  AulumicNS - ALPcmToDsdSource
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  TPcmToDsdSource - the last stage of a PCM chain that is to reach the DAC
  as DSD: it reads stereo PCM at 352.8 kHz from the chain before it (the
  file source, the downmix, the resampler with the play thread's gain stage),
  turns it into a 1-bit stream at 64, 128, 256 or 512 times 44.1 kHz
  (AuDsdModulator) and hands that out as DoP frames - what the source of a
  DSD file hands out. So everything behind it treats the stream as DSD: DoP
  over WASAPI, DoP or native DSD over ASIO.

  Volume, ReplayGain, the tone control or the parametric equalizer and the
  headroom act on the PCM in front of it (the resampler's float stage). A chain that needs no resampler
  (a file at 352.8 kHz) has no such stage: the gain stage is then called from
  here, on the samples as they are read.

  A DoP frame carries 16 bits of each channel in the two lower bytes of a
  24 bit sample - the earlier byte in the middle one, the earliest bit at
  the top - and a marker in the highest byte that alternates between $05 and
  $FA from frame to frame.

  PCM full scale lies 6 dB below the full modulation (PCM_TO_DSD_LEVEL), as
  the 0 dB reference of an SACD does: a DAC plays it as loud as the PCM, and
  the modulator keeps 2 to 3 dB of room above it.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Math, ALReaders, AuDsdModulator;

const
  { the PCM rate the converter is fed with }
  PCM_TO_DSD_INPUT_RATE = 352800;
  PCM_TO_DSD_LEVEL = 0.5;
  { how far above PCM full scale the music may reach the modulator: +1.5 dB.
    The modulators stay stable to +2.0 dB at the least (measured for every
    rate, a DC level the worst case); the rest is margin }
  PCM_TO_DSD_ROOM = 1.1885022274370185;
  { the DSD rates, as multiples of 44.1 kHz (0 = PCM stays PCM) }
  PCM_TO_DSD_MULTIPLES: array[0..3] of Integer = (64, 128, 256, 512);

type
  { the PCM the modulator gets, interleaved stereo on a scale of -1 .. +1, at
    PCM_TO_DSD_INPUT_RATE (for the peak meter) }
  TPcmToDsdMeterProc = procedure(ASamples: PDouble; AFrames: Integer) of object;

  { TPcmToDsdSource }

  TPcmToDsdSource = class(TAudioSource)
  private
    FBase: TAudioSource;
    FConv: TPcmToDsdStereo;
    FMultiple: Integer;
    FBytesPerFrame: Integer;        // DSD bytes of a channel per PCM frame
    FMarker: Byte;
    FFloatDSP: TResamplerFloatDSPProc;
    FOwnDSP: Boolean;               // no resampler in front: the gain stage is called here
    FFloatIn: Boolean;              // the resampler in front hands out doubles (FloatOut)
    FInts: array of LongInt;
    FPcm: array of Double;
    FDsdL, FDsdR: array of Byte;    // converted and not yet handed out
    FHave: Integer;                 // bytes of each channel in them
    FEnded: Boolean;
    FHalfHeld: Boolean;   // the end was reported once with half a frame kept
    function GetResets(AChannel: Integer): Integer;
  public
    { called with every block of PCM before it is converted (after the gain
      stage), on the thread that reads the source }
    OnMeter: TPcmToDsdMeterProc;
    { the gain stage, when there is no resampler in front (else the
      resampler's OnFloatDSP); the play thread puts its own in }
    property FloatDSP: TResamplerFloatDSPProc read FFloatDSP write FFloatDSP;
    { the PCM reaches the modulator unrounded and may lie above full scale }
    property FloatIn: Boolean read FFloatIn;
    { takes ABase over (and frees it when the constructor fails) }
    constructor Create(ABase: TAudioSource; AMultiple: Integer; AFloatDSP: TResamplerFloatDSPProc);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function IsDoP: boolean; override;
    function GetDoPMarker: byte; override;
    procedure SetDoPMarker(Value: byte); override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; override;
    procedure Seek(Percent: double); override;
    function CheckClipping: boolean; override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    procedure SetDSDGain(GainDB: double); override;
    procedure SetTargetBitDepth(Bits: word); override;
    function FindLayer(AClass: TClass): TAudioSource; override;
    { the DSD rate as a multiple of 44.1 kHz }
    property Multiple: Integer read FMultiple;
    { how often a channel's modulator ran away and was reset }
    property Resets[AChannel: Integer]: Integer read GetResets;
  end;

{ AMultiple is one of the DSD rates the converter makes }
function IsPcmToDsdMultiple(AMultiple: Integer): Boolean;
{ the next lower one (0 below DSD64) }
function LowerPcmToDsdMultiple(AMultiple: Integer): Integer;
{ the modulator of a DSD rate: order 5 for DSD64 (less noise just above the
  audible range), order 7 from DSD128 on (it takes a little more level, and
  its noise is far below any measurement there) }
function PcmToDsdDesign(AMultiple: Integer; out ADesign: TDsdModDesign): Boolean;
{ its order (5 or 7), for a text that names it }
function PcmToDsdOrder(AMultiple: Integer): Integer;

implementation

const
  READ_FRAMES = 8192;             // PCM frames per read of the chain

var
  { a byte with its bits in the other order: the converter packs the first
    bit lowest, a DoP frame wants it highest }
  Reversed: array[Byte] of Byte;

  { the design of each DSD rate, made at its first use: it depends on the rate
    alone, and making it takes longer than a track should wait for its start }
  DesignLock: TRTLCriticalSection;
  DesignMade, DesignOk: array[0..High(PCM_TO_DSD_MULTIPLES)] of Boolean;
  Designs: array[0..High(PCM_TO_DSD_MULTIPLES)] of TDsdModDesign;

function IsPcmToDsdMultiple(AMultiple: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 0 to High(PCM_TO_DSD_MULTIPLES) do
    if PCM_TO_DSD_MULTIPLES[I] = AMultiple then Exit(True);
end;

function LowerPcmToDsdMultiple(AMultiple: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(PCM_TO_DSD_MULTIPLES) do
    if PCM_TO_DSD_MULTIPLES[I] < AMultiple then Result := PCM_TO_DSD_MULTIPLES[I];
end;

function PcmToDsdOrder(AMultiple: Integer): Integer;
begin
  if AMultiple <= 64 then Result := 5 else Result := 7;
end;

function MakePcmToDsdDesign(AMultiple: Integer; out ADesign: TDsdModDesign): Boolean;
begin
  if AMultiple <= 64 then
    Result := DesignDsdModulator(5, 44100.0 * AMultiple, 20000, 1.4, ADesign)
  else
    Result := DesignDsdModulator(7, 44100.0 * AMultiple, 20000, 1.3, ADesign);
end;

function PcmToDsdDesign(AMultiple: Integer; out ADesign: TDsdModDesign): Boolean;
var
  I, Slot: Integer;
begin
  Slot := -1;
  for I := 0 to High(PCM_TO_DSD_MULTIPLES) do
    if PCM_TO_DSD_MULTIPLES[I] = AMultiple then Slot := I;
  if Slot < 0 then
    Exit(MakePcmToDsdDesign(AMultiple, ADesign));
  EnterCriticalSection(DesignLock);
  try
    if not DesignMade[Slot] then
    begin
      DesignOk[Slot]   := MakePcmToDsdDesign(AMultiple, Designs[Slot]);
      DesignMade[Slot] := True;
    end;
    ADesign := Designs[Slot];
    Result  := DesignOk[Slot];
  finally
    LeaveCriticalSection(DesignLock);
  end;
end;

{ ---- TPcmToDsdSource ---- }

constructor TPcmToDsdSource.Create(ABase: TAudioSource; AMultiple: Integer; AFloatDSP: TResamplerFloatDSPProc);
var
  Design: TDsdModDesign;
begin
  inherited Create;
  FBase := ABase;
  try
    if not IsPcmToDsdMultiple(AMultiple) then
      raise EArgumentException.CreateFmt('PCM to DSD: %d is not a DSD rate', [AMultiple]);
    if (FBase = nil) or (FBase.GetSampleRate <> PCM_TO_DSD_INPUT_RATE) or (FBase.GetChannels <> 2) then
      raise EArgumentException.Create('PCM to DSD needs stereo PCM at 352.8 kHz');
    { the chain in front hands out 32 bit: its resampler rounds to that, a
      source without one is widened }
    FOwnDSP := FBase.FindLayer(TResamplerSource) = nil;
    FBase.SetTargetBitDepth(32);
    if FBase.GetBitsPerSample <> 32 then
      FBase := TBitDepthConverterSource.Create(FBase, 32);
    { a resampler right in front hands its samples over unrounded, so what
      lies above full scale reaches the modulator, which has room for it }
    FFloatIn := FBase is TResamplerSource;
    if FFloatIn then TResamplerSource(FBase).FloatOut := True;
    if not PcmToDsdDesign(AMultiple, Design) then
      raise EArgumentException.Create('PCM to DSD: no modulator for this rate');
    FMultiple := AMultiple;
    FBytesPerFrame := (44100 * AMultiple div PCM_TO_DSD_INPUT_RATE) div 8;
    FConv := TPcmToDsdStereo.Create(Design, FBytesPerFrame * 8, PCM_TO_DSD_LEVEL);
    FFloatDSP := AFloatDSP;
    FMarker := $05;
    SetLength(FInts, READ_FRAMES * 2);
    SetLength(FPcm, READ_FRAMES * 2);
    SetLength(FDsdL, READ_FRAMES * FBytesPerFrame + 2);
    SetLength(FDsdR, READ_FRAMES * FBytesPerFrame + 2);
  except
    FreeAndNil(FConv);
    FreeAndNil(FBase);
    raise;
  end;
end;

destructor TPcmToDsdSource.Destroy;
begin
  FConv.Free;
  FBase.Free;
  inherited Destroy;
end;

function TPcmToDsdSource.GetResets(AChannel: Integer): Integer;
begin
  Result := FConv.Resets[AChannel];
end;

function TPcmToDsdSource.GetSampleRate: cardinal;
begin
  { the rate of the DoP frames: 16 bits of the stream in each }
  Result := Cardinal(44100 * FMultiple div 16);
end;

function TPcmToDsdSource.GetChannels: word;
begin
  Result := 2;
end;

function TPcmToDsdSource.GetBitsPerSample: word;
begin
  Result := 24;
end;

function TPcmToDsdSource.IsDoP: boolean;
begin
  Result := True;
end;

function TPcmToDsdSource.GetDoPMarker: byte;
begin
  Result := FMarker;
end;

procedure TPcmToDsdSource.SetDoPMarker(Value: byte);
begin
  if (Value = $05) or (Value = $FA) then FMarker := Value;
end;

function TPcmToDsdSource.GetProgress: double;
begin
  Result := FBase.GetProgress;
end;

function TPcmToDsdSource.GetDuration: double;
begin
  Result := FBase.GetDuration;
end;

function TPcmToDsdSource.ReadData(Buffer: Pointer; BytesToRead: integer): integer;
const
  IDLE = $69;                     // the DSD idle pattern (as much 1 as 0)
  TO_UNIT = 1.0 / 2147483648.0;
var
  POut: PByte;
  Wanted, Done, N, I, Frames, Got: Integer;
  Clipped: Boolean;
begin
  POut := PByte(Buffer);
  Wanted := BytesToRead div 6;
  Done := 0;
  while Done < Wanted do
  begin
    { whole frames from what is converted }
    N := Min(FHave div 2, Wanted - Done);
    if N > 0 then
    begin
      for I := 0 to N - 1 do
      begin
        POut[0] := Reversed[FDsdL[2 * I + 1]];
        POut[1] := Reversed[FDsdL[2 * I]];
        POut[2] := FMarker;
        POut[3] := Reversed[FDsdR[2 * I + 1]];
        POut[4] := Reversed[FDsdR[2 * I]];
        POut[5] := FMarker;
        Inc(POut, 6);
        FMarker := FMarker xor $FF;
      end;
      Dec(FHave, 2 * N);
      if FHave > 0 then
      begin
        Move(FDsdL[2 * N], FDsdL[0], FHave);
        Move(FDsdR[2 * N], FDsdR[0], FHave);
      end;
      Inc(Done, N);
      Continue;
    end;
    if FEnded then
    begin
      { half a frame is left at the end (DSD64 makes one byte per PCM
        frame). The end is reported first without it: a next track that
        goes on without a break takes it over (PrepareGapless) and fills the
        frame with its own first byte. Asked again, the stream really ends
        here: the half frame is filled up with the idle pattern }
      if FHave = 1 then
      begin
        if not FHalfHeld then
        begin
          FHalfHeld := True;
          Break;
        end;
        FDsdL[1] := IDLE;
        FDsdR[1] := IDLE;
        FHave := 2;
        Continue;
      end;
      Break;
    end;
    { more PCM: as much as the frames still wanted need }
    Frames := ((Wanted - Done) * 2 - FHave + FBytesPerFrame - 1) div FBytesPerFrame;
    Frames := EnsureRange(Frames, 1, READ_FRAMES - 1);
    if FFloatIn then
      Got := FBase.ReadData(@FPcm[0], Frames * 16) div 16
    else
      Got := FBase.ReadData(@FInts[0], Frames * 8) div 8;
    if Got <= 0 then
    begin
      FEnded := True;
      Continue;
    end;
    if FFloatIn then
      for I := 0 to Got * 2 - 1 do FPcm[I] := FPcm[I] * TO_UNIT
    else
      for I := 0 to Got * 2 - 1 do FPcm[I] := FInts[I] * TO_UNIT;
    if FOwnDSP and Assigned(FFloatDSP) then
    begin
      { the gain stage takes samples of -1 .. +1 and gives them back on the
        scale of the bit depth it is told }
      Clipped := False;
      FFloatDSP(@FPcm[0], Got, 2, 32, Clipped);
      if Clipped then FClipped := True;
      for I := 0 to Got * 2 - 1 do FPcm[I] := FPcm[I] * TO_UNIT;
    end;
    if Assigned(OnMeter) then OnMeter(@FPcm[0], Got);
    FConv.Process(@FPcm[0], Got, @FDsdL[FHave], @FDsdR[FHave]);
    Inc(FHave, Got * FBytesPerFrame);
  end;
  Result := Done * 6;
end;

procedure TPcmToDsdSource.Seek(Percent: double);
begin
  FBase.Seek(Percent);
  FConv.Reset;
  FHave := 0;
  FEnded := False;
  FHalfHeld := False;
end;

function TPcmToDsdSource.CheckClipping: boolean;
begin
  Result := FClipped or FBase.CheckClipping;
  FClipped := False;
end;

{ the track before goes on without a break: its modulators' states, the bytes
  it had converted but not handed out, and its place in the marker sequence
  are taken over }
procedure TPcmToDsdSource.PrepareGapless(Previous: TAudioSource);
var
  Prev: TPcmToDsdSource;
begin
  inherited PrepareGapless(Previous);
  FBase.PrepareGapless(Previous);
  if Previous = nil then Exit;
  Prev := TPcmToDsdSource(Previous.FindLayer(TPcmToDsdSource));
  if (Prev <> nil) and (Prev.FMultiple = FMultiple) then
  begin
    FConv.CopyStateFrom(Prev.FConv);
    FHave := Prev.FHave;
    if FHave > 0 then
    begin
      Move(Prev.FDsdL[0], FDsdL[0], FHave);
      Move(Prev.FDsdR[0], FDsdR[0], FHave);
    end;
    FMarker := Prev.FMarker;
  end
  else if Previous.IsDoP then
    SetDoPMarker(Previous.GetDoPMarker);
end;

procedure TPcmToDsdSource.SetDSDGain(GainDB: double);
begin
  FBase.SetDSDGain(GainDB);
end;

procedure TPcmToDsdSource.SetTargetBitDepth(Bits: word);
begin
  { the frames are 24 bit whatever the device takes; the chain in front
    stays at 32 }
  FTargetBits := Bits;
end;

function TPcmToDsdSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then Result := Self
  else Result := FBase.FindLayer(AClass);
end;

procedure MakeReversed;
var
  I, B: Integer;
  V: Byte;
begin
  for I := 0 to 255 do
  begin
    V := 0;
    for B := 0 to 7 do
      if (I shr B) and 1 = 1 then V := V or (1 shl (7 - B));
    Reversed[I] := V;
  end;
end;

initialization
  MakeReversed;
  InitCriticalSection(DesignLock);

finalization
  DoneCriticalSection(DesignLock);

end.
