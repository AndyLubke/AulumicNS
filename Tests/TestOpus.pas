{ =============================================================================
  AulumicNS tests - TestOpus
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Opus decoder: it gives the samples the fixtures were checked with and
  leaves the range decoder in the state the encoder had - for the music
  codec, the speech codec, both in one frame and the change from one to the
  other, for every frame size, mono and stereo; a decoder of one channel
  takes a stream of two and the other way round; a packet is taken apart as
  the format says and one it does not allow is refused; packets of every
  kind may follow each other; a missing packet is silence of its length;
  and damaged packets raise nothing. Every file is in memory.
  =============================================================================}
unit TestOpus;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TOpusPackets = array of TBytes;

  TTestOpus = class(TTestCase)
  private
    function Packets(const AB64: string; out AChannels: Integer): TOpusPackets;
    procedure CheckFixture(const AName, AB64: string; ASamples, ARanges: QWord; AFrames: Int64;
      AChannels: Integer);
    procedure DamageRounds(const AName, AB64: string; ARounds: Integer);
    procedure SameAfterReset(const AName, AB64: string; AFrames: Integer);
  published
    procedure TheRangeDecoderGivesZerosBehindTheEnd;
    procedure TheRangeDecoderRefusesWhatCannotBe;
    procedure TheFixturesDecodeToTheirSamples;
    procedure AfterAResetTheSamplesAreTheSame;
    procedure AStereoDecoderPlaysAMonoStreamOnBothChannels;
    procedure AMonoDecoderTakesAStereoStream;
    procedure APacketIsTakenApartAsTheFormatSays;
    procedure APacketTheFormatDoesNotAllowIsRefused;
    procedure TheSpeechCodecPlaysInOneAndTwoChannels;
    procedure PacketsOfEveryKindFollowEachOther;
    procedure AMissingPacketIsSilenceOfItsLength;
    procedure AnEmptyFrameIsSilenceOfItsLength;
    procedure DamagedPacketsRaiseNothing;
  end;

implementation

uses
  Math, base64, ALOgg, ALOpusRange, ALDecOpus;

{$I OpusFixtures.inc}

type
  TPcm = array[0..OPUS_MAX_PACKET_SAMPLES * 2 - 1] of Double;

{$push}{$R-}{$Q-}
procedure FnvAdd(var H: QWord; B: Byte); inline;
begin
  H := (H xor B) * QWord($100000001B3);
end;
{$pop}

function To16(V: Double): Integer;
begin
  V := V * 32768;
  if V > 32767 then
    Result := 32767
  else if V < -32768 then
    Result := -32768
  else
    Result := Round(V);
end;

function TTestOpus.Packets(const AB64: string; out AChannels: Integer): TOpusPackets;
var
  S: string;
  MS: TMemoryStream;
  Ogg: TOggReader;
  Pk: TOggPacket;
  N: Integer;
begin
  Result := nil;
  S := DecodeStringBase64(AB64);
  MS := TMemoryStream.Create;
  MS.WriteBuffer(S[1], Length(S));
  MS.Position := 0;
  Ogg := TOggReader.Create(MS, True);
  try
    CheckTrue(Ogg.Kind = okOpus, 'the fixture is an Opus stream');
    CheckTrue(Ogg.ReadPacket(Pk), 'the head');
    AChannels := Pk.Data[9];
    CheckTrue(Ogg.ReadPacket(Pk), 'the comments');
    N := 0;
    while Ogg.ReadPacket(Pk) do
    begin
      SetLength(Result, N + 1);
      SetLength(Result[N], Pk.Size);
      Move(Pk.Data^, Result[N][0], Pk.Size);
      Inc(N);
    end;
  finally
    Ogg.Free;
  end;
end;

procedure TTestOpus.CheckFixture(const AName, AB64: string; ASamples, ARanges: QWord; AFrames: Int64;
  AChannels: Integer);
var
  Pks: TOpusPackets;
  D: TOpusDecoder;
  Pcm: TPcm;
  Ch, I, J, N, V: Integer;
  Frames: Int64;
  HS, HR: QWord;
  R: Cardinal;
begin
  Pks := Packets(AB64, Ch);
  CheckEquals(AChannels, Ch, AName + ': channels');
  D := TOpusDecoder.Create(Ch);
  try
    HS := QWord($CBF29CE484222325);
    HR := HS;
    Frames := 0;
    for I := 0 to High(Pks) do
    begin
      N := D.Decode(@Pks[I][0], Length(Pks[I]), @Pcm[0]);
      CheckTrue(N > 0, Format('%s: packet %d is decoded', [AName, I]));
      CheckEquals(OpusPacketSamples(@Pks[I][0], Length(Pks[I])), N, AName + ': the samples of a packet');
      R := D.FinalRange;
      FnvAdd(HR, R and $FF);
      FnvAdd(HR, (R shr 8) and $FF);
      FnvAdd(HR, (R shr 16) and $FF);
      FnvAdd(HR, R shr 24);
      for J := 0 to N * Ch - 1 do
      begin
        V := To16(Pcm[J]);
        FnvAdd(HS, V and $FF);
        FnvAdd(HS, (V shr 8) and $FF);
      end;
      Inc(Frames, N);
    end;
    CheckEquals(AFrames, Frames, AName + ': samples per channel');
    CheckEquals(IntToHex(ARanges, 16), IntToHex(HR, 16), AName + ': the range decoder''s states');
    CheckEquals(IntToHex(ASamples, 16), IntToHex(HS, 16), AName + ': the samples');
    CheckEquals(0, D.LostFrames, AName + ': nothing was lost');
  finally
    D.Free;
  end;
end;

procedure TTestOpus.TheRangeDecoderGivesZerosBehindTheEnd;
const
  ICDF: array[0..3] of Byte = (200, 120, 30, 0);
var
  B: array[0..1] of Byte;
  Rd: TOpusRange;
  I, Before: Integer;
begin
  B[0] := $A5;
  B[1] := $3C;
  Rd.Init(@B[0], 2);
  Before := Rd.Tell;
  CheckEquals(1, Before, 'a frame begins with one bit used');
  for I := 1 to 200 do
  begin
    Rd.Icdf(@ICDF[0], 8);
    Rd.BitLogp(3);
    Rd.UInt(1000);
    Rd.Bits(7);
  end;
  CheckTrue(Rd.Tell > 16, 'more was read than the frame holds');
  CheckTrue(Rd.Offs <= 2, 'nothing was taken from behind the frame');
  CheckTrue(Rd.EndOffs <= 2, 'nothing was taken from in front of the frame');
  CheckEquals(0, Integer(Rd.Bits(8)), 'bits behind the end are zeros');
end;

{ A total of nothing and more bits at once than the decoder holds are
  refused with the error flag: no division by zero, no wrong shift }
procedure TTestOpus.TheRangeDecoderRefusesWhatCannotBe;
var
  B: array[0..3] of Byte;
  Rd: TOpusRange;
begin
  B[0] := $A5;
  B[1] := $3C;
  B[2] := $77;
  B[3] := $01;
  Rd.Init(@B[0], 4);
  CheckFalse(Rd.Error);
  CheckEquals(0, Integer(Rd.Decode(0)), 'a total of nothing');
  CheckTrue(Rd.Error, 'and the frame counts as faulty');
  Rd.Init(@B[0], 4);
  CheckEquals(0, Integer(Rd.Bits(30)), 'thirty bits at once');
  CheckTrue(Rd.Error);
  Rd.Bits(8);
  CheckTrue(Rd.NEndBits >= 0, 'the bits in hand never go below nothing');

  { a symbol without a width: the decoder stays as it is }
  Rd.Init(@B[0], 4);
  Rd.Decode(10);
  Rd.Update(5, 5, 10);
  CheckTrue(Rd.Error);
  CheckTrue(Rd.Rng > 0);
end;

procedure TTestOpus.TheFixturesDecodeToTheirSamples;
begin
  CheckFixture('A', OPUS_A_B64, OPUS_A_SAMPLES, OPUS_A_RANGES, OPUS_A_FRAMES, 2);
  CheckFixture('B', OPUS_B_B64, OPUS_B_SAMPLES, OPUS_B_RANGES, OPUS_B_FRAMES, 1);
  CheckFixture('C', OPUS_C_B64, OPUS_C_SAMPLES, OPUS_C_RANGES, OPUS_C_FRAMES, 2);
  CheckFixture('D', OPUS_D_B64, OPUS_D_SAMPLES, OPUS_D_RANGES, OPUS_D_FRAMES, 2);
  CheckFixture('E', OPUS_E_B64, OPUS_E_SAMPLES, OPUS_E_RANGES, OPUS_E_FRAMES, 1);
  CheckFixture('F', OPUS_F_B64, OPUS_F_SAMPLES, OPUS_F_RANGES, OPUS_F_FRAMES, 1);
  CheckFixture('G', OPUS_G_B64, OPUS_G_SAMPLES, OPUS_G_RANGES, OPUS_G_FRAMES, 2);
  CheckFixture('I', OPUS_I_B64, OPUS_I_SAMPLES, OPUS_I_RANGES, OPUS_I_FRAMES, 2);
  CheckFixture('J', OPUS_J_B64, OPUS_J_SAMPLES, OPUS_J_RANGES, OPUS_J_FRAMES, 1);
  CheckFixture('K', OPUS_K_B64, OPUS_K_SAMPLES, OPUS_K_RANGES, OPUS_K_FRAMES, 1);
end;

procedure TTestOpus.AfterAResetTheSamplesAreTheSame;
begin
  SameAfterReset('A', OPUS_A_B64, OPUS_A_FRAMES);
  SameAfterReset('G', OPUS_G_B64, OPUS_G_FRAMES);
  SameAfterReset('I', OPUS_I_B64, OPUS_I_FRAMES);
  SameAfterReset('K', OPUS_K_B64, OPUS_K_FRAMES);
end;

procedure TTestOpus.SameAfterReset(const AName, AB64: string; AFrames: Integer);
var
  Pks: TOpusPackets;
  D: TOpusDecoder;
  Pcm: TPcm;
  First: array of Double;
  Ch, I, J, N, At, Round_: Integer;
begin
  Pks := Packets(AB64, Ch);
  First := nil;
  SetLength(First, AFrames * Ch);
  D := TOpusDecoder.Create(Ch);
  try
    for Round_ := 0 to 1 do
    begin
      At := 0;
      for I := 0 to High(Pks) do
      begin
        N := D.Decode(@Pks[I][0], Length(Pks[I]), @Pcm[0]);
        CheckTrue(N > 0, 'decoded');
        for J := 0 to N * Ch - 1 do
          if Round_ = 0 then
            First[At + J] := Pcm[J]
          else if First[At + J] <> Pcm[J] then
            Fail(Format('%s: sample %d differs after the reset', [AName, At + J]));
        Inc(At, N * Ch);
      end;
      D.Reset;
    end;
  finally
    D.Free;
  end;
end;

procedure TTestOpus.AStereoDecoderPlaysAMonoStreamOnBothChannels;
var
  Pks: TOpusPackets;
  D1, D2: TOpusDecoder;
  P1, P2: TPcm;
  Ch, I, J, N1, N2: Integer;
  Loud: Boolean;
begin
  Pks := Packets(OPUS_B_B64, Ch);
  CheckEquals(1, Ch);
  Loud := False;
  D1 := TOpusDecoder.Create(1);
  D2 := TOpusDecoder.Create(2);
  try
    for I := 0 to High(Pks) do
    begin
      N1 := D1.Decode(@Pks[I][0], Length(Pks[I]), @P1[0]);
      N2 := D2.Decode(@Pks[I][0], Length(Pks[I]), @P2[0]);
      CheckEquals(N1, N2, 'the same length');
      CheckEquals(IntToHex(D1.FinalRange, 8), IntToHex(D2.FinalRange, 8), 'the same state');
      for J := 0 to N1 - 1 do
      begin
        if (P2[2 * J] <> P1[J]) or (P2[2 * J + 1] <> P1[J]) then
          Fail(Format('packet %d, sample %d: the channels are not the mono sound', [I, J]));
        if Abs(P1[J]) > 0.01 then
          Loud := True;
      end;
    end;
    CheckTrue(Loud, 'the fixture holds sound');
  finally
    D1.Free;
    D2.Free;
  end;
end;

procedure TTestOpus.AMonoDecoderTakesAStereoStream;
var
  Pks: TOpusPackets;
  D1, D2: TOpusDecoder;
  P1, P2: TPcm;
  Ch, I, J, N1, N2: Integer;
  Diff, Level, M: Double;
begin
  Pks := Packets(OPUS_A_B64, Ch);
  CheckEquals(2, Ch);
  Diff := 0;
  Level := 0;
  D1 := TOpusDecoder.Create(1);
  D2 := TOpusDecoder.Create(2);
  try
    for I := 0 to High(Pks) do
    begin
      N1 := D1.Decode(@Pks[I][0], Length(Pks[I]), @P1[0]);
      N2 := D2.Decode(@Pks[I][0], Length(Pks[I]), @P2[0]);
      CheckEquals(N2, N1, 'the same length');
      CheckEquals(IntToHex(D2.FinalRange, 8), IntToHex(D1.FinalRange, 8), 'the same state');
      for J := 0 to N1 - 1 do
      begin
        M := 0.5 * (P2[2 * J] + P2[2 * J + 1]);
        Diff := Diff + Sqr(P1[J] - M);
        Level := Level + Sqr(M);
      end;
    end;
    CheckTrue(Level > 0, 'the fixture holds sound');
    { the mix is made of the spectrum, in front of the filters: close to the
      mean of the two channels, not the same numbers }
    CheckTrue(Diff < 0.01 * Level, Format('the mono sound is the mean of the channels (%.5f of %.5f)',
      [Diff, Level]));
  finally
    D1.Free;
    D2.Free;
  end;
end;

procedure TTestOpus.APacketIsTakenApartAsTheFormatSays;
var
  B: TBytes;
  P: TOpusPacket;
  I: Integer;
begin
  B := nil;
  { one frame of the music codec: 20 ms, full band, stereo }
  SetLength(B, 11);
  B[0] := $FC;
  CheckTrue(OpusParsePacket(@B[0], 11, P));
  CheckTrue(P.Mode = omCelt);
  CheckEquals(960, P.FrameSize);
  CheckEquals(21, P.EndBand);
  CheckEquals(2, P.Channels);
  CheckEquals(1, P.Count);
  CheckEquals(1, P.Start[0]);
  CheckEquals(10, P.Size[0]);
  { 2.5 ms, narrow band, mono }
  B[0] := $80;
  CheckTrue(OpusParsePacket(@B[0], 11, P));
  CheckEquals(120, P.FrameSize);
  CheckEquals(13, P.EndBand);
  CheckEquals(1, P.Channels);
  { two frames of the same size }
  B[0] := $F9;
  CheckTrue(OpusParsePacket(@B[0], 11, P));
  CheckEquals(2, P.Count);
  CheckEquals(5, P.Size[0]);
  CheckEquals(5, P.Size[1]);
  CheckEquals(6, P.Start[1]);
  { two frames, the size of the first one named }
  B[0] := $FA;
  B[1] := 3;
  CheckTrue(OpusParsePacket(@B[0], 11, P));
  CheckEquals(2, P.Count);
  CheckEquals(3, P.Size[0]);
  CheckEquals(2, P.Start[0]);
  CheckEquals(6, P.Size[1]);
  CheckEquals(5, P.Start[1]);
  { a size of two bytes: 252 + 4 * 1 = 256 }
  SetLength(B, 300);
  B[0] := $FA;
  B[1] := 252;
  B[2] := 1;
  CheckTrue(OpusParsePacket(@B[0], 300, P));
  CheckEquals(256, P.Size[0]);
  CheckEquals(3, P.Start[0]);
  CheckEquals(41, P.Size[1]);
  { three frames of one size with two bytes of padding }
  SetLength(B, 14);
  for I := 0 to High(B) do
    B[I] := 0;
  B[0] := $FB;
  B[1] := $43;
  B[2] := 2;
  CheckTrue(OpusParsePacket(@B[0], 14, P));
  CheckEquals(3, P.Count);
  CheckEquals(3, P.Size[0]);
  CheckEquals(3, P.Start[0]);
  CheckEquals(9, P.Start[2]);
  CheckEquals(2880, OpusPacketSamples(@B[0], 14));
  { three frames with their own sizes: 1, 2 and the rest }
  B[1] := $83;
  B[2] := 1;
  B[3] := 2;
  CheckTrue(OpusParsePacket(@B[0], 14, P));
  CheckEquals(1, P.Size[0]);
  CheckEquals(2, P.Size[1]);
  CheckEquals(7, P.Size[2]);
  CheckEquals(4, P.Start[0]);
  CheckEquals(7, P.Start[2]);
  { the speech codec and both together }
  B[0] := $08;
  CheckTrue(OpusParsePacket(@B[0], 14, P));
  CheckTrue(P.Mode = omSilk);
  CheckEquals(960, P.FrameSize);
  B[0] := $18;
  CheckTrue(OpusParsePacket(@B[0], 14, P));
  CheckEquals(2880, P.FrameSize);
  B[0] := $68;
  CheckTrue(OpusParsePacket(@B[0], 14, P));
  CheckTrue(P.Mode = omHybrid);
  CheckEquals(960, P.FrameSize);
end;

procedure TTestOpus.APacketTheFormatDoesNotAllowIsRefused;
var
  B: TBytes;
  P: TOpusPacket;
  D: TOpusDecoder;
  Pcm: TPcm;
begin
  B := nil;
  SetLength(B, 2000);
  CheckFalse(OpusParsePacket(nil, 0, P), 'no bytes');
  B[0] := $F9;
  CheckFalse(OpusParsePacket(@B[0], 11 + 1, P), 'two equal frames in an odd count of bytes');
  B[0] := $FA;
  B[1] := 200;
  CheckFalse(OpusParsePacket(@B[0], 11, P), 'a first frame longer than the packet');
  B[0] := $FA;
  CheckFalse(OpusParsePacket(@B[0], 1, P), 'no size where one must be');
  B[0] := $FB;
  CheckFalse(OpusParsePacket(@B[0], 1, P), 'no count where one must be');
  B[1] := 0;
  CheckFalse(OpusParsePacket(@B[0], 11, P), 'no frames');
  B[1] := 7;
  CheckFalse(OpusParsePacket(@B[0], 100, P), 'more than 120 ms');
  B[1] := 3;
  CheckFalse(OpusParsePacket(@B[0], 12, P), 'three equal frames in bytes that do not divide');
  B[1] := $43;
  B[2] := 200;
  CheckFalse(OpusParsePacket(@B[0], 14, P), 'more padding than bytes');
  B[1] := $43;
  B[2] := 255;
  CheckFalse(OpusParsePacket(@B[0], 3, P), 'padding that does not end');
  B[1] := $83;
  B[2] := 9;
  B[3] := 9;
  CheckFalse(OpusParsePacket(@B[0], 14, P), 'frames longer than the packet');
  B[0] := $FC;
  CheckFalse(OpusParsePacket(@B[0], 1277, P), 'a frame above 1275 bytes');
  CheckTrue(OpusParsePacket(@B[0], 1276, P), 'a frame of 1275 bytes');

  D := TOpusDecoder.Create(2);
  try
    B[0] := $FB;
    B[1] := 0;
    CheckEquals(-1, D.Decode(@B[0], 11, @Pcm[0]));
    CheckTrue(D.LastError = oeBadPacket, 'the decoder says why');
  finally
    D.Free;
  end;
end;

procedure TTestOpus.TheSpeechCodecPlaysInOneAndTwoChannels;
var
  Pks: TOpusPackets;
  D1, D2: TOpusDecoder;
  P1, P2: TPcm;
  Ch, I, J, N1, N2: Integer;
  Loud: Boolean;
begin
  { one channel in the stream: a decoder of two plays it on both }
  Pks := Packets(OPUS_F_B64, Ch);
  CheckEquals(1, Ch);
  Loud := False;
  D1 := TOpusDecoder.Create(1);
  D2 := TOpusDecoder.Create(2);
  try
    for I := 0 to High(Pks) do
    begin
      N1 := D1.Decode(@Pks[I][0], Length(Pks[I]), @P1[0]);
      N2 := D2.Decode(@Pks[I][0], Length(Pks[I]), @P2[0]);
      CheckEquals(960, N1, 'a frame of 20 ms');
      CheckEquals(N1, N2, 'the same length');
      CheckEquals(IntToHex(D1.FinalRange, 8), IntToHex(D2.FinalRange, 8), 'the same state');
      for J := 0 to N1 - 1 do
      begin
        if (P2[2 * J] <> P1[J]) or (P2[2 * J + 1] <> P1[J]) then
          Fail(Format('packet %d, sample %d: the channels are not the mono sound', [I, J]));
        if Abs(P1[J]) > 0.01 then
          Loud := True;
      end;
    end;
    CheckTrue(Loud, 'the fixture holds sound');
  finally
    D1.Free;
    D2.Free;
  end;

  { two channels in the stream: a decoder of one reads the same frames }
  Pks := Packets(OPUS_G_B64, Ch);
  CheckEquals(2, Ch);
  Loud := False;
  D1 := TOpusDecoder.Create(1);
  D2 := TOpusDecoder.Create(2);
  try
    for I := 0 to High(Pks) do
    begin
      N1 := D1.Decode(@Pks[I][0], Length(Pks[I]), @P1[0]);
      N2 := D2.Decode(@Pks[I][0], Length(Pks[I]), @P2[0]);
      CheckEquals(2880, N2, 'a packet of 60 ms');
      CheckEquals(N2, N1, 'the same length');
      CheckEquals(IntToHex(D2.FinalRange, 8), IntToHex(D1.FinalRange, 8), 'the same state');
      for J := 0 to N1 - 1 do
      begin
        if Abs(P1[J]) > 0.01 then
          Loud := True;
        { the two channels of the fixture differ }
        if Abs(P1[J]) > 1.5 then
          Fail('the mono sound is out of range');
      end;
    end;
    CheckTrue(Loud, 'the mono decoder hands out sound');
  finally
    D1.Free;
    D2.Free;
  end;
end;

procedure TTestOpus.PacketsOfEveryKindFollowEachOther;
const
  KINDS = 8;
var
  Sets: array[0..KINDS - 1] of TOpusPackets;
  D: TOpusDecoder;
  Pcm: TPcm;
  Ch, Channels, Round_, Which, I, J, N, Want: Integer;
  Seen: array[TOpusMode] of Integer;
  Pk: TOpusPacket;
  M: TOpusMode;
begin
  Sets[0] := Packets(OPUS_F_B64, Ch);
  Sets[1] := Packets(OPUS_A_B64, Ch);
  Sets[2] := Packets(OPUS_I_B64, Ch);
  Sets[3] := Packets(OPUS_G_B64, Ch);
  Sets[4] := Packets(OPUS_K_B64, Ch);
  Sets[5] := Packets(OPUS_J_B64, Ch);
  Sets[6] := Packets(OPUS_E_B64, Ch);
  Sets[7] := Packets(OPUS_B_B64, Ch);
  for M := Low(TOpusMode) to High(TOpusMode) do
    Seen[M] := 0;
  for Channels := 1 to 2 do
  begin
    D := TOpusDecoder.Create(Channels);
    try
      for Round_ := 0 to 799 do
      begin
        { one, two or three packets of a kind, then the next kind }
        Which := (Round_ div (1 + Round_ mod 3)) mod KINDS;
        I := (Round_ * 7) mod Length(Sets[Which]);
        CheckTrue(OpusParsePacket(@Sets[Which][I][0], Length(Sets[Which][I]), Pk), 'a packet of a fixture');
        Inc(Seen[Pk.Mode]);
        Want := Pk.Count * Pk.FrameSize;
        N := D.Decode(@Sets[Which][I][0], Length(Sets[Which][I]), @Pcm[0]);
        CheckEquals(Want, N, Format('round %d: the samples of the packet', [Round_]));
        for J := 0 to N * Channels - 1 do
          if IsNan(Pcm[J]) or (Abs(Pcm[J]) > 8) then
            Fail(Format('round %d, sample %d: no sound (%g)', [Round_, J, Pcm[J]]));
        D.CheckGuards;
      end;
      CheckEquals(0, D.LostFrames, 'nothing was lost');
    finally
      D.Free;
    end;
  end;
  CheckTrue((Seen[omSilk] > 100) and (Seen[omHybrid] > 100) and (Seen[omCelt] > 100), 'every kind was there');
end;
procedure TTestOpus.AMissingPacketIsSilenceOfItsLength;
var
  Pks: TOpusPackets;
  D: TOpusDecoder;
  Pcm: TPcm;
  Ch, I, J, N: Integer;
begin
  Pks := Packets(OPUS_A_B64, Ch);
  D := TOpusDecoder.Create(Ch);
  try
    for I := 0 to 5 do
      CheckEquals(960, D.Decode(@Pks[I][0], Length(Pks[I]), @Pcm[0]));
    for J := 0 to 960 * Ch - 1 do
      Pcm[J] := 1;
    N := D.Decode(nil, 0, @Pcm[0], 960);
    CheckEquals(960, N, 'the length that was asked for');
    for J := 0 to 960 * Ch - 1 do
      if Pcm[J] <> 0 then
        Fail('a missing packet is silence');
    CheckEquals(1, D.LostFrames);
    CheckEquals(480, D.Decode(nil, 0, @Pcm[0], 480), 'another length');
    CheckEquals(960, D.Decode(nil, 0, @Pcm[0], 777), 'a length that is no frame is 20 ms');
    for I := 6 to High(Pks) do
      CheckEquals(960, D.Decode(@Pks[I][0], Length(Pks[I]), @Pcm[0]), 'the sound goes on');
    CheckEquals(3, D.LostFrames);
    D.CheckGuards;
  finally
    D.Free;
  end;
end;

procedure TTestOpus.AnEmptyFrameIsSilenceOfItsLength;
var
  B: array[0..1] of Byte;
  D: TOpusDecoder;
  Pcm: TPcm;
  J: Integer;
begin
  D := TOpusDecoder.Create(2);
  try
    B[0] := $F4;       { 10 ms, stereo, one frame }
    B[1] := 0;
    for J := 0 to 959 do
      Pcm[J] := 1;
    CheckEquals(480, D.Decode(@B[0], 1, @Pcm[0]), 'a packet of its first byte alone');
    for J := 0 to 959 do
      if Pcm[J] <> 0 then
        Fail('an empty frame is silence');
    CheckEquals(480, D.Decode(@B[0], 2, @Pcm[0]), 'a frame of one byte');
    CheckEquals(2, D.LostFrames);
  finally
    D.Free;
  end;
end;

procedure TTestOpus.DamageRounds(const AName, AB64: string; ARounds: Integer);
var
  Pks: TOpusPackets;
  Hurt: TBytes;
  D: TOpusDecoder;
  Pcm: TPcm;
  Ch, Round_, I, J, N, Hits, Len, Decoded: Integer;
  Seed: Cardinal;

  function Next(AMod: Cardinal): Cardinal;
  begin
    {$push}{$R-}{$Q-}
    Seed := Seed * 1664525 + 1013904223;
    {$pop}
    Result := (Seed shr 8) mod AMod;
  end;

begin
  Pks := Packets(AB64, Ch);
  Seed := 777;
  Decoded := 0;
  D := TOpusDecoder.Create(1 + Integer(Next(2)));
  try
    for Round_ := 1 to ARounds do
    begin
      I := Integer(Next(Length(Pks)));
      Hurt := Copy(Pks[I]);
      Len := Length(Hurt);
      case Next(4) of
        0:
          Len := 1 + Integer(Next(Len));            { cut off }
        1:
          for J := 0 to Len - 1 do                  { all of it something else }
            Hurt[J] := Byte(Next(256));
      else
        begin
          Hits := 1 + Integer(Next(6));
          for J := 1 to Hits do
            case Next(3) of
              0: Hurt[Next(Len)] := Byte(Next(256));
              1: Hurt[Next(Len)] := $FF;
            else
              Hurt[Next(Len)] := Hurt[Next(Len)] xor (1 shl Next(8));
            end;
        end;
      end;
      try
        N := D.Decode(@Hurt[0], Len, @Pcm[0]);
        if N > 0 then
        begin
          Inc(Decoded);
          CheckTrue(N <= OPUS_MAX_PACKET_SAMPLES, 'no more than a packet may hold');
          for J := 0 to N * D.Channels - 1 do
            if IsNan(Pcm[J]) or IsInfinite(Pcm[J]) then
              Fail(Format('%s, round %d: a sample that is no number', [AName, Round_]));
        end
        else
          CheckTrue(D.LastError <> oeNone, 'a packet that is not decoded has its reason');
        D.CheckGuards;
      except
        on E: EAssertionFailedError do
          raise;
        on E: Exception do
          Fail(Format('%s, round %d: %s: %s', [AName, Round_, E.ClassName, E.Message]));
      end;
    end;
    CheckTrue(Decoded > ARounds div 4, AName + ': damaged packets reached the decoder');
  finally
    D.Free;
  end;
end;

procedure TTestOpus.DamagedPacketsRaiseNothing;
begin
  DamageRounds('A', OPUS_A_B64, 3000);
  DamageRounds('B', OPUS_B_B64, 3000);
  DamageRounds('C', OPUS_C_B64, 3000);
  DamageRounds('D', OPUS_D_B64, 1500);
  DamageRounds('E', OPUS_E_B64, 3000);
  DamageRounds('F', OPUS_F_B64, 3000);
  DamageRounds('G', OPUS_G_B64, 1500);
  DamageRounds('I', OPUS_I_B64, 3000);
  DamageRounds('J', OPUS_J_B64, 3000);
  DamageRounds('K', OPUS_K_B64, 3000);
end;

initialization
  RegisterTest(TTestOpus);

end.
