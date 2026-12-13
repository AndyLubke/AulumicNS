{ =============================================================================
  AulumicNS tests - TestVorbis
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Ogg Vorbis: the decoder gives the samples the fixtures were checked with,
  whatever the size of the reads; the length is the one the pages name, with
  the start and the end cut where they say; a seek gives the samples of a
  straight read, also where packets run over pages; sound that is lost is
  silence of its length; streams that are not decoded are refused by name;
  and damaged packets raise nothing but the decoder's own errors. Every file
  is in memory.
  =============================================================================}
unit TestVorbis;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestVorbis = class(TTestCase)
  private
    function Fixture(const AB64: string): TBytes;
    function ReadAll(const AFile: TBytes; out AFrames: Int64; out AChannels: Integer;
      AChunkFrames: Integer = 4096; ADamaged: PInteger = nil): TBytes;
    { The file's packets in pages written anew: every position moved by
      AShift, the end cut by ACutEnd samples, at most AMaxSegs segments a
      page, the sound packet ABadPacket (counted from 0) replaced by one
      that cannot be decoded }
    function Repage(const AFile: TBytes; AShift, ACutEnd: Int64; AMaxSegs: Integer;
      ABadPacket: Integer = -1): TBytes;
    { The file in pages laid out so that one page holds nothing but the end
      of a packet and the sound behind it is one long page - all of it, or
      (ALastAlone) all but the last three packets }
    function WithATailPage(const AFile: TBytes; ALastAlone: Boolean): TBytes;
    procedure CheckFixture(const AName, AB64: string; AHash: QWord; AFrames: Int64;
      ARate, AChannels: Integer);
    procedure CheckSeeks(const AName: string; const AFile: TBytes; AStep: Integer);
    procedure DamageRounds(const AName, AB64: string; ARounds: Integer; ASetupOnly: Boolean);
  published
    procedure TheFastTransformIsTheOneTheFormatDefines;
    procedure TheFixturesDecodeToTheirSamples;
    procedure TheSizeOfTheReadsDoesNotChangeTheSamples;
    procedure ASeekGivesTheSamplesOfAStraightRead;
    procedure ASeekWorksWherePacketsRunOverPages;
    procedure ASeekWorksWhereAPageHoldsOnlyTheEndOfAPacket;
    procedure TheLastPagesPositionCutsTheEnd;
    procedure AFirstPageBelowItsSamplesCutsTheStart;
    procedure AStreamThatBeginsLaterIsPlayedWhole;
    procedure ALostPageIsSilenceOfItsLength;
    procedure APacketThatCannotBeDecodedIsSilenceOfItsLength;
    procedure SoundLostAtTheEndIsSilenceUpToTheEnd;
    procedure ALastPositionTheFileCannotHoldIsNotBelieved;
    procedure AFloorOfTheOldKindIsRefusedByName;
    procedure MoreThanEightChannelsAreRefusedByName;
    procedure AnOggFileWithoutVorbisIsRefusedByName;
    procedure DamagedSoundPacketsRaiseNothingElse;
    procedure ADamagedSetupRaisesNothingElse;
  end;

implementation

uses
  Math, base64, ALOgg, ALDecVorbis, ALReaderVorbis, TestOgg;

{$I VorbisFixtures.inc}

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

function StreamOf(const B: TBytes): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if Length(B) > 0 then
    Result.WriteBuffer(B[0], Length(B));
  Result.Position := 0;
end;

function BytesOf(S: TMemoryStream): TBytes;
begin
  Result := nil;
  SetLength(Result, S.Size);
  if S.Size > 0 then
    Move(S.Memory^, Result[0], S.Size);
end;

{ Where the pages of a sound Ogg file begin, and the end of the last }
function PageStarts(const B: TBytes): TBoundArray;
var
  At, N, Segs, Size, I: Integer;
begin
  Result := nil;
  At := 0;
  N := 0;
  while At + 27 <= Length(B) do
  begin
    if (B[At] <> Ord('O')) or (B[At + 1] <> Ord('g')) or (B[At + 2] <> Ord('g')) or
      (B[At + 3] <> Ord('S')) then
      Break;
    Segs := B[At + 26];
    Size := 27 + Segs;
    for I := 0 to Segs - 1 do
      Inc(Size, B[At + 27 + I]);
    SetLength(Result, N + 1);
    Result[N] := At;
    Inc(N);
    Inc(At, Size);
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

{ ---- helpers of the class ---- }

function TTestVorbis.Fixture(const AB64: string): TBytes;
var
  S: RawByteString;
begin
  S := DecodeStringBase64(AB64);
  Result := nil;
  SetLength(Result, Length(S));
  Move(S[1], Result[0], Length(S));
end;

function TTestVorbis.ReadAll(const AFile: TBytes; out AFrames: Int64; out AChannels: Integer;
  AChunkFrames: Integer; ADamaged: PInteger): TBytes;
var
  R: TVorbisReader;
  Buf: TBytes;
  Got, Len: Integer;
begin
  Result := nil;
  Buf := nil;
  Len := 0;
  R := TVorbisReader.CreateOnStream(StreamOf(AFile));
  try
    AChannels := R.Channels;
    SetLength(Buf, AChunkFrames * 3 * AChannels);
    SetLength(Result, R.TotalFrames * 3 * AChannels + Length(Buf));
    repeat
      Got := R.ReadData(@Buf[0], Length(Buf));
      if Got > 0 then
      begin
        AssertTrue('no more samples than the length says', Len + Got <= Length(Result));
        Move(Buf[0], Result[Len], Got);
        Inc(Len, Got);
      end;
    until Got <= 0;
    SetLength(Result, Len);
    AFrames := Len div (3 * AChannels);
    AssertEquals('the positions of the pages are the ones counted', 0, R.PositionDrifts);
    if ADamaged <> nil then
      ADamaged^ := R.DamagedFrames
    else
      AssertEquals('nothing was lost', 0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

function TTestVorbis.Repage(const AFile: TBytes; AShift, ACutEnd: Int64; AMaxSegs: Integer;
  ABadPacket: Integer): TBytes;
var
  Src: TOggReader;
  Dec: TVorbisDecoder;
  Pk: TOggPacket;
  Packets: array of TBytes;
  Ends: array of Int64;
  N, I, Block, Prev: Integer;
  Pos, TrueEnd, G: Int64;
  Target: TMemoryStream;
  Maker: TOggMaker;
  Bad: TBytes;
begin
  Packets := nil;
  Ends := nil;
  N := 0;
  Src := TOggReader.Create(StreamOf(AFile), True);
  try
    while Src.ReadPacket(Pk) do
    begin
      SetLength(Packets, N + 1);
      SetLength(Packets[N], Pk.Size);
      if Pk.Size > 0 then
        Move(Pk.Data^, Packets[N][0], Pk.Size);
      Inc(N);
    end;
    TrueEnd := Src.LastGranule;
  finally
    Src.Free;
  end;
  AssertTrue('the file has sound packets', N > 4);
  SetLength(Ends, N);
  Dec := TVorbisDecoder.Create;
  try
    Dec.ReadIdHeader(@Packets[0][0], Length(Packets[0]));
    Dec.ReadSetupHeader(@Packets[2][0], Length(Packets[2]));
    Pos := 0;
    Prev := 0;
    for I := 3 to N - 1 do
    begin
      Block := Dec.PacketBlock(@Packets[I][0], Length(Packets[I]));
      AssertTrue('a sound packet', Block > 0);
      if Prev > 0 then
        Inc(Pos, (Prev + Block) div 4);
      Prev := Block;
      Ends[I] := Pos;
    end;
  finally
    Dec.Free;
  end;

  Bad := nil;
  SetLength(Bad, 40);
  FillChar(Bad[0], 40, $FF);       // the first bit says: no sound packet
  Target := TMemoryStream.Create;
  Maker := TOggMaker.Create(Target, 9001, AMaxSegs);
  try
    Maker.Packet(Packets[0], 0);
    Maker.Flush;
    Maker.Packet(Packets[1], 0);
    Maker.Packet(Packets[2], 0);
    Maker.Flush;
    for I := 3 to N - 1 do
    begin
      G := Ends[I] + AShift;
      if I = N - 1 then
        G := Min(G, TrueEnd + AShift - ACutEnd);
      if I - 3 = ABadPacket then
        Maker.Packet(Bad, G, I = N - 1)
      else
        Maker.Packet(Packets[I], G, I = N - 1);
    end;
    Maker.Flush(True);
    Result := BytesOf(Target);
  finally
    Maker.Free;
    Target.Free;
  end;
end;

function TTestVorbis.WithATailPage(const AFile: TBytes; ALastAlone: Boolean): TBytes;
type
  TPageHead = array[0..26] of Byte;
var
  Src: TOggReader;
  Dec: TVorbisDecoder;
  Pk: TOggPacket;
  Packets: array of TBytes;
  Ends: array of Int64;
  N, I, X, Block, Prev, InPage: Integer;
  Pos, TrueEnd: Int64;
  Target: TMemoryStream;
  Segs, Body: TBytes;
  SegCount, BodyLen: Integer;
  Seq: Cardinal;

  procedure Add(const P: TBytes; AFrom, ACount: Integer; AEnds: Boolean);
  var
    Left, L: Integer;
  begin
    Move(P[AFrom], Body[BodyLen], ACount);
    Inc(BodyLen, ACount);
    Left := ACount;
    repeat
      L := Min(Left, 255);
      if (L < 255) and not AEnds then
        Break;
      Segs[SegCount] := L;
      Inc(SegCount);
      Left := Left - L;
    until L < 255;
  end;

  procedure Emit(AFlags: Byte; AGranule: Int64);
  var
    H: TPageHead;
    Page: TBytes;
    Crc: Cardinal;
    G: QWord;
  begin
    AssertTrue('a page takes at most 255 segments', (SegCount > 0) and (SegCount <= 255));
    H := Default(TPageHead);
    Move(PAnsiChar('OggS')^, H[0], 4);
    H[5] := AFlags;
    G := NtoLE(QWord(AGranule));
    Move(G, H[6], 8);
    PCardinal(@H[14])^ := NtoLE(Cardinal(777));
    PCardinal(@H[18])^ := NtoLE(Seq);
    H[26] := SegCount;
    Page := nil;
    SetLength(Page, 27 + SegCount + BodyLen);
    Move(H, Page[0], 27);
    Move(Segs[0], Page[27], SegCount);
    if BodyLen > 0 then
      Move(Body[0], Page[27 + SegCount], BodyLen);
    Crc := NtoLE(OggCrc(0, @Page[0], Length(Page)));
    Move(Crc, Page[22], 4);
    Target.WriteBuffer(Page[0], Length(Page));
    Inc(Seq);
    SegCount := 0;
    BodyLen := 0;
  end;

begin
  Packets := nil;
  Ends := nil;
  N := 0;
  Src := TOggReader.Create(StreamOf(AFile), True);
  try
    while Src.ReadPacket(Pk) do
    begin
      SetLength(Packets, N + 1);
      SetLength(Packets[N], Pk.Size);
      Move(Pk.Data^, Packets[N][0], Pk.Size);
      Inc(N);
    end;
    TrueEnd := Src.LastGranule;
  finally
    Src.Free;
  end;
  SetLength(Ends, N);
  Dec := TVorbisDecoder.Create;
  try
    Dec.ReadIdHeader(@Packets[0][0], Length(Packets[0]));
    Dec.ReadSetupHeader(@Packets[2][0], Length(Packets[2]));
    Pos := 0;
    Prev := 0;
    for I := 3 to N - 1 do
    begin
      Block := Dec.PacketBlock(@Packets[I][0], Length(Packets[I]));
      if Prev > 0 then
        Inc(Pos, (Prev + Block) div 4);
      Prev := Block;
      Ends[I] := Pos;
    end;
  finally
    Dec.Free;
  end;
  { the packet that is cut in two: the first of 256 bytes and more in the
    second half of the file }
  X := N div 2;
  while (X < N - 1) and (Length(Packets[X]) < 256) do
    Inc(X);
  AssertTrue('the fixture has a packet of more than 255 bytes in its second half',
    (X < N - 20) and (Length(Packets[X]) >= 256));

  Segs := nil;
  Body := nil;
  SetLength(Segs, 4096);
  SetLength(Body, Length(AFile) * 2);
  SegCount := 0;
  BodyLen := 0;
  Seq := 0;
  Target := TMemoryStream.Create;
  try
    Add(Packets[0], 0, Length(Packets[0]), True);
    Emit(2, 0);
    Add(Packets[1], 0, Length(Packets[1]), True);
    Add(Packets[2], 0, Length(Packets[2]), True);
    Emit(0, 0);
    InPage := 0;
    for I := 3 to X - 1 do
    begin
      Add(Packets[I], 0, Length(Packets[I]), True);
      Inc(InPage);
      if (InPage = 20) and (I < X - 1) then
      begin
        Emit(0, Ends[I]);
        InPage := 0;
      end;
    end;
    { the first 255 bytes of the packet end this page ... }
    Add(Packets[X], 0, 255, False);
    Emit(0, Ends[X - 1]);
    { ... its rest is a page of its own ... }
    Add(Packets[X], 255, Length(Packets[X]) - 255, True);
    Emit(1, Ends[X]);
    { ... and what is behind it is one long page, but for the last three
      packets }
    for I := X + 1 to N - 4 do
      Add(Packets[I], 0, Length(Packets[I]), True);
    if ALastAlone then
      Emit(0, Ends[N - 4]);
    for I := N - 3 to N - 1 do
      Add(Packets[I], 0, Length(Packets[I]), True);
    Emit(4, TrueEnd);
    Result := BytesOf(Target);
  finally
    Target.Free;
  end;
end;

procedure TTestVorbis.CheckFixture(const AName, AB64: string; AHash: QWord; AFrames: Int64;
  ARate, AChannels: Integer);
var
  R: TVorbisReader;
  Pcm: TBytes;
  Frames: Int64;
  Ch: Integer;
begin
  R := TVorbisReader.CreateOnStream(StreamOf(Fixture(AB64)));
  try
    AssertEquals(AName + ': sample rate', ARate, Integer(R.SampleRate));
    AssertEquals(AName + ': channels', AChannels, Integer(R.Channels));
    AssertEquals(AName + ': bits', 24, Integer(R.BitsPerSample));
    AssertEquals(AName + ': the length the pages name', AFrames, R.TotalFrames);
    AssertTrue(AName + ': a bit rate', R.BitrateKbps > 0);
  finally
    R.Free;
  end;
  Pcm := ReadAll(Fixture(AB64), Frames, Ch);
  AssertEquals(AName + ': samples read', AFrames, Frames);
  AssertEquals(AName + ': the samples', IntToHex(AHash, 16), IntToHex(Fnv(Pcm), 16));
end;

procedure TTestVorbis.CheckSeeks(const AName: string; const AFile: TBytes; AStep: Integer);
const
  LOOK = 700;
var
  R: TVorbisReader;
  All, Buf: TBytes;
  Frames, At: Int64;
  Ch, FrameBytes, Got, Want, K: Integer;
begin
  All := ReadAll(AFile, Frames, Ch);
  FrameBytes := 3 * Ch;
  Buf := nil;
  SetLength(Buf, LOOK * FrameBytes);
  R := TVorbisReader.CreateOnStream(StreamOf(AFile));
  try
    K := 0;
    { backwards and forwards in turn, the ends included }
    At := Frames;
    while At >= 0 do
    begin
      R.SeekFrame(At);
      Want := Integer(Min(Int64(LOOK), Frames - At)) * FrameBytes;
      Got := R.ReadData(@Buf[0], Length(Buf));
      AssertEquals(Format('%s: samples after a seek to %d', [AName, At]), Want, Got);
      if Got > 0 then
        AssertTrue(Format('%s: a seek to %d gives the samples of a straight read', [AName, At]),
          CompareMem(@Buf[0], @All[At * FrameBytes], Got));
      Inc(K);
      if K mod 2 = 0 then
      begin
        R.SeekFrame(Frames - At);
        Want := Integer(Min(Int64(LOOK), At)) * FrameBytes;
        Got := R.ReadData(@Buf[0], Length(Buf));
        AssertEquals(Format('%s: samples after a seek to %d', [AName, Frames - At]), Want, Got);
        if Got > 0 then
          AssertTrue(Format('%s: a seek to %d gives the samples of a straight read',
            [AName, Frames - At]), CompareMem(@Buf[0], @All[(Frames - At) * FrameBytes], Got));
      end;
      if (At > 0) and (At < AStep) then
        At := 0
      else
        Dec(At, AStep);
    end;
    AssertEquals(AName + ': the positions of the pages are the ones counted', 0, R.PositionDrifts);
  finally
    R.Free;
  end;
end;

{ ---- the tests ---- }

procedure TTestVorbis.TheFastTransformIsTheOneTheFormatDefines;
const
  SIZES: array[0..4] of Integer = (64, 128, 512, 2048, 8192);
var
  S, N, I: Integer;
  Src, Slow, Fast: array of Double;
  Seed: Cardinal;
  Worst: Double;
begin
  Seed := 99;
  for S := 0 to High(SIZES) do
  begin
    N := SIZES[S];
    Src := nil;
    Slow := nil;
    Fast := nil;
    SetLength(Src, N div 2);
    SetLength(Slow, N);
    SetLength(Fast, N);
    for I := 0 to N div 2 - 1 do
    begin
      {$push}{$R-}{$Q-}
      Seed := Seed * 1664525 + 1013904223;
      {$pop}
      Src[I] := (Integer(Seed shr 8) and $FFFF) / 32768.0 - 1.0;
    end;
    VorbisSlowTransform(Src, N, Slow);
    VorbisFastTransform(Src, N, Fast);
    Worst := 0;
    for I := 0 to N - 1 do
      if Abs(Slow[I] - Fast[I]) > Worst then
        Worst := Abs(Slow[I] - Fast[I]);
    AssertTrue(Format('block of %d: the largest difference is %g', [N, Worst]), Worst < 1e-9);
  end;
end;

procedure TTestVorbis.TheFixturesDecodeToTheirSamples;
begin
  CheckFixture('A', VORBIS_A_B64, VORBIS_A_HASH, VORBIS_A_FRAMES, 44100, 2);
  CheckFixture('B', VORBIS_B_B64, VORBIS_B_HASH, VORBIS_B_FRAMES, 8000, 1);
  CheckFixture('C', VORBIS_C_B64, VORBIS_C_HASH, VORBIS_C_FRAMES, 44100, 6);
  CheckFixture('D', VORBIS_D_B64, VORBIS_D_HASH, VORBIS_D_FRAMES, 44100, 2);
  CheckFixture('L', VORBIS_L_B64, VORBIS_L_HASH, VORBIS_L_FRAMES, 32000, 2);
end;

procedure TTestVorbis.TheSizeOfTheReadsDoesNotChangeTheSamples;
const
  CHUNKS: array[0..3] of Integer = (1, 7, 333, 100000);
var
  I, Ch: Integer;
  Frames: Int64;
begin
  for I := 0 to High(CHUNKS) do
    AssertEquals(Format('reads of %d samples', [CHUNKS[I]]), IntToHex(VORBIS_A_HASH, 16),
      IntToHex(Fnv(ReadAll(Fixture(VORBIS_A_B64), Frames, Ch, CHUNKS[I])), 16));
end;

procedure TTestVorbis.ASeekGivesTheSamplesOfAStraightRead;
begin
  CheckSeeks('L', Fixture(VORBIS_L_B64), 1777);
  CheckSeeks('A', Fixture(VORBIS_A_B64), 911);
  CheckSeeks('C', Fixture(VORBIS_C_B64), 1203);
  CheckSeeks('D', Fixture(VORBIS_D_B64), 1501);
end;

procedure TTestVorbis.ASeekWorksWherePacketsRunOverPages;
var
  Small: TBytes;
  Frames: Int64;
  Ch: Integer;
begin
  { one segment a page: every packet of 255 bytes and more runs over
    pages, and many pages complete no packet }
  Small := Repage(Fixture(VORBIS_A_B64), 0, 0, 1);
  AssertEquals('the same samples in other pages', IntToHex(VORBIS_A_HASH, 16),
    IntToHex(Fnv(ReadAll(Small, Frames, Ch)), 16));
  CheckSeeks('A, one segment a page', Small, 613);
  CheckSeeks('A, two segments a page', Repage(Fixture(VORBIS_A_B64), 0, 0, 2), 877);
  CheckSeeks('L, three segments a page', Repage(Fixture(VORBIS_L_B64), 0, 0, 3), 2909);
end;

procedure TTestVorbis.ASeekWorksWhereAPageHoldsOnlyTheEndOfAPacket;
var
  Odd: TBytes;
  Frames: Int64;
  Ch: Integer;
begin
  { a seek into the long last page lands on the page with the end of a
    packet: no packet in front of the first whole one, and no position
    named until the end of that long page }
  Odd := WithATailPage(Fixture(VORBIS_C_B64), True);
  AssertEquals('the same samples in other pages', IntToHex(VORBIS_C_HASH, 16),
    IntToHex(Fnv(ReadAll(Odd, Frames, Ch)), 16));
  CheckSeeks('C with a page that is the end of a packet', Odd, 307);
  { the long page as the last one: its position is the end of the music,
    which lies in front of the end of its last packet }
  CheckSeeks('C with a page that is the end of a packet, and one page behind it',
    WithATailPage(Fixture(VORBIS_C_B64), False), 29);
end;

procedure TTestVorbis.TheLastPagesPositionCutsTheEnd;
var
  Whole, Cut: TBytes;
  Frames: Int64;
  Ch: Integer;
begin
  Whole := ReadAll(Fixture(VORBIS_A_B64), Frames, Ch);
  Cut := ReadAll(Repage(Fixture(VORBIS_A_B64), 0, 1000, 40), Frames, Ch);
  AssertEquals('1000 samples fewer', VORBIS_A_FRAMES - 1000, Frames);
  AssertTrue('and the ones in front of them the same',
    CompareMem(@Whole[0], @Cut[0], Length(Cut)));
end;

procedure TTestVorbis.AFirstPageBelowItsSamplesCutsTheStart;
var
  Whole, Cut: TBytes;
  Frames: Int64;
  Ch: Integer;
begin
  Whole := ReadAll(Fixture(VORBIS_A_B64), Frames, Ch);
  Cut := ReadAll(Repage(Fixture(VORBIS_A_B64), -500, 0, 40), Frames, Ch);
  AssertEquals('500 samples fewer', VORBIS_A_FRAMES - 500, Frames);
  AssertTrue('the first 500 are the ones left out',
    CompareMem(@Whole[500 * 3 * Ch], @Cut[0], Length(Cut)));
  CheckSeeks('A without its first 500 samples', Repage(Fixture(VORBIS_A_B64), -500, 0, 40), 1009);
end;

procedure TTestVorbis.AStreamThatBeginsLaterIsPlayedWhole;
var
  Moved: TBytes;
  Frames: Int64;
  Ch: Integer;
begin
  Moved := Repage(Fixture(VORBIS_A_B64), 123456, 0, 40);
  AssertEquals('the same samples', IntToHex(VORBIS_A_HASH, 16),
    IntToHex(Fnv(ReadAll(Moved, Frames, Ch)), 16));
  CheckSeeks('A, beginning at 123456', Moved, 1013);
end;

procedure TTestVorbis.ALostPageIsSilenceOfItsLength;
var
  Good, Hurt, Whole, Pcm: TBytes;
  Starts: TBoundArray;
  Frames: Int64;
  Ch, Damaged, Page, I, FrameBytes, Zeros, Streak, Same: Integer;
begin
  { in pages of at most twenty segments: a few packets each }
  Good := Repage(Fixture(VORBIS_L_B64), 0, 0, 20);
  Whole := ReadAll(Good, Frames, Ch);
  Starts := PageStarts(Good);
  AssertTrue('the fixture has pages enough', Length(Starts) > 8);
  Page := Length(Starts) div 2;
  Hurt := Copy(Good);
  Hurt[Starts[Page] + 60] := Hurt[Starts[Page] + 60] xor $55;

  Pcm := ReadAll(Hurt, Frames, Ch, 4096, @Damaged);
  FrameBytes := 3 * Ch;
  AssertEquals('the length stays', VORBIS_L_FRAMES, Frames);
  AssertEquals('one place is counted', 1, Damaged);
  { a second in front and a second behind are untouched }
  AssertTrue('the start is the same', CompareMem(@Whole[0], @Pcm[0], 32000 * FrameBytes));
  AssertTrue('the end is the same', CompareMem(@Whole[Length(Whole) - 32000 * FrameBytes],
    @Pcm[Length(Pcm) - 32000 * FrameBytes], 32000 * FrameBytes));
  { in between: silence where the page was, and nothing else changed }
  Zeros := 0;
  Streak := 0;
  Same := 0;
  for I := 0 to Frames - 1 do
    if CompareMem(@Whole[I * FrameBytes], @Pcm[I * FrameBytes], FrameBytes) then
    begin
      Inc(Same);
      Streak := 0;
    end
    else
    begin
      Inc(Streak);
      if Streak > Zeros then
        Zeros := Streak;
    end;
  AssertTrue(Format('a run of %d changed samples', [Zeros]), (Zeros > 1000) and (Zeros < 32000));
  AssertTrue('everything else is as it was', Same >= Frames - Zeros - 64);
end;

procedure TTestVorbis.APacketThatCannotBeDecodedIsSilenceOfItsLength;
var
  Whole, Pcm: TBytes;
  Frames: Int64;
  Ch, Damaged, FrameBytes, I, Changed: Integer;
begin
  Whole := ReadAll(Fixture(VORBIS_L_B64), Frames, Ch);
  Pcm := ReadAll(Repage(Fixture(VORBIS_L_B64), 0, 0, 30, 300), Frames, Ch, 4096, @Damaged);
  FrameBytes := 3 * Ch;
  AssertEquals('the length stays', VORBIS_L_FRAMES, Frames);
  AssertEquals('one place is counted', 1, Damaged);
  Changed := 0;
  for I := 0 to Frames - 1 do
    if not CompareMem(@Whole[I * FrameBytes], @Pcm[I * FrameBytes], FrameBytes) then
      Inc(Changed);
  AssertTrue(Format('%d samples changed', [Changed]), (Changed > 100) and (Changed < 16000));
end;

procedure TTestVorbis.SoundLostAtTheEndIsSilenceUpToTheEnd;
var
  Good, Hurt, Whole, Pcm: TBytes;
  Starts: TBoundArray;
  Frames: Int64;
  Ch, Damaged, Page, FrameBytes, I: Integer;
  Quiet: Boolean;
begin
  { the page before the last is lost: the last page names the end of the
    music, not a place to go on from }
  Good := Repage(Fixture(VORBIS_L_B64), 0, 0, 20);
  Whole := ReadAll(Good, Frames, Ch);
  Starts := PageStarts(Good);
  Page := High(Starts) - 2;
  Hurt := Copy(Good);
  Hurt[Starts[Page] + 60] := Hurt[Starts[Page] + 60] xor $55;
  Pcm := ReadAll(Hurt, Frames, Ch, 4096, @Damaged);
  FrameBytes := 3 * Ch;
  AssertEquals('the length stays', VORBIS_L_FRAMES, Frames);
  AssertEquals('one place is counted', 1, Damaged);
  AssertTrue('the start is the same', CompareMem(@Whole[0], @Pcm[0], 4 * 32000 * FrameBytes));
  Quiet := True;
  for I := Length(Pcm) - 500 * FrameBytes to High(Pcm) do
    if Pcm[I] <> 0 then
      Quiet := False;
  AssertTrue('and the end is silence', Quiet);
end;

{ A last page that names a position far beyond what the file's packets can
  hold: the length is the one counted from the packets, a read ends there -
  also when sound was lost on the way -, and a seek near the end works }
procedure TTestVorbis.ALastPositionTheFileCannotHoldIsNotBelieved;
var
  B: TBytes;
  Starts: TBoundArray;
  Far: Int64;
  R: TVorbisReader;
  Buf: TBytes;
  Round_, Got: Integer;
  Total, Frames: Int64;
begin
  for Round_ := 0 to 1 do
  begin
    B := Repage(Fixture(VORBIS_L_B64), 0, 0, 8);
    Starts := PageStarts(B);
    AssertTrue('pages of sound', Length(Starts) > 8);
    Far := NtoLE(Int64(1) shl 62);
    Move(Far, B[Starts[High(Starts) - 1] + 6], 8);
    { the second round: a page in the middle is lost as well }
    if Round_ = 1 then
      B[Starts[Length(Starts) div 2] + 40] := B[Starts[Length(Starts) div 2] + 40] xor $FF;
    FixChecksums(B);
    if Round_ = 1 then
      B[Starts[Length(Starts) div 2] + 22] := B[Starts[Length(Starts) div 2] + 22] xor $FF;

    R := TVorbisReader.CreateOnStream(StreamOf(B));
    try
      Frames := R.TotalFrames;
      AssertTrue(Format('the length of the packets, not %d', [Frames]),
        (Frames >= VORBIS_L_FRAMES) and (Frames <= VORBIS_L_FRAMES + 8192));
      AssertEquals('the size of the samples', Frames * 6, R.DataSize);
      AssertTrue('a bit rate that can be', (R.BitrateKbps > 0) and (R.BitrateKbps < 2000));
      Buf := nil;
      SetLength(Buf, 60000);
      Total := 0;
      repeat
        Got := R.ReadData(@Buf[0], Length(Buf));
        if Got > 0 then Inc(Total, Got);
        AssertTrue('the read ends', Total <= (Frames + 1) * 6);
      until Got <= 0;
      AssertEquals('every frame of the length is handed out', Frames * 6, Total);
      if Round_ = 1 then
        AssertTrue('the lost page is counted', R.DamagedFrames > 0);
      R.SeekFrame(Frames - 100);
      Total := 0;
      repeat
        Got := R.ReadData(@Buf[0], Length(Buf));
        if Got > 0 then Inc(Total, Got);
      until Got <= 0;
      AssertEquals('the last hundred frames after a seek', 600, Total);
    finally
      R.Free;
    end;
  end;
end;

procedure TTestVorbis.AFloorOfTheOldKindIsRefusedByName;var
  Src: TOggReader;
  Pk: TOggPacket;
  Dec: TVorbisDecoder;
  Packet: TBytes;
  BitPos: Integer;
  Said: string;

  procedure Put(AValue: Cardinal; ABits: Integer);
  var
    I: Integer;
  begin
    for I := 0 to ABits - 1 do
    begin
      if ((AValue shr I) and 1) <> 0 then
        Packet[7 + BitPos div 8] := Packet[7 + BitPos div 8] or (1 shl (BitPos mod 8));
      Inc(BitPos);
    end;
  end;

begin
  { a setup with one code book of one entry, no time transform, and a
    first floor of type 0 }
  Packet := nil;
  SetLength(Packet, 40);
  Packet[0] := 5;
  Move(PAnsiChar('vorbis')^, Packet[1], 6);
  BitPos := 0;
  Put(0, 8);            // one code book
  Put($564342, 24);
  Put(1, 16);           // dimensions
  Put(1, 24);           // entries
  Put(0, 1);            // not ordered
  Put(0, 1);            // not sparse
  Put(0, 5);            // a code word of one bit
  Put(0, 4);            // no values
  Put(0, 6);            // one time transform
  Put(0, 16);
  Put(0, 6);            // one floor
  Put(0, 16);           // of type 0

  Said := '';
  Dec := TVorbisDecoder.Create;
  Src := TOggReader.Create(StreamOf(Fixture(VORBIS_A_B64)), True);
  try
    AssertTrue(Src.ReadPacket(Pk));
    Dec.ReadIdHeader(Pk.Data, Pk.Size);
    try
      Dec.ReadSetupHeader(@Packet[0], Length(Packet));
    except
      on E: EVorbisRefused do
        Said := E.Message;
    end;
    AssertTrue('refused by name: ' + Said, Pos('floor type 0', Said) > 0);
    AssertFalse('and not ready to decode', Dec.Ready);
  finally
    Src.Free;
    Dec.Free;
  end;
end;

procedure TTestVorbis.MoreThanEightChannelsAreRefusedByName;
var
  Src: TOggReader;
  Pk: TOggPacket;
  Dec: TVorbisDecoder;
  Id: TBytes;
  Said: string;
begin
  Said := '';
  Id := nil;
  Dec := TVorbisDecoder.Create;
  Src := TOggReader.Create(StreamOf(Fixture(VORBIS_A_B64)), True);
  try
    AssertTrue(Src.ReadPacket(Pk));
    SetLength(Id, Pk.Size);
    Move(Pk.Data^, Id[0], Pk.Size);
    Id[11] := 9;
    try
      Dec.ReadIdHeader(@Id[0], Length(Id));
    except
      on E: EVorbisRefused do
        Said := E.Message;
    end;
    AssertTrue('refused by name: ' + Said, Pos('more than eight channels', Said) > 0);
  finally
    Src.Free;
    Dec.Free;
  end;
end;

procedure TTestVorbis.AnOggFileWithoutVorbisIsRefusedByName;
var
  Target: TMemoryStream;
  Maker: TOggMaker;
  Head: TBytes;
  S: RawByteString;
  Said: string;
  R: TVorbisReader;
begin
  S := 'OpusHead'#1#2#0#0#$80#$BB#0#0#0#0#0;
  Head := nil;
  SetLength(Head, Length(S));
  Move(S[1], Head[0], Length(S));
  Target := TMemoryStream.Create;
  Maker := TOggMaker.Create(Target, 5, 20);
  try
    Maker.Packet(Head, 0);
    Maker.Flush(True);
  finally
    Maker.Free;
  end;
  Target.Position := 0;
  Said := '';
  R := nil;
  try
    try
      R := TVorbisReader.CreateOnStream(Target);
    except
      on E: EVorbisError do
        Said := E.Message;
    end;
    AssertTrue('refused, and what it holds is named: ' + Said, Pos('Opus', Said) > 0);
  finally
    R.Free;
  end;
end;

procedure TTestVorbis.DamageRounds(const AName, AB64: string; ARounds: Integer;
  ASetupOnly: Boolean);
var
  Good, Hurt, Buf: TBytes;
  Starts: TBoundArray;
  Round, Hits, I, At, Lo, Hi, Opened, Reads: Integer;
  Seed: Cardinal;
  R: TVorbisReader;

  function Next(AMod: Cardinal): Cardinal;
  begin
    {$push}{$R-}{$Q-}
    Seed := Seed * 1664525 + 1013904223;
    {$pop}
    Result := (Seed shr 8) mod AMod;
  end;

begin
  Good := Fixture(AB64);
  Starts := PageStarts(Good);
  Buf := nil;
  SetLength(Buf, 3 * 8 * 2048);
  Seed := 4242;
  Opened := 0;
  { the setup is in the second page; the sound from the third on }
  if ASetupOnly then
  begin
    Lo := Starts[1];
    Hi := Starts[2];
  end
  else
  begin
    Lo := Starts[2];
    Hi := Length(Good);
  end;
  for Round := 1 to ARounds do
  begin
    Hurt := Copy(Good);
    Hits := 1 + Integer(Next(6));
    for I := 1 to Hits do
    begin
      At := Lo + Integer(Next(Hi - Lo));
      case Next(3) of
        0: Hurt[At] := Byte(Next(256));
        1: Hurt[At] := Hurt[At] xor (1 shl Next(8));
      else
        Hurt[At] := $FF;
      end;
    end;
    { the pages get their checksums again, so that the damaged packets
      reach the decoder; a hit in a page's head makes the page another one
      or none }
    FixChecksums(Hurt);
    R := nil;
    try
      try
        R := TVorbisReader.CreateOnStream(StreamOf(Hurt));
        Inc(Opened);
        Reads := 0;
        while (R.ReadData(@Buf[0], Length(Buf)) > 0) and (Reads < 100000) do
          Inc(Reads);
        AssertTrue('an end is reached', Reads < 100000);
        R.SeekFrame(Next(Cardinal(Max(R.TotalFrames, 1))));
        R.ReadData(@Buf[0], Length(Buf));
        R.Seek(0.5);
        R.ReadData(@Buf[0], Length(Buf));
      except
        on EVorbisError do ;
        on EOggError do ;
        on E: Exception do
          Fail(Format('%s, round %d: %s: %s', [AName, Round, E.ClassName, E.Message]));
      end;
    finally
      R.Free;
    end;
  end;
  if not ASetupOnly then
    AssertTrue(Format('%s: most damaged files still open (%d of %d)', [AName, Opened, ARounds]),
      Opened > ARounds div 2);
end;

procedure TTestVorbis.DamagedSoundPacketsRaiseNothingElse;
begin
  DamageRounds('A', VORBIS_A_B64, 200, False);
  DamageRounds('C', VORBIS_C_B64, 80, False);
  DamageRounds('D', VORBIS_D_B64, 100, False);
end;

procedure TTestVorbis.ADamagedSetupRaisesNothingElse;
begin
  DamageRounds('A', VORBIS_A_B64, 300, True);
  DamageRounds('D', VORBIS_D_B64, 200, True);
end;

initialization
  RegisterTest(TTestVorbis);

end.
