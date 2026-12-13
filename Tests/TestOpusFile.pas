{ =============================================================================
  AulumicNS tests - TestOpusFile
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Ogg Opus files: the reader hands out the samples the fixtures were checked
  with, to the length the pages say; the encoder's run-in is left out and
  the gain of the head applied; six channels come from their streams in the
  order of the file; a seek in a long file gives the samples of a straight
  read; a last position the file cannot hold is not believed; a lost page is
  silence of its length; a layout without a meaning and a file that holds
  something else are refused by name. And Opus in the program: the names and
  lists that make a file a music file, the content that decides and not the
  name, and the play thread. Nothing is played on a device; the files of the
  reader's tests are in memory.
  =============================================================================}
unit TestOpusFile;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestOpusFile = class(TTestCase)
  private
    function Fixture(const AB64: string): TBytes;
    function StreamOf(const B: TBytes): TMemoryStream;
    function ReadAll(const AFile: TBytes; out AChannels: Integer; out ADamaged: Integer): TBytes;
    function LongFile(APositions: Boolean = True): TBytes;
    function ReadPlain(const AFile: TBytes; out ADrifts: Integer): TBytes;
    procedure CheckFile(const AName, AB64: string; AChannels: Integer; AFrames: Int64; AHash: QWord);
  published
    procedure TheFixturesReadToTheirLengthAndSamples;
    procedure TheRunInOfTheEncoderIsLeftOut;
    procedure TheGainOfTheHeadIsApplied;
    procedure ASeekInALongFileGivesTheSamplesOfAStraightRead;
    procedure ALastPositionTheFileCannotHoldIsNotBelieved;
    procedure ALostPageIsSilenceOfItsLength;
    procedure ALayoutWithoutAMeaningIsRefusedByName;
    procedure AFileThatHoldsVorbisIsRefusedByName;
    procedure APacketOfSeveralStreamsIsTakenApart;
    procedure APagePositionNearTheLargestNumberRaisesNothing;
    procedure APositionFarAheadDropsNoSound;
    procedure ASeekWithoutPagePositionsDecodesOnlyTheRunIn;
  end;

  TTestOpusInProgram = class(TTestCase)
  published
    procedure AnOpusFileIsAMusicFile;
    procedure TheContentDecidesNotTheName;
    procedure TheTagsSayLengthRateAndBitRate;
  end;

  TTestPlaybackOpus = class(TPlaybackTestBase)
  private
    function Fixture(const AB64: string): TBytes;
    function Decoded(const AFile: string; out AChannels: Integer): TBytes;
  published
    procedure PlaysTheSamplesOfTheReader;
    procedure SixChannelsAreMixedAsAWavFileOfTheSameChannels;
  end;

implementation

uses
  Math, base64, uAudioUtils, uAppConsts, uAppStrings, ALAudioTypes, ALOgg, ALDecOpus, ALReaderOpus, ALReaders,
  ALSourceFactory, ALAudioThread, ALMetadata, ALReaderVorbis, TestHelpers, TestOgg;

{$I OpusFixtures.inc}
{$I VorbisFixtures.inc}

const
  { what the reader hands out for a fixture: frames, and the FNV-1a hash of
    its 24-bit samples. Taken when the reader's output was compared with
    another decoder's (ffmpeg with the Opus library; the six channels each in
    its place): the same within one step of 16 bit. }
  FILE_A_FRAMES = 14400;
  FILE_A_HASH = QWord($107C669F0C447D29);
  FILE_G_FRAMES = 28800;
  FILE_G_HASH = QWord($62AF2F7BBE9C5803);
  FILE_K_FRAMES = 72000;
  FILE_K_HASH = QWord($4042D98FAB5EBB19);
  FILE_M_FRAMES = 12000;
  FILE_M_HASH = QWord($BE7C979A7316E776);
  { the run-in the head of fixture A names }
  PRESKIP = 120;
  { where the head packet begins in a file whose first page holds it alone }
  HEAD_AT = 28;

{$push}{$R-}{$Q-}
function Fnv(const B: TBytes): QWord;
var
  I: Integer;
begin
  Result := QWord($CBF29CE484222325);
  for I := 0 to High(B) do
    Result := (Result xor B[I]) * QWord($100000001B3);
end;
{$pop}

function S24(const B: TBytes; AIndex: Integer): Integer;
begin
  Result := B[AIndex * 3] or (B[AIndex * 3 + 1] shl 8) or (ShortInt(B[AIndex * 3 + 2]) * 65536);
end;

function PageStarts(const B: TBytes): TBoundArray;
var
  At, N, I, Body: Integer;
begin
  Result := nil;
  At := 0;
  N := 0;
  while (At + 27 <= Length(B)) and (B[At] = Ord('O')) and (B[At + 1] = Ord('g')) do
  begin
    SetLength(Result, N + 1);
    Result[N] := At;
    Inc(N);
    Body := 0;
    for I := 0 to B[At + 26] - 1 do
      Inc(Body, B[At + 27 + I]);
    Inc(At, 27 + B[At + 26] + Body);
  end;
  SetLength(Result, N + 1);
  Result[N] := At;
end;

{ Gives every page its checksum again }
procedure FixChecksums(var B: TBytes);
var
  Starts: TBoundArray;
  I: Integer;
  Crc: Cardinal;
begin
  Starts := PageStarts(B);
  for I := 0 to High(Starts) - 1 do
  begin
    FillChar(B[Starts[I] + 22], 4, 0);
    Crc := NtoLE(OggCrc(0, @B[Starts[I]], Starts[I + 1] - Starts[I]));
    Move(Crc, B[Starts[I] + 22], 4);
  end;
end;

function BytesOf(const AB64: string): TBytes;
var
  S: RawByteString;
begin
  S := DecodeStringBase64(AB64);
  Result := nil;
  SetLength(Result, Length(S));
  Move(S[1], Result[0], Length(S));
end;

{ ---- TTestOpusFile ---- }

function TTestOpusFile.Fixture(const AB64: string): TBytes;
begin
  Result := BytesOf(AB64);
end;

function TTestOpusFile.StreamOf(const B: TBytes): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if Length(B) > 0 then
    Result.WriteBuffer(B[0], Length(B));
  Result.Position := 0;
end;

function TTestOpusFile.ReadAll(const AFile: TBytes; out AChannels: Integer; out ADamaged: Integer): TBytes;
var
  R: TOpusReader;
  N, Total: Integer;
begin
  Result := nil;
  R := TOpusReader.CreateOnStream(StreamOf(AFile));
  try
    AChannels := R.Channels;
    AssertEquals('always 48 kHz', 48000, Integer(R.SampleRate));
    AssertEquals(24, Integer(R.BitsPerSample));
    SetLength(Result, R.TotalFrames * 3 * AChannels);
    Total := 0;
    { in reads of an odd size }
    while Total < Length(Result) do
    begin
      N := R.ReadData(@Result[Total], Min(Length(Result) - Total, 1001 * 3 * AChannels));
      if N <= 0 then Break;
      Inc(Total, N);
    end;
    AssertEquals('the reader gives the whole file', Length(Result), Total);
    AssertEquals('nothing comes behind the end', 0, R.ReadData(@Total, 0));
    AssertEquals('the pages count as the packets do', 0, R.PositionDrifts);
    ADamaged := R.DamagedFrames;
  finally
    R.Free;
  end;
end;

procedure TTestOpusFile.CheckFile(const AName, AB64: string; AChannels: Integer; AFrames: Int64; AHash: QWord);
var
  Pcm: TBytes;
  Ch, Damaged: Integer;
begin
  Pcm := ReadAll(Fixture(AB64), Ch, Damaged);
  AssertEquals(AName + ': channels', AChannels, Ch);
  AssertEquals(AName + ': frames', AFrames, Int64(Length(Pcm) div (3 * Ch)));
  AssertEquals(AName + ': nothing damaged', 0, Damaged);
  AssertEquals(AName + ': the samples', IntToHex(AHash, 16), IntToHex(Fnv(Pcm), 16));
end;

procedure TTestOpusFile.TheFixturesReadToTheirLengthAndSamples;
begin
  CheckFile('A', OPUS_A_B64, 2, FILE_A_FRAMES, FILE_A_HASH);
  CheckFile('G', OPUS_G_B64, 2, FILE_G_FRAMES, FILE_G_HASH);
  CheckFile('K', OPUS_K_B64, 1, FILE_K_FRAMES, FILE_K_HASH);
  CheckFile('M', OPUS_M_B64, 6, FILE_M_FRAMES, FILE_M_HASH);
end;

{ The reader's first sample is the decoder's sample behind the run-in }
procedure TTestOpusFile.TheRunInOfTheEncoderIsLeftOut;
var
  F, Pcm: TBytes;
  Ogg: TOggReader;
  Pk: TOggPacket;
  D: TOpusDecoder;
  Buf: array of Double;
  All: array of Double;
  N, I, Have, Ch, Damaged, V: Integer;
  R: TOpusReader;
begin
  F := Fixture(OPUS_A_B64);
  R := TOpusReader.CreateOnStream(StreamOf(F));
  try
    AssertEquals('the run-in the head names', PRESKIP, R.PreSkip);
    AssertEquals('no gain in the head', 0.0, R.HeadGainDB, 0);
  finally
    R.Free;
  end;
  Buf := nil;
  All := nil;
  SetLength(Buf, OPUS_MAX_PACKET_SAMPLES * 2);
  Have := 0;
  Ogg := TOggReader.Create(StreamOf(F), True);
  D := TOpusDecoder.Create(2);
  try
    Ogg.ReadPacket(Pk);
    Ogg.ReadPacket(Pk);
    while Ogg.ReadPacket(Pk) do
    begin
      N := D.Decode(Pk.Data, Pk.Size, @Buf[0]);
      AssertTrue(N > 0);
      SetLength(All, (Have + N) * 2);
      Move(Buf[0], All[Have * 2], N * 2 * SizeOf(Double));
      Inc(Have, N);
    end;
  finally
    D.Free;
    Ogg.Free;
  end;
  AssertEquals('the decoder hands out the run-in too', OPUS_A_FRAMES, Have);
  Pcm := ReadAll(F, Ch, Damaged);
  AssertEquals(FILE_A_FRAMES, Length(Pcm) div 6);
  for I := 0 to FILE_A_FRAMES * 2 - 1 do
  begin
    V := Round(EnsureRange(All[PRESKIP * 2 + I] * 8388608.0, -8388608, 8388607));
    if S24(Pcm, I) <> V then
      Fail(Format('sample %d: %d, the decoder has %d there', [I, S24(Pcm, I), V]));
  end;
end;

procedure TTestOpusFile.TheGainOfTheHeadIsApplied;
const
  Q8: array[0..1] of Integer = (1541, -768);    // about +6 dB (twice), -3 dB
var
  F, Plain, Pcm: TBytes;
  Ch, Damaged, I, K, Want, Wrong: Integer;
  G: Double;
  R: TOpusReader;
begin
  Plain := ReadAll(Fixture(OPUS_A_B64), Ch, Damaged);
  for K := 0 to 1 do
  begin
    F := Fixture(OPUS_A_B64);
    F[HEAD_AT + 16] := Q8[K] and $FF;
    F[HEAD_AT + 17] := (Q8[K] shr 8) and $FF;
    FixChecksums(F);
    R := TOpusReader.CreateOnStream(StreamOf(F));
    try
      AssertEquals('the gain as the head says it', Q8[K] / 256, R.HeadGainDB, 1e-12);
    finally
      R.Free;
    end;
    Pcm := ReadAll(F, Ch, Damaged);
    AssertEquals(Length(Plain), Length(Pcm));
    G := Power(10.0, Q8[K] / 256 / 20);
    Wrong := 0;
    for I := 0 to Length(Plain) div 3 - 1 do
    begin
      Want := Round(EnsureRange(S24(Plain, I) * G, -8388608, 8388607));
      { the gain works on the samples before they are rounded }
      if Abs(S24(Pcm, I) - Want) > 2 then
        Inc(Wrong);
    end;
    AssertEquals(Format('gain %d: samples that are not the plain ones times the gain', [Q8[K]]), 0, Wrong);
  end;
  AssertTrue('the fixture is loud enough to show a gain', Abs(S24(Plain, 2000)) + Abs(S24(Plain, 5001)) > 2000);
end;

{ The packets of fixture A twenty-five times over, in pages of ten: eight
  seconds of the music codec }
function TTestOpusFile.LongFile(APositions: Boolean): TBytes;
var
  Ogg: TOggReader;
  Pk: TOggPacket;
  Head, Tags: TBytes;
  Sound: array of TBytes;
  Target: TMemoryStream;
  Maker: TOggMaker;
  N, Rep, I, Count: Integer;
  Granule: Int64;
begin
  Sound := nil;
  Ogg := TOggReader.Create(StreamOf(Fixture(OPUS_A_B64)), True);
  try
    Ogg.ReadPacket(Pk);
    Head := Copy(TBytes(nil), 0, 0);
    SetLength(Head, Pk.Size);
    Move(Pk.Data^, Head[0], Pk.Size);
    Ogg.ReadPacket(Pk);
    Tags := nil;
    SetLength(Tags, Pk.Size);
    Move(Pk.Data^, Tags[0], Pk.Size);
    N := 0;
    while Ogg.ReadPacket(Pk) do
    begin
      SetLength(Sound, N + 1);
      SetLength(Sound[N], Pk.Size);
      Move(Pk.Data^, Sound[N][0], Pk.Size);
      Inc(N);
    end;
  finally
    Ogg.Free;
  end;
  Target := TMemoryStream.Create;
  Maker := TOggMaker.Create(Target, 815, 255);
  try
    Maker.Packet(Head, 0);
    Maker.Flush;
    Maker.Packet(Tags, 0);
    Maker.Flush;
    Granule := 0;
    Count := 0;
    for Rep := 1 to 25 do
      for I := 0 to N - 1 do
      begin
        Inc(Granule, 960);
        Inc(Count);
        if APositions or ((Rep = 25) and (I = N - 1)) then
          Maker.Packet(Sound[I], Granule, (Rep = 25) and (I = N - 1))
        else
          Maker.Packet(Sound[I], -1, False);
        if (Count mod 10 = 0) and not ((Rep = 25) and (I = N - 1)) then
          Maker.Flush;
      end;
    Maker.Flush(True);
    Result := nil;
    SetLength(Result, Target.Size);
    Move(Target.Memory^, Result[0], Target.Size);
  finally
    Maker.Free;
    Target.Free;
  end;
end;

procedure TTestOpusFile.ASeekInALongFileGivesTheSamplesOfAStraightRead;
var
  F, All, Buf: TBytes;
  Ch, Damaged, K, Got, I, Want: Integer;
  Frames, At: Int64;
  R: TOpusReader;
  Seed: Cardinal;
begin
  F := LongFile;
  All := ReadAll(F, Ch, Damaged);
  Frames := Length(All) div 6;
  AssertEquals('25 times the packets, less the run-in', Int64(25) * OPUS_A_FRAMES - PRESKIP, Frames);
  AssertEquals(0, Damaged);
  Buf := nil;
  SetLength(Buf, 1500 * 6);
  Seed := 4242;
  R := TOpusReader.CreateOnStream(StreamOf(F));
  try
    for K := 1 to 60 do
    begin
      {$push}{$R-}{$Q-}
      Seed := Seed * 1664525 + 1013904223;
      {$pop}
      case K of
        1: At := Frames - 1;
        2: At := Frames;
        3: At := 0;
        4: At := 48000;
      else
        At := (Seed shr 8) mod Frames;
      end;
      R.SeekFrame(At);
      Want := Integer(Min(1500, Frames - At)) * 6;
      Got := R.ReadData(@Buf[0], Length(Buf));
      AssertEquals(Format('seek to %d: the frames read', [At]), Want, Got);
      for I := 0 to Got - 1 do
        if Buf[I] <> All[At * 6 + I] then
          Fail(Format('seek to %d: byte %d is not that of the straight read', [At, I]));
      AssertEquals('where the reader says it is', (At + Got div 6) / Frames, R.GetProgress, 1e-9);
    end;
    AssertEquals(0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestOpusFile.ALastPositionTheFileCannotHoldIsNotBelieved;
var
  F: TBytes;
  Starts: TBoundArray;
  Last, Got: Integer;
  Huge, Total: Int64;
  Buf: TBytes;
  R: TOpusReader;
begin
  { a file of many pages, so that the first page says where the music begins }
  F := LongFile;
  Starts := PageStarts(F);
  AssertTrue('many pages', Length(Starts) > 30);
  Last := Starts[High(Starts) - 1];
  Huge := NtoLE(Int64(1) shl 44);
  Move(Huge, F[Last + 6], 8);
  FixChecksums(F);
  R := TOpusReader.CreateOnStream(StreamOf(F));
  try
    AssertEquals('the end is where the packets lead', Int64(25) * OPUS_A_FRAMES - PRESKIP, R.TotalFrames);
    { and the file plays to that end }
    Buf := nil;
    SetLength(Buf, 60000);
    Total := 0;
    repeat
      Got := R.ReadData(@Buf[0], Length(Buf));
      Inc(Total, Got);
    until Got <= 0;
    AssertEquals((Int64(25) * OPUS_A_FRAMES - PRESKIP) * 6, Total);
    AssertEquals('nothing counts as damaged', 0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestOpusFile.ALostPageIsSilenceOfItsLength;
var
  F, Good, Bad: TBytes;
  Starts: TBoundArray;
  Ch, Damaged, Page, I, First, Last: Integer;
  Silent: Boolean;
begin
  F := LongFile;
  Good := ReadAll(F, Ch, Damaged);
  Starts := PageStarts(F);
  Page := Length(Starts) div 2;
  F[Starts[Page] + 27 + F[Starts[Page] + 26] + 5] := F[Starts[Page] + 27 + F[Starts[Page] + 26] + 5] xor $FF;
  Bad := ReadAll(F, Ch, Damaged);
  AssertEquals('the file keeps its length', Length(Good), Length(Bad));
  AssertTrue('the lost page is counted', Damaged > 0);
  { the page holds ten packets of 20 ms: its place is silent }
  First := ((Page - 2) * 10 * 960 - PRESKIP + 200) * 2;
  Last := ((Page - 1) * 10 * 960 - PRESKIP - 200) * 2;
  Silent := True;
  for I := First to Last do
    if S24(Bad, I) <> 0 then
      Silent := False;
  AssertTrue('silence where the page was', Silent);
  AssertTrue('sound in front of it', Abs(S24(Bad, First - 20000)) + Abs(S24(Bad, First - 20001)) > 0);
  for I := 0 to 2000 do
    if S24(Bad, I) <> S24(Good, I) then
      Fail('the sound in front of the lost page is that of the good file');
end;

procedure TTestOpusFile.ALayoutWithoutAMeaningIsRefusedByName;
var
  F: TBytes;
  Said: string;
begin
  F := Fixture(OPUS_A_B64);
  F[HEAD_AT + 18] := 255;
  FixChecksums(F);
  Said := '';
  try
    TOpusReader.CreateOnStream(StreamOf(F)).Free;
  except
    on E: EOpusError do
      Said := E.Message;
  end;
  AssertTrue('refused, and the layout is named: ' + Said, Pos('255', Said) > 0);
  { a version the reader does not know }
  F := Fixture(OPUS_A_B64);
  F[HEAD_AT + 8] := $21;
  FixChecksums(F);
  Said := '';
  try
    TOpusReader.CreateOnStream(StreamOf(F)).Free;
  except
    on E: EOpusError do
      Said := E.Message;
  end;
  AssertTrue('refused: ' + Said, Pos('version', Said) > 0);
end;

procedure TTestOpusFile.AFileThatHoldsVorbisIsRefusedByName;
var
  Said: string;
begin
  Said := '';
  try
    TOpusReader.CreateOnStream(StreamOf(Fixture(VORBIS_A_B64))).Free;
  except
    on E: EOpusError do
      Said := E.Message;
  end;
  AssertTrue('refused, and what it holds is named: ' + Said, Pos('Vorbis', Said) > 0);
end;

{ A packet of a file with several streams: every stream's packet but the
  last says its own length }
procedure TTestOpusFile.APacketOfSeveralStreamsIsTakenApart;
var
  B: TBytes;
  Pk: TOpusPacket;
  Used: Integer;
begin
  B := nil;
  SetLength(B, 40);
  { one frame of the music codec, 20 ms, 10 bytes, then more }
  B[0] := $F8;
  B[1] := 10;
  AssertTrue(OpusParsePart(@B[0], 40, True, Pk, Used));
  AssertEquals(1, Pk.Count);
  AssertEquals(10, Pk.Size[0]);
  AssertEquals(2, Pk.Start[0]);
  AssertEquals('where the next stream begins', 12, Used);
  { two frames of the same size }
  B[0] := $F9;
  B[1] := 7;
  AssertTrue(OpusParsePart(@B[0], 40, True, Pk, Used));
  AssertEquals(2, Pk.Count);
  AssertEquals(7, Pk.Size[1]);
  AssertEquals(16, Used);
  { two frames of different sizes }
  B[0] := $FA;
  B[1] := 5;
  B[2] := 9;
  AssertTrue(OpusParsePart(@B[0], 40, True, Pk, Used));
  AssertEquals(5, Pk.Size[0]);
  AssertEquals(9, Pk.Size[1]);
  AssertEquals(17, Used);
  { a length that reaches behind the packet }
  B[0] := $F8;
  B[1] := 39;
  AssertFalse(OpusParsePart(@B[0], 40, True, Pk, Used));
  { the length of the whole from its first bytes }
  B[0] := $FB;
  B[1] := 3;
  AssertEquals(2880, OpusHeadSamples(@B[0], 40));
  B[0] := $08;
  AssertEquals(960, OpusHeadSamples(@B[0], 1));
end;

{ The file as the reader hands it out, whatever its pages say }
function TTestOpusFile.ReadPlain(const AFile: TBytes; out ADrifts: Integer): TBytes;
var
  R: TOpusReader;
  N, Total: Integer;
begin
  Result := nil;
  R := TOpusReader.CreateOnStream(StreamOf(AFile));
  try
    SetLength(Result, R.TotalFrames * 3 * R.Channels);
    Total := 0;
    while Total < Length(Result) do
    begin
      N := R.ReadData(@Result[Total], Min(Length(Result) - Total, 30000));
      if N <= 0 then Break;
      Inc(Total, N);
    end;
    SetLength(Result, Total);
    ADrifts := R.PositionDrifts;
  finally
    R.Free;
  end;
end;

{ A page whose position is one no file can have counts as a page without a
  position: the file plays as it does without that number }
procedure TTestOpusFile.APagePositionNearTheLargestNumberRaisesNothing;
var
  Good, F, Pcm, V, Buf: TBytes;
  Starts: TBoundArray;
  Ch, Damaged, Drifts, K, Page, Got: Integer;
  Huge, Total: Int64;
  R: TVorbisReader;
begin
  Good := ReadAll(LongFile, Ch, Damaged);
  Huge := NtoLE(High(Int64) - 3);
  for K := 0 to 1 do
  begin
    F := LongFile;
    Starts := PageStarts(F);
    { the first page with sound, and one in the middle }
    if K = 0 then Page := 2 else Page := Length(Starts) div 2;
    Move(Huge, F[Starts[Page] + 6], 8);
    FixChecksums(F);
    Pcm := ReadPlain(F, Drifts);
    AssertEquals(Format('page %d: the length', [Page]), Length(Good), Length(Pcm));
    AssertTrue(Format('page %d: the sound of the file without that number', [Page]),
      CompareByte(Good[0], Pcm[0], Length(Good)) = 0);
  end;
  { the same in a Vorbis file }
  V := Fixture(VORBIS_L_B64);
  Starts := PageStarts(V);
  Move(Huge, V[Starts[Length(Starts) div 2] + 6], 8);
  FixChecksums(V);
  Buf := nil;
  SetLength(Buf, 60000);
  Total := 0;
  R := TVorbisReader.CreateOnStream(StreamOf(V));
  try
    repeat
      Got := R.ReadData(@Buf[0], Length(Buf));
      Inc(Total, Got);
    until Got <= 0;
    AssertEquals('the Vorbis file plays to its length', Int64(VORBIS_L_FRAMES) * 6, Total);
    AssertEquals('and nothing counts as damaged', 0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

{ A page in the middle that says a position far behind the end of the file
  is counted as a page that disagrees; the sound goes on as the packets say }
procedure TTestOpusFile.APositionFarAheadDropsNoSound;
var
  Good, F, Pcm: TBytes;
  Starts: TBoundArray;
  Ch, Damaged, Drifts: Integer;
  Far: Int64;
begin
  Good := ReadAll(LongFile, Ch, Damaged);
  F := LongFile;
  Starts := PageStarts(F);
  Far := NtoLE(Int64(5000000));
  Move(Far, F[Starts[Length(Starts) div 2] + 6], 8);
  FixChecksums(F);
  Pcm := ReadPlain(F, Drifts);
  AssertEquals('the whole length is handed out', Length(Good), Length(Pcm));
  AssertTrue('the sound of the good file', CompareByte(Good[0], Pcm[0], Length(Good)) = 0);
  AssertTrue('the page is counted', Drifts > 0);
end;

{ In a file whose pages say no position but the last, a seek far into the
  file passes over the packets in front and decodes the run-in alone - and
  gives the samples of a straight read }
procedure TTestOpusFile.ASeekWithoutPagePositionsDecodesOnlyTheRunIn;
var
  F, All, Buf: TBytes;
  Drifts, Got, I: Integer;
  Frames, At, Before: Int64;
  R: TOpusReader;
begin
  F := LongFile(False);
  All := ReadPlain(F, Drifts);
  Frames := Length(All) div 6;
  AssertEquals(Int64(25) * OPUS_A_FRAMES - PRESKIP, Frames);
  Buf := nil;
  SetLength(Buf, 1500 * 6);
  R := TOpusReader.CreateOnStream(StreamOf(F));
  try
    At := Frames - 20000;
    Before := R.PacketsDecoded;
    R.SeekFrame(At);
    Got := R.ReadData(@Buf[0], Length(Buf));
    AssertEquals(Length(Buf), Got);
    for I := 0 to Got - 1 do
      if Buf[I] <> All[At * 6 + I] then
        Fail(Format('byte %d is not that of the straight read', [I]));
    { a second of run-in is 50 packets, and 1500 frames two more }
    AssertTrue('packets decoded for the seek: ' + IntToStr(R.PacketsDecoded - Before),
      R.PacketsDecoded - Before < 70);
  finally
    R.Free;
  end;
end;

{ ---- TTestOpusInProgram ---- }

procedure TTestOpusInProgram.AnOpusFileIsAMusicFile;
begin
  AssertTrue(IsValidMusicFile('C:\Music\a.opus'));
  AssertTrue(IsValidMusicFile('C:\Music\A.OPUS'));
  AssertTrue(IsOggFile('a.Opus'));
  AssertFalse(IsOggFile('a.opus.txt'));
  AssertTrue('a lossy format', IsLossyFile('a.opus'));
  AssertEquals('OPUS', FormatNameOf('a.opus'));
  AssertEquals('OGG', FormatNameOf('a.ogg'));
  AssertTrue('the scanner lists it', Pos('.opus,', FILE_VALID_EXTS) > 0);
  AssertTrue('the file dialog shows it', Pos('*.opus;', DIALOG_FILTER_AUDIO_FILES) > 0);
end;

procedure TTestOpusInProgram.TheContentDecidesNotTheName;
var
  Dir: string;
  S: TAudioSource;
  C: TPlayThreadConfig;
  InRate, OutRate, Bits: Integer;
  Makeup: Double;
begin
  Dir := CreateTestDir;
  try
    WriteFileBytes(Dir + 'a.opus', BytesOf(OPUS_A_B64));
    WriteFileBytes(Dir + 'opus.ogg', BytesOf(OPUS_A_B64));
    WriteFileBytes(Dir + 'vorbis.opus', BytesOf(VORBIS_A_B64));
    WriteFileBytes(Dir + 'six.oga', BytesOf(OPUS_M_B64));
    AssertTrue(OggHoldsOpus(Dir + 'a.opus'));
    AssertTrue(OggHoldsOpus(Dir + 'opus.ogg'));
    AssertFalse(OggHoldsOpus(Dir + 'vorbis.opus'));
    AssertFalse('a file that is not there', OggHoldsOpus(Dir + 'none.opus'));
    S := CreatePcmFileSource(Dir + 'a.opus');
    try
      AssertTrue('the source of an Opus file', S is TOpusSource);
      AssertEquals(48000, Integer(S.GetSampleRate));
      AssertEquals(2, Integer(S.GetChannels));
      AssertEquals(24, Integer(S.GetBitsPerSample));
      AssertEquals('as long as the pages say, less the run-in', 14400 / 48000, S.GetDuration, 1e-9);
      AssertTrue('two channels: the count says what they are', S.ChannelRoles = nil);
    finally
      S.Free;
    end;
    S := CreatePcmFileSource(Dir + 'opus.ogg');
    try
      AssertTrue('Opus under the name of an Ogg file', S is TOpusSource);
    finally
      S.Free;
    end;
    S := CreatePcmFileSource(Dir + 'vorbis.opus');
    try
      AssertTrue('Vorbis under the name of an Opus file', S is TVorbisSource);
    finally
      S.Free;
    end;
    S := CreatePcmFileSource(Dir + 'six.oga');
    try
      AssertEquals(6, Integer(S.GetChannels));
      AssertEquals(6, Length(S.ChannelRoles));
      AssertTrue('the centre second, the bass channel last',
        (S.ChannelRoles[1] = chCentre) and (S.ChannelRoles[5] = chLfe));
    finally
      S.Free;
    end;
    C := Default(TPlayThreadConfig);
    S := CreateSourceFor(C, 0, nil, Dir + 'six.oga', InRate, OutRate);
    try
      AssertEquals('the chain is stereo', 2, Integer(S.GetChannels));
      AssertEquals('mixed from six channels', 6, DownmixOf(S, Bits, Makeup));
      AssertEquals(48000, InRate);
    finally
      S.Free;
    end;
  finally
    RemoveTestDir(Dir);
  end;
end;

procedure TTestOpusInProgram.TheTagsSayLengthRateAndBitRate;
var
  Dir: string;
  M: TAudioMetadata;
  K: Integer;
const
  NAMES: array[0..1] of string = ('a.opus', 'a.ogg');
begin
  Dir := CreateTestDir;
  try
    for K := 0 to 1 do
    begin
      WriteFileBytes(Dir + NAMES[K], BytesOf(OPUS_A_B64));
      M := ReadTrackMetadata(Dir + NAMES[K], False);
      AssertEquals(NAMES[K] + ': 48 kHz', 48000, M.SampleRate);
      AssertEquals(NAMES[K] + ': two channels', 2, M.Channels);
      AssertEquals(NAMES[K] + ': a lossy file has no bit depth', 0, M.BitDepth);
      AssertEquals(NAMES[K] + ': 0.3 s', '0:00', M.DurationStr);
      AssertTrue(NAMES[K] + ': a bit rate: ' + IntToStr(M.BitrateKbps), (M.BitrateKbps > 60) and (M.BitrateKbps < 400));
    end;
  finally
    RemoveTestDir(Dir);
  end;
end;

{ ---- TTestPlaybackOpus ---- }

function TTestPlaybackOpus.Fixture(const AB64: string): TBytes;
begin
  Result := BytesOf(AB64);
end;

function TTestPlaybackOpus.Decoded(const AFile: string; out AChannels: Integer): TBytes;
var
  R: TOpusReader;
  N, Total: Integer;
begin
  Result := nil;
  R := TOpusReader.Create(AFile);
  try
    AChannels := R.Channels;
    SetLength(Result, R.TotalFrames * 3 * AChannels);
    Total := 0;
    while Total < Length(Result) do
    begin
      N := R.ReadData(@Result[Total], Length(Result) - Total);
      if N <= 0 then Break;
      Inc(Total, N);
    end;
    AssertEquals('the reader gives the whole file', Length(Result), Total);
    AssertEquals(0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestPlaybackOpus.PlaysTheSamplesOfTheReader;
var
  Want, D: TBytes;
  Channels, I, Samples, V: Integer;
begin
  { Opus under the name of an Ogg file }
  WriteFileBytes(FDir + 'a.ogg', Fixture(OPUS_A_B64));
  Want := Decoded(FDir + 'a.ogg', Channels);
  AssertEquals(2, Channels);
  AssertEquals(FILE_A_FRAMES * 6, Length(Want));

  Play(FDir + 'a.ogg');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('At 48 kHz', 48000, Integer(FRecorder.Opens(0).Rate));
  D := FRecorder.Data;
  Samples := Length(Want) div 3;
  AssertTrue('All frames were played', Length(D) >= Samples * 4);
  // the 24-bit samples padded to the 32 bits of the device
  for I := 0 to Samples - 1 do
  begin
    V := Want[I * 3] or (Want[I * 3 + 1] shl 8) or (ShortInt(Want[I * 3 + 2]) * 65536);
    if PInteger(@D[I * 4])^ <> V * 256 then
      Fail(Format('Sample %d', [I]));
  end;
  CheckSilence('After the last frame', D, Int64(Samples) * 4, Length(D));
end;

procedure TTestPlaybackOpus.SixChannelsAreMixedAsAWavFileOfTheSameChannels;
const
  // where each channel of a WAV file (left, right, centre, bass, the two
  // surrounds) lies in an Opus file (left, centre, right, the two
  // surrounds, bass)
  FROM_OPUS: array[0..5] of Integer = (0, 2, 1, 5, 3, 4);
var
  Six, Wav, A, B: TBytes;
  Channels, Frames, F, Ch, I: Integer;
  Loud: Boolean;
begin
  WriteFileBytes(FDir + 'six.opus', Fixture(OPUS_M_B64));
  Six := Decoded(FDir + 'six.opus', Channels);
  AssertEquals(6, Channels);
  Frames := Length(Six) div 18;
  AssertEquals(FILE_M_FRAMES, Frames);
  Wav := nil;
  SetLength(Wav, Length(Six));
  for F := 0 to Frames - 1 do
    for Ch := 0 to 5 do
      Move(Six[(F * 6 + FROM_OPUS[Ch]) * 3], Wav[(F * 6 + Ch) * 3], 3);
  WriteWavData(FDir + 'six.wav', 48000, 24, 6, Wav);

  Play(FDir + 'six.opus');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('Stereo goes out', 2, Integer(FRecorder.Opens(0).Channels));
  A := Copy(FRecorder.Data, 0, Frames * 8);
  AssertEquals('All frames were played', Frames * 8, Length(A));
  Restart;
  Play(FDir + 'six.wav');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  B := Copy(FRecorder.Data, 0, Frames * 8);
  AssertEquals(Length(A), Length(B));
  Loud := False;
  for I := 0 to Frames * 2 - 1 do
  begin
    if PInteger(@A[I * 4])^ <> PInteger(@B[I * 4])^ then
      Fail(Format('Sample %d of the mix differs: %d and %d', [I, PInteger(@A[I * 4])^, PInteger(@B[I * 4])^]));
    if Abs(PInteger(@A[I * 4])^) > 1 shl 20 then Loud := True;
  end;
  AssertTrue('The mix holds sound', Loud);
  // left and right of this file differ, so a swapped pair would show
  Loud := False;
  for I := 0 to Frames - 1 do
    if PInteger(@A[I * 8])^ <> PInteger(@A[I * 8 + 4])^ then Loud := True;
  AssertTrue('Left and right are not the same signal', Loud);
end;

initialization
  RegisterTest(TTestOpusFile);
  RegisterTest(TTestOpusInProgram);
  RegisterTest(TTestPlaybackOpus);

end.
