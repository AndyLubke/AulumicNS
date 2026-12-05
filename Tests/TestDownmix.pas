unit TestDownmix;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestDownmix
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  PCM files with more than two channels are mixed to stereo (TDownmixSource).
  The weights of every channel layout, the samples of a 5.1 file in 16 and
  24 bit against the sums worked out here, the same samples whatever the
  read sizes, seeking, what the source factory builds, and the play thread:
  the mix at its safe level, the level given back with the automatic
  headroom, full scale in every channel without an overflow, and never
  reported as bit-perfect.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestDownmix = class(TTestCase)
  private
    FDir: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheWeightsFollowTheChannelLayout;
    procedure EveryLayoutHasAName;
    procedure A51FileIn16BitIsTheWeightedSum;
    procedure A51FileIn24BitIsTheWeightedSum;
    procedure A51FlacIsTheWeightedSum;
    procedure FullScaleInEveryChannelStaysInside;
    procedure OddReadSizesGiveTheSameSamples;
    procedure SeekContinuesAtTheTarget;
    procedure TheFactoryMixesDownOnlyAboveTwoChannels;
    procedure TheFactoryPutsTheResamplerBehindTheMix;
    procedure TheChannelMaskOfAWavFileDecidesTheMix;
    procedure AWavMaskThatDoesNotFitTheCountIsLeftOut;
    procedure TheChanChunkOfAnAiffFileDecidesTheMix;
    procedure AnAiffFileWithoutAUsableChanChunkGoesByTheCount;
  end;

  TTestPlaybackDownmix = class(TPlaybackTestBase)
  published
    procedure PlaysAtTheSafeLevelAndIsNotBitPerfect;
    procedure TheAutomaticHeadroomGivesTheLevelBack;
    procedure FullScaleWithTheHeadroomDoesNotOverflow;
    procedure AStereoTrackAfterItIsBitPerfectAgain;
    procedure A51FlacPlaysAsTheSameMix;
  end;

implementation

uses
  Math, ALAudioTypes, ALReaders, ALSourceFactory, uAudioUtils, TestHelpers;

const
  SIDE   = 0.70710678118654752;
  NORM51 = 1.0 + 2.0 * SIDE;

// The sample of a made-up multichannel file: every frame and channel
// different, both signs, well inside ABits
function ChanSample(AFrame, AChannel, ABits: Integer): Integer;
var
  V: Integer;
begin
  V := ((AFrame * 37 + AChannel * 1009 + 11) mod 20001) - 10000;   // -10000 .. 10000
  if ABits = 24 then
    V := V * 256 + ((AFrame + AChannel) and $FF);
  Result := V;
end;

procedure PutSample(var AData: TBytes; var APos: Integer; AValue, ABits: Integer);
begin
  AData[APos] := Byte(AValue and $FF);
  AData[APos + 1] := Byte((AValue shr 8) and $FF);
  if ABits = 24 then
    AData[APos + 2] := Byte((AValue shr 16) and $FF);
  Inc(APos, ABits div 8);
end;

// A PCM WAV file of AFrames frames and AChannels channels of ChanSample, or
// of AFixed in every sample when AUseFixed
procedure WriteChanWav(const APath: string; AFrames, AChannels, ABits: Integer;
  AUseFixed: Boolean = False; AFixed: Integer = 0; ARate: Integer = 44100);
var
  Data: TBytes;
  F, C, P: Integer;
begin
  Data := nil;
  SetLength(Data, AFrames * AChannels * (ABits div 8));
  P := 0;
  for F := 0 to AFrames - 1 do
    for C := 0 to AChannels - 1 do
      if AUseFixed then
        PutSample(Data, P, AFixed, ABits)
      else
        PutSample(Data, P, ChanSample(F, C, ABits), ABits);
  WriteWavData(APath, ARate, ABits, AChannels, Data);
end;

// What a 5.1 frame of ChanSample comes out as (AGain 1 = the safe level)
procedure Expect51(AFrame, ABits: Integer; AGain: Double; out AL, AR: Double);
var
  Up: Double;
begin
  if ABits = 24 then Up := 256.0 else Up := 65536.0;
  AL := (ChanSample(AFrame, 0, ABits) + SIDE * ChanSample(AFrame, 2, ABits) +
         SIDE * ChanSample(AFrame, 4, ABits)) * Up / NORM51 * AGain;
  AR := (ChanSample(AFrame, 1, ABits) + SIDE * ChanSample(AFrame, 2, ABits) +
         SIDE * ChanSample(AFrame, 5, ABits)) * Up / NORM51 * AGain;
end;

function ReadAll(ASource: TAudioSource; AChunk: Integer): TBytes;
var
  Got, Total: Integer;
begin
  Result := nil;
  Total := 0;
  repeat
    SetLength(Result, Total + AChunk);
    Got := ASource.ReadData(@Result[Total], AChunk);
    if Got > 0 then Inc(Total, Got);
  until Got <= 0;
  SetLength(Result, Total);
end;

function Int32At(const AData: TBytes; AIndex: Integer): Integer;
begin
  Result := PInteger(@AData[AIndex * 4])^;
end;

{ TTestDownmix }

procedure TTestDownmix.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestDownmix.TearDown;
begin
  RemoveTestDir(FDir);
end;

procedure TTestDownmix.TheWeightsFollowTheChannelLayout;
var
  L, R: TDownmixWeights;
  N: Double;
  I: Integer;
begin
  DownmixMatrix(6, L, R, N);                      // L R C LFE Ls Rs
  AssertEquals('5.1: the largest sum', NORM51, N, 1e-12);
  AssertEquals('Front left to the left', 1.0, L[0], 0);
  AssertEquals('Front left not to the right', 0.0, R[0], 0);
  AssertEquals('Front right to the right', 1.0, R[1], 0);
  AssertEquals('Centre to the left', SIDE, L[2], 1e-12);
  AssertEquals('Centre to the right', SIDE, R[2], 1e-12);
  AssertEquals('LFE left out (left)', 0.0, L[3], 0);
  AssertEquals('LFE left out (right)', 0.0, R[3], 0);
  AssertEquals('Left surround to the left', SIDE, L[4], 1e-12);
  AssertEquals('Left surround not to the right', 0.0, R[4], 0);
  AssertEquals('Right surround to the right', SIDE, R[5], 1e-12);

  DownmixMatrix(3, L, R, N);                      // L R C
  AssertEquals('3.0', 1.0 + SIDE, N, 1e-12);
  DownmixMatrix(4, L, R, N);                      // L R Ls Rs
  AssertEquals('Quadraphonic', 1.0 + SIDE, N, 1e-12);
  AssertEquals('Quadraphonic: the third channel is a surround', 0.0, R[2], 0);
  DownmixMatrix(5, L, R, N);                      // L R C Ls Rs
  AssertEquals('5.0', NORM51, N, 1e-12);
  AssertEquals('5.0: the fourth channel is a surround', SIDE, L[3], 1e-12);
  DownmixMatrix(7, L, R, N);                      // L R C LFE Cs Sl Sr
  AssertEquals('6.1', 1.0 + SIDE + 0.5 + SIDE, N, 1e-12);
  AssertEquals('6.1: the rear centre to both', 0.5, R[4], 0);
  DownmixMatrix(8, L, R, N);                      // L R C LFE Bl Br Sl Sr
  AssertEquals('7.1', 1.0 + 3.0 * SIDE, N, 1e-12);

  DownmixMatrix(12, L, R, N);
  AssertEquals('An unknown layout: the first two channels as they are', 1.0, N, 0);
  for I := 2 to High(L) do
    AssertEquals('Nothing else', 0.0, L[I] + R[I], 0);
end;

procedure TTestDownmix.EveryLayoutHasAName;
begin
  AssertEquals('3.0', ChannelLayoutName(3));
  AssertEquals('quadraphonic', ChannelLayoutName(4));
  AssertEquals('5.0', ChannelLayoutName(5));
  AssertEquals('5.1', ChannelLayoutName(6));
  AssertEquals('6.1', ChannelLayoutName(7));
  AssertEquals('7.1', ChannelLayoutName(8));
  AssertEquals('12 channels', ChannelLayoutName(12));
end;

procedure CheckSums(ATest: TTestCase; const AData: TBytes; AFrames, ABits, AFirst: Integer);
var
  F: Integer;
  L, R: Double;
begin
  ATest.AssertEquals('All frames, 32-bit stereo', AFrames * 8, Length(AData));
  for F := 0 to AFrames - 1 do
  begin
    Expect51(AFirst + F, ABits, 1.0, L, R);
    if (Int32At(AData, F * 2) <> Round(L)) or (Int32At(AData, F * 2 + 1) <> Round(R)) then
      ATest.Fail(Format('Frame %d: %d / %d, expected %d / %d', [F, Int32At(AData, F * 2),
        Int32At(AData, F * 2 + 1), Round(L), Round(R)]));
  end;
end;

procedure TTestDownmix.A51FileIn16BitIsTheWeightedSum;
var
  S: TAudioSource;
begin
  WriteChanWav(FDir + 'a.wav', 5000, 6, 16);
  S := TDownmixSource.Create(TWavSource.Create(FDir + 'a.wav'));
  try
    AssertEquals('Stereo', 2, Integer(S.GetChannels));
    AssertEquals('32 bit', 32, Integer(S.GetBitsPerSample));
    AssertEquals('The rate of the file', 44100, Integer(S.GetSampleRate));
    CheckSums(Self, ReadAll(S, 8 * 1024), 5000, 16, 0);
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.A51FileIn24BitIsTheWeightedSum;
var
  S: TAudioSource;
begin
  WriteChanWav(FDir + 'a.wav', 5000, 6, 24);
  S := TDownmixSource.Create(TWavSource.Create(FDir + 'a.wav'));
  try
    CheckSums(Self, ReadAll(S, 8 * 1024), 5000, 24, 0);
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.A51FlacIsTheWeightedSum;
var
  C: TPlayThreadConfig;
  S: TAudioSource;
  InRate, OutRate: Integer;
begin
  // six channels through the FLAC decoder, in 16 and in 24 bit; more frames
  // than one block of the file
  C := Default(TPlayThreadConfig);
  WriteChannelFlac(FDir + 'a.flac', 9000, 6, @ChanSample, 44100, 16);
  S := CreateSourceFor(C, 0, nil, FDir + 'a.flac', InRate, OutRate);
  try
    AssertTrue('A downmix in the chain', Assigned(S.FindLayer(TDownmixSource)));
    AssertEquals('Stereo', 2, Integer(S.GetChannels));
    CheckSums(Self, ReadAll(S, 8 * 1024), 9000, 16, 0);
  finally
    S.Free;
  end;

  WriteChannelFlac(FDir + 'b.flac', 9000, 6, @ChanSample, 96000, 24);
  S := CreateSourceFor(C, 0, nil, FDir + 'b.flac', InRate, OutRate);
  try
    AssertEquals('At the rate of the file', 96000, OutRate);
    CheckSums(Self, ReadAll(S, 8 * 333), 9000, 24, 0);
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.FullScaleInEveryChannelStaysInside;
var
  S: TAudioSource;
  D: TBytes;
  I: Integer;
begin
  // The most negative sample in all eight channels: the largest sum there is
  WriteChanWav(FDir + 'a.wav', 100, 8, 16, True, -32768);
  S := TDownmixSource.Create(TWavSource.Create(FDir + 'a.wav'));
  try
    D := ReadAll(S, 4096);
    AssertEquals(100 * 8, Length(D));
    for I := 0 to 199 do
      AssertEquals('Exactly full scale, no wrap', Low(Integer), Int32At(D, I));
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.OddReadSizesGiveTheSameSamples;
var
  S: TAudioSource;
  A, B: TBytes;
begin
  // more frames than one slice of the source's buffer holds
  WriteChanWav(FDir + 'a.wav', 9000, 6, 24);
  S := TDownmixSource.Create(TWavSource.Create(FDir + 'a.wav'));
  try
    A := ReadAll(S, 64 * 1024);
  finally
    S.Free;
  end;
  S := TDownmixSource.Create(TWavSource.Create(FDir + 'a.wav'));
  try
    B := ReadAll(S, 8 * 37);
  finally
    S.Free;
  end;
  AssertEquals('The same length', Length(A), Length(B));
  AssertEquals('All frames', 9000 * 8, Length(A));
  AssertTrue('The same bytes', CompareMem(@A[0], @B[0], Length(A)));
end;

procedure TTestDownmix.SeekContinuesAtTheTarget;
var
  S: TAudioSource;
  D: TBytes;
begin
  WriteChanWav(FDir + 'a.wav', 4000, 6, 16);
  S := TDownmixSource.Create(TWavSource.Create(FDir + 'a.wav'));
  try
    S.Seek(0.5);
    D := ReadAll(S, 8 * 1024);
    CheckSums(Self, D, 2000, 16, 2000);
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.TheFactoryMixesDownOnlyAboveTwoChannels;
var
  C: TPlayThreadConfig;
  S: TAudioSource;
  InRate, OutRate: Integer;
  Mix: TAudioSource;
begin
  C := Default(TPlayThreadConfig);
  WriteChanWav(FDir + 'six.wav', 2000, 6, 16);
  WriteChanWav(FDir + 'two.wav', 2000, 2, 16);
  WriteChanWav(FDir + 'one.wav', 2000, 1, 16);

  S := CreateSourceFor(C, 0, nil, FDir + 'six.wav', InRate, OutRate);
  try
    AssertEquals('Stereo behind the factory', 2, Integer(S.GetChannels));
    Mix := S.FindLayer(TDownmixSource);
    AssertTrue('A downmix in the chain', Assigned(Mix));
    AssertEquals('Of six channels', 6, TDownmixSource(Mix).SourceChannels);
    AssertEquals('Of a 16 bit file', 16, TDownmixSource(Mix).SourceBits);
    AssertEquals('Scaled by the largest sum', NORM51, TDownmixSource(Mix).MakeupGain, 1e-12);
    AssertEquals('At the rate of the file', 44100, OutRate);
    CheckSums(Self, ReadAll(S, 8 * 1024), 2000, 16, 0);
  finally
    S.Free;
  end;

  S := CreateSourceFor(C, 0, nil, FDir + 'two.wav', InRate, OutRate);
  try
    AssertFalse('Stereo is left alone', Assigned(S.FindLayer(TDownmixSource)));
    AssertEquals('In its own bit depth', 16, Integer(S.GetBitsPerSample));
  finally
    S.Free;
  end;

  S := CreateSourceFor(C, 0, nil, FDir + 'one.wav', InRate, OutRate);
  try
    AssertFalse('Mono is doubled, not mixed', Assigned(S.FindLayer(TDownmixSource)));
    AssertEquals(2, Integer(S.GetChannels));
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.TheFactoryPutsTheResamplerBehindTheMix;
var
  C: TPlayThreadConfig;
  S: TAudioSource;
  InRate, OutRate: Integer;
  D: TBytes;
begin
  C := Default(TPlayThreadConfig);
  C.ResamplePCM       := True;
  C.TargetSampleRate  := 88200;
  C.ResampleQuality   := 2;
  C.ResampleBandWidth := VAL_DEF_BANDWIDTH_FLOAT;
  C.ResampleAntiAlias := VAL_DEF_ANTI_ALIAS_FLOAT;
  SetLength(C.RateMaps, 1);
  C.RateMaps[0].InRate  := 44100;
  C.RateMaps[0].OutRate := 88200;

  WriteChanWav(FDir + 'six.wav', 8000, 6, 16);
  S := CreateSourceFor(C, 0, nil, FDir + 'six.wav', InRate, OutRate);
  try
    AssertEquals('In at the rate of the file', 44100, InRate);
    AssertEquals('Out at the target', 88200, OutRate);
    AssertEquals('Stereo', 2, Integer(S.GetChannels));
    AssertTrue('The resampler', Assigned(S.FindLayer(TResamplerSource)));
    AssertTrue('The downmix under it', Assigned(S.FindLayer(TDownmixSource)));
    D := ReadAll(S, 16 * 1024);
    AssertTrue('About twice the frames', Abs(Length(D) div (2 * (S.GetBitsPerSample div 8)) - 16000) < 400);
  finally
    S.Free;
  end;
end;

{ Files that say what their channels are }

const
  LAYOUT_FRAMES = 64;
  LAYOUT_VALUE  = 10000;

procedure AddBytes(var AData: TBytes; const ABytes: array of Byte);
var
  N, I: Integer;
begin
  N := Length(AData);
  SetLength(AData, N + Length(ABytes));
  for I := 0 to High(ABytes) do
    AData[N + I] := ABytes[I];
end;

procedure AddLE32(var AData: TBytes; AValue: Cardinal);
begin
  AddBytes(AData, [Byte(AValue), Byte(AValue shr 8), Byte(AValue shr 16), Byte(AValue shr 24)]);
end;

procedure AddBE32(var AData: TBytes; AValue: Cardinal);
begin
  AddBytes(AData, [Byte(AValue shr 24), Byte(AValue shr 16), Byte(AValue shr 8), Byte(AValue)]);
end;

procedure AddText(var AData: TBytes; const AText: AnsiString);
var
  I: Integer;
begin
  for I := 1 to Length(AText) do
    AddBytes(AData, [Byte(AText[I])]);
end;

// A 16-bit WAV file in the extensible form with AMask as its channel mask:
// LAYOUT_FRAMES frames, LAYOUT_VALUE in channel ALoud and silence in the others
procedure WriteMaskWav(const APath: string; AChannels: Integer; AMask: Cardinal; ALoud: Integer);
var
  D: TBytes;
  F, C, V: Integer;
begin
  D := nil;
  AddText(D, 'RIFF');
  AddLE32(D, 4 + 8 + 40 + 8 + LAYOUT_FRAMES * AChannels * 2);
  AddText(D, 'WAVEfmt ');
  AddLE32(D, 40);
  AddBytes(D, [$FE, $FF, Byte(AChannels), 0]);
  AddLE32(D, 44100);
  AddLE32(D, 44100 * AChannels * 2);
  AddBytes(D, [Byte(AChannels * 2), 0, 16, 0, 22, 0, 16, 0]);
  AddLE32(D, AMask);
  AddBytes(D, [1, 0, 0, 0, 0, 0, $10, 0, $80, 0, 0, $AA, 0, $38, $9B, $71]);
  AddText(D, 'data');
  AddLE32(D, LAYOUT_FRAMES * AChannels * 2);
  for F := 1 to LAYOUT_FRAMES do
    for C := 0 to AChannels - 1 do
    begin
      if C = ALoud then V := LAYOUT_VALUE else V := 0;
      AddBytes(D, [Byte(V), Byte(V shr 8)]);
    end;
  WriteFileBytes(APath, D);
end;

// The same sound as a 16-bit AIFF file. AChan: the data of its CHAN chunk
// (nil: no such chunk)
procedure WriteChanAiff(const APath: string; AChannels: Integer; const AChan: TBytes; ALoud: Integer);
var
  D, Body: TBytes;
  F, C, V: Integer;
begin
  Body := nil;
  AddText(Body, 'AIFFCOMM');
  AddBE32(Body, 18);
  AddBytes(Body, [0, Byte(AChannels)]);
  AddBE32(Body, LAYOUT_FRAMES);
  AddBytes(Body, [0, 16, $40, $0E, $AC, $44, 0, 0, 0, 0, 0, 0]);   // 16 bit, 44100 Hz
  if Length(AChan) > 0 then
  begin
    AddText(Body, 'CHAN');
    AddBE32(Body, Length(AChan));
    AddBytes(Body, AChan);
  end;
  AddText(Body, 'SSND');
  AddBE32(Body, 8 + LAYOUT_FRAMES * AChannels * 2);
  AddBE32(Body, 0);
  AddBE32(Body, 0);
  for F := 1 to LAYOUT_FRAMES do
    for C := 0 to AChannels - 1 do
    begin
      if C = ALoud then V := LAYOUT_VALUE else V := 0;
      AddBytes(Body, [Byte(V shr 8), Byte(V)]);
    end;
  D := nil;
  AddText(D, 'FORM');
  AddBE32(D, Length(Body));
  AddBytes(D, Body);
  WriteFileBytes(APath, D);
end;

// A CHAN chunk: the layout tag, the channel bitmap and one label per channel
function ChanData(ATag, ABitmap: Cardinal; const ALabels: array of Cardinal): TBytes;
var
  I: Integer;
begin
  Result := nil;
  AddBE32(Result, ATag);
  AddBE32(Result, ABitmap);
  AddBE32(Result, Length(ALabels));
  for I := 0 to High(ALabels) do
  begin
    AddBE32(Result, ALabels[I]);
    AddBE32(Result, 0);                // flags
    AddBE32(Result, 0);                // three coordinates
    AddBE32(Result, 0);
    AddBE32(Result, 0);
  end;
end;

// What the loud channel of such a file comes out as, as its weights (left,
// right) times the largest sum of the mix
procedure CheckLoud(ATest: TTestCase; const AWhat, APath: string; AWeightL, AWeightR, ANorm: Double);
var
  S: TAudioSource;
  D: TBytes;
  WantL, WantR: Integer;
begin
  if LowerCase(ExtractFileExt(APath)) = '.aiff' then
    S := TDownmixSource.Create(TAiffSource.Create(APath))
  else
    S := TDownmixSource.Create(TWavSource.Create(APath));
  try
    D := ReadAll(S, 4096);
    ATest.AssertEquals(AWhat + ': all frames', LAYOUT_FRAMES * 8, Length(D));
    ATest.AssertEquals(AWhat + ': the largest sum', ANorm, TDownmixSource(S).MakeupGain, 1e-12);
    WantL := Round(LAYOUT_VALUE * 65536.0 * AWeightL / ANorm);
    WantR := Round(LAYOUT_VALUE * 65536.0 * AWeightR / ANorm);
    ATest.AssertEquals(AWhat + ': left', WantL, Int32At(D, 20));
    ATest.AssertEquals(AWhat + ': right', WantR, Int32At(D, 21));
  finally
    S.Free;
  end;
end;

procedure TTestDownmix.TheChannelMaskOfAWavFileDecidesTheMix;
const
  REAR = 0.5;
var
  L, R, UL, UR: TDownmixWeights;
  N, UN: Double;
  I, K: Integer;
const
  USUAL: array[0..7, 0..1] of Cardinal = ((3, $7), (4, $33), (5, $37), (5, $607),
    (6, $3F), (6, $60F), (7, $70F), (8, $63F));
begin
  // front left, front right, centre, LFE: the centre into both sides, no LFE
  WriteMaskWav(FDir + 'a.wav', 4, $0F, 2);
  CheckLoud(Self, '3.1, the centre', FDir + 'a.wav', SIDE, SIDE, 1.0 + SIDE);
  WriteMaskWav(FDir + 'b.wav', 4, $0F, 3);
  CheckLoud(Self, '3.1, the LFE', FDir + 'b.wav', 0.0, 0.0, 1.0 + SIDE);
  // front left, front right, centre, back centre, side left, side right
  WriteMaskWav(FDir + 'c.wav', 6, $707, 3);
  CheckLoud(Self, '6.0, the back centre', FDir + 'c.wav', REAR, REAR, 1.0 + SIDE + REAR + SIDE);
  WriteMaskWav(FDir + 'd.wav', 6, $707, 4);
  CheckLoud(Self, '6.0, the left side', FDir + 'd.wav', SIDE, 0.0, 1.0 + SIDE + REAR + SIDE);
  // front left, front right, centre, LFE, back left, back right, back centre
  WriteMaskWav(FDir + 'e.wav', 7, $13F, 5);
  CheckLoud(Self, '6.1 (back), back right', FDir + 'e.wav', 0.0, SIDE, 1.0 + SIDE + SIDE + REAR);
  WriteMaskWav(FDir + 'f.wav', 7, $13F, 6);
  CheckLoud(Self, '6.1 (back), back centre', FDir + 'f.wav', REAR, REAR, 1.0 + SIDE + SIDE + REAR);
  // front left, front right, LFE
  WriteMaskWav(FDir + 'g.wav', 3, $0B, 2);
  CheckLoud(Self, '2.1, the LFE', FDir + 'g.wav', 0.0, 0.0, 1.0);

  // the masks of the usual layouts give the weights of the channel count,
  // to the last bit
  for K := 0 to High(USUAL) do
  begin
    DownmixMatrix(USUAL[K, 0], UL, UR, UN);
    AssertTrue('Roles for mask ' + IntToHex(USUAL[K, 1], 3),
      DownmixWeights(RolesOfChannelMask(USUAL[K, 1], USUAL[K, 0]), L, R, N));
    AssertTrue('The same largest sum for mask ' + IntToHex(USUAL[K, 1], 3), N = UN);
    for I := 0 to High(L) do
      AssertTrue(Format('Mask %x, channel %d', [USUAL[K, 1], I]), (L[I] = UL[I]) and (R[I] = UR[I]));
  end;
end;

procedure TTestDownmix.AWavMaskThatDoesNotFitTheCountIsLeftOut;
begin
  // six channels: without a mask, and with one that names four - as 5.1
  WriteMaskWav(FDir + 'a.wav', 6, 0, 3);
  CheckLoud(Self, 'No mask, the LFE', FDir + 'a.wav', 0.0, 0.0, NORM51);
  WriteMaskWav(FDir + 'b.wav', 6, 0, 4);
  CheckLoud(Self, 'No mask, left surround', FDir + 'b.wav', SIDE, 0.0, NORM51);
  WriteMaskWav(FDir + 'c.wav', 6, $0F, 4);
  CheckLoud(Self, 'A mask of four, left surround', FDir + 'c.wav', SIDE, 0.0, NORM51);
  // a mask without a front left and right says nothing about a stereo mix
  WriteMaskWav(FDir + 'd.wav', 4, $3C, 2);
  CheckLoud(Self, 'No fronts in the mask', FDir + 'd.wav', SIDE, 0.0, 1.0 + SIDE);
end;

procedure TTestDownmix.TheChanChunkOfAnAiffFileDecidesTheMix;
const
  REAR = 0.5;
  TAG_BITMAP = $00010000;
  TAG_DVD_10 = (136 shl 16) or 4;       // L R C LFE
  TAG_MPEG_5_1_D = (124 shl 16) or 6;   // C L R Ls Rs LFE
begin
  // a layout tag
  WriteChanAiff(FDir + 'a.aiff', 4, ChanData(TAG_DVD_10, 0, []), 2);
  CheckLoud(Self, 'Tag L R C LFE, the centre', FDir + 'a.aiff', SIDE, SIDE, 1.0 + SIDE);
  WriteChanAiff(FDir + 'b.aiff', 4, ChanData(TAG_DVD_10, 0, []), 3);
  CheckLoud(Self, 'Tag L R C LFE, the LFE', FDir + 'b.aiff', 0.0, 0.0, 1.0 + SIDE);
  WriteChanAiff(FDir + 'c.aiff', 6, ChanData(TAG_MPEG_5_1_D, 0, []), 0);
  CheckLoud(Self, 'Tag C L R Ls Rs LFE, the centre', FDir + 'c.aiff', SIDE, SIDE, NORM51);
  WriteChanAiff(FDir + 'd.aiff', 6, ChanData(TAG_MPEG_5_1_D, 0, []), 1);
  CheckLoud(Self, 'Tag C L R Ls Rs LFE, front left', FDir + 'd.aiff', 1.0, 0.0, NORM51);
  // a channel bitmap: the bits of a WAV file's mask
  WriteChanAiff(FDir + 'e.aiff', 6, ChanData(TAG_BITMAP, $707, []), 3);
  CheckLoud(Self, 'Bitmap 6.0, the back centre', FDir + 'e.aiff', REAR, REAR, 1.0 + SIDE + REAR + SIDE);
  // one label per channel: left, right, LFE, centre, left and right surround
  WriteChanAiff(FDir + 'f.aiff', 6, ChanData(0, 0, [1, 2, 4, 3, 5, 6]), 2);
  CheckLoud(Self, 'Labels, the LFE', FDir + 'f.aiff', 0.0, 0.0, NORM51);
  WriteChanAiff(FDir + 'g.aiff', 6, ChanData(0, 0, [1, 2, 4, 3, 5, 6]), 3);
  CheckLoud(Self, 'Labels, the centre', FDir + 'g.aiff', SIDE, SIDE, NORM51);
end;

procedure TTestDownmix.AnAiffFileWithoutAUsableChanChunkGoesByTheCount;
const
  TAG_BITMAP = $00010000;
  TAG_UNKNOWN = (999 shl 16) or 6;
  TAG_STEREO = (101 shl 16) or 2;
var
  Short: TBytes;
begin
  WriteChanAiff(FDir + 'a.aiff', 6, nil, 3);
  CheckLoud(Self, 'No chunk, the LFE', FDir + 'a.aiff', 0.0, 0.0, NORM51);
  WriteChanAiff(FDir + 'b.aiff', 6, nil, 4);
  CheckLoud(Self, 'No chunk, left surround', FDir + 'b.aiff', SIDE, 0.0, NORM51);
  WriteChanAiff(FDir + 'c.aiff', 6, ChanData(TAG_UNKNOWN, 0, []), 4);
  CheckLoud(Self, 'A tag not known', FDir + 'c.aiff', SIDE, 0.0, NORM51);
  WriteChanAiff(FDir + 'd.aiff', 6, ChanData(TAG_STEREO, 0, []), 4);
  CheckLoud(Self, 'A tag for two channels', FDir + 'd.aiff', SIDE, 0.0, NORM51);
  WriteChanAiff(FDir + 'e.aiff', 6, ChanData(TAG_BITMAP, $0F, []), 4);
  CheckLoud(Self, 'A bitmap of four', FDir + 'e.aiff', SIDE, 0.0, NORM51);
  WriteChanAiff(FDir + 'f.aiff', 6, ChanData(0, 0, [1, 2, 3]), 4);
  CheckLoud(Self, 'Three labels for six channels', FDir + 'f.aiff', SIDE, 0.0, NORM51);
  // a chunk cut off in the middle of its header
  Short := ChanData(TAG_BITMAP, $707, []);
  SetLength(Short, 6);
  WriteChanAiff(FDir + 'g.aiff', 6, Short, 4);
  CheckLoud(Self, 'A chunk too short', FDir + 'g.aiff', SIDE, 0.0, NORM51);
end;

{ TTestPlaybackDownmix }

const
  PLAY_FRAMES = 30000;
  SKIP_FRAMES = 4000;      // a glide to the first gain is over by then

// The recorded 32-bit stereo data against the 5.1 sums times AGain, within
// ATol steps of 32 bit, from frame AFrom on
procedure CheckPlayed(ATest: TTestCase; const AData: TBytes; ABits: Integer; AGain: Double;
  AFrom, ACount: Integer; ATol: Double);
var
  F: Integer;
  L, R: Double;
begin
  ATest.AssertTrue('All frames were played', Length(AData) >= ACount * 8);
  for F := AFrom to ACount - 1 do
  begin
    Expect51(F, ABits, AGain, L, R);
    if (Abs(Int32At(AData, F * 2) - L) > ATol) or (Abs(Int32At(AData, F * 2 + 1) - R) > ATol) then
      ATest.Fail(Format('Frame %d: %d / %d, expected %.1f / %.1f', [F, Int32At(AData, F * 2),
        Int32At(AData, F * 2 + 1), L, R]));
  end;
end;

procedure TTestPlaybackDownmix.PlaysAtTheSafeLevelAndIsNotBitPerfect;
var
  Si: TSignalInfo;
begin
  WriteChanWav(FDir + 'six.wav', PLAY_FRAMES, 6, 16);
  // the signal path is read while the track plays
  FRecorder.HoldAfterBuffers(2);
  Play(FDir + 'six.wav');
  AssertTrue('Held after two buffers', FRecorder.WaitUntilHeld(5000));
  Si := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertEquals('Six channels in the signal path', 6, Si.DownmixFrom);
  AssertEquals('Of 16 bit', 16, Si.DownmixBits);
  AssertEquals('At the safe level', -20.0 * Log10(NORM51), Si.DownmixDB, 0.001);
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  AssertEquals('At the rate of the file', 44100, Integer(FRecorder.Opens(0).Rate));
  // nothing but the mix touches the samples: exact
  CheckPlayed(Self, FRecorder.Data, 16, 1.0, 0, PLAY_FRAMES, 0.5);
  AssertFalse('A mix is not bit-perfect', FThread.IsBitPerfect);
end;

procedure TTestPlaybackDownmix.TheAutomaticHeadroomGivesTheLevelBack;
var
  Si: TSignalInfo;
begin
  // samples far below full scale: the headroom has nothing to lower
  FHeadroom := True;
  WriteChanWav(FDir + 'six.wav', PLAY_FRAMES, 6, 16);
  FRecorder.HoldAfterBuffers(2);
  Play(FDir + 'six.wav');
  AssertTrue('Held after two buffers', FRecorder.WaitUntilHeld(5000));
  Si := FThread.GetSignalInfo;
  FRecorder.GoOn;
  AssertEquals('Six channels in the signal path', 6, Si.DownmixFrom);
  AssertEquals('The level is given back', 0.0, Si.DownmixDB, 0.001);
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  CheckPlayed(Self, FRecorder.Data, 16, NORM51, SKIP_FRAMES, PLAY_FRAMES, 3.0);
  AssertFalse('Not bit-perfect', FThread.IsBitPerfect);
end;

procedure TTestPlaybackDownmix.FullScaleWithTheHeadroomDoesNotOverflow;
var
  D: TBytes;
  I, V, Peak: Integer;
begin
  // full scale in all six channels, of one sign: 2.4 times too much without
  // the headroom
  FHeadroom := True;
  WriteChanWav(FDir + 'six.wav', PLAY_FRAMES, 6, 16, True, 32767);
  Play(FDir + 'six.wav');
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  D := FRecorder.Data;
  Peak := 0;
  for I := 0 to PLAY_FRAMES * 2 - 1 do
  begin
    V := Int32At(D, I);
    AssertTrue(Format('Sample %d keeps its sign (%d)', [I, V]), V > 0);
    if V > Peak then Peak := V;
  end;
  AssertTrue('Close to full scale, not far below', Peak > 0.8 * High(Integer));
end;

procedure TTestPlaybackDownmix.AStereoTrackAfterItIsBitPerfectAgain;
const
  FRAMES = 20000;
begin
  WriteChanWav(FDir + 'six.wav', FRAMES, 6, 16);
  Play(FDir + 'six.wav');
  AssertTrue('The mix ends', WaitForEnd(20000));
  CheckNoError;
  AssertFalse('The mix is not bit-perfect', FThread.IsBitPerfect);

  Restart;
  WritePatternWav(FDir + 'two.wav', FRAMES);
  Play(FDir + 'two.wav');
  AssertTrue('The stereo track ends', WaitForEnd(20000));
  CheckNoError;
  CheckPattern('Stereo, untouched', FRecorder.Data, 32, 16, 0, 0, FRAMES);
  AssertTrue('Stereo is bit-perfect', FThread.IsBitPerfect);
end;

procedure TTestPlaybackDownmix.A51FlacPlaysAsTheSameMix;
begin
  WriteChannelFlac(FDir + 'six.flac', PLAY_FRAMES, 6, @ChanSample, 44100, 16);
  Play(FDir + 'six.flac');
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  CheckPlayed(Self, FRecorder.Data, 16, 1.0, 0, PLAY_FRAMES, 0.5);
  AssertFalse('Not bit-perfect', FThread.IsBitPerfect);
end;

initialization
  RegisterTest(TTestDownmix);
  RegisterTest(TTestPlaybackDownmix);

end.
