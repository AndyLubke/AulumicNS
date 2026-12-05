unit TestMp3;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestMp3
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  MP3 files.

  The decoder (ALDecMp3) and the reader (TMp3Reader) with two files made by
  another encoder: the samples are held by their hash, the length must be the
  number of samples the file was made from (what the encoder added at the
  start and the end is cut off), every read size gives the same samples, and
  a seek continues with exactly the samples a straight read gives there.

  Around the sound: tags before and behind it are no sound, also when they
  hold bytes that look like a frame; a file without the header frame of its
  encoder; a frame that cannot be decoded is silence of its length; MPEG
  Layer II and files without any frame are refused by name.

  The engine and the library: the names, the source factory, what the
  library reads, a track played to its end.

  Saving tags (TTestMp3Tags): one field is changed and everything else must
  still be there - the sound and whatever lies around it byte for byte (a
  second tag at the start, Lyrics3, APE and ID3v1 at the end), the other
  fields; the tag in the room of the old one; a file without a tag and one
  with ID3v1 only; and the files that are not rewritten.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestMp3 = class(TTestCase)
  private
    FDir: string;
    function ErrorOf(const AFile: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AFileOfAnotherEncoderIsDecoded;
    procedure TheLengthIsWhatTheFileWasMadeFrom;
    procedure OddReadSizesGiveTheSameSamples;
    procedure ASeekContinuesWithTheSameSamples;
    procedure AFileWithErrorProtectionIsCutAsItsHeaderFrameSays;
    procedure ASeekAtAVeryLowBitRateGivesTheSameSamples;
    procedure APaddingBelowTheDecoderDelayLosesNoSample;
    procedure TagsAroundTheSoundAreNoSound;
    procedure WithoutAHeaderFrameOnlyTheDecoderDelayIsCut;
    procedure ADamagedFrameIsSilenceOfItsLength;
    procedure LayerTwoAndFilesWithoutFramesAreRefused;
    procedure TheHeaderOfAFrame;
    procedure TheNamesOfMp3Files;
    procedure TheFactoryBuildsItsSource;
    procedure TheLibraryReadsItsProperties;
  end;

  TTestMp3Tags = class(TTestCase)
  private
    FDir: string;
    // Sets the title and saves; True when saved
    function SetTitle(const AFile, ATitle: string): Boolean;
    function Title(const AFile: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ASaveKeepsTheSoundAndEverythingAroundIt;
    procedure TheTagTakesTheRoomOfTheOldOne;
    procedure AFileWithoutATagGetsOne;
    procedure AnId3v1TagStaysWhereItIs;
    procedure TheTextOfAnId3v1TagIsCopiedAsItsBytes;
    procedure ASaveWithoutAChangeKeepsEveryByteOfTheSound;
    procedure FilesThatAreNotRewritten;
    procedure ADamagedTagIsRepairedAndPutBack;
  end;

  TTestPlaybackMp3 = class(TPlaybackTestBase)
  published
    procedure PlaysToItsEnd;
  end;

implementation

uses
  Math, base64, ALReaders, ALReaderMP3, ALDecMp3, ALSourceFactory, ALMetadata,
  uAudioUtils, uAppStrings, AudioTag, baseTag, tag_id3v2, TestHelpers;

{$I Mp3Fixtures.inc}

const
  FIXB_FRAMES = 14;      // sound frames of fixture B
  FIXB_SPF    = 576;

function BytesOf(const S: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

function FixA: TBytes;
begin
  Result := BytesOf(DecodeStringBase64(MP3_FIXA_B64));
end;

function FixB: TBytes;
begin
  Result := BytesOf(DecodeStringBase64(MP3_FIXB_B64));
end;

function FnvOf(const AData: TBytes): QWord;
var
  I: Integer;
begin
  Result := QWord($CBF29CE484222325);
  {$push}{$Q-}{$R-}
  for I := 0 to High(AData) do
    Result := (Result xor AData[I]) * QWord($100000001B3);
  {$pop}
end;

function ReadAll(AReader: TMp3Reader; AChunk: Integer): TBytes;
var
  Got, Total: Integer;
begin
  Result := nil;
  Total := 0;
  repeat
    SetLength(Result, Total + AChunk);
    Got := AReader.ReadData(@Result[Total], AChunk);
    if Got > 0 then Inc(Total, Got);
  until Got <= 0;
  SetLength(Result, Total);
end;

function Decoded(const AFile: string; AChunk: Integer = 64 * 1024): TBytes;
var
  R: TMp3Reader;
begin
  R := TMp3Reader.Create(AFile);
  try
    Result := ReadAll(R, AChunk);
  finally
    R.Free;
  end;
end;

function Joined(const A, B: TBytes): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(A) + Length(B));
  if Length(A) > 0 then Move(A[0], Result[0], Length(A));
  if Length(B) > 0 then Move(B[0], Result[Length(A)], Length(B));
end;

function SameBytes(const A, B: TBytes; AFromA, AFromB, ACount: Integer): Boolean;
begin
  Result := (AFromA + ACount <= Length(A)) and (AFromB + ACount <= Length(B)) and
            ((ACount = 0) or CompareMem(@A[AFromA], @B[AFromB], ACount));
end;

{ TTestMp3 }

procedure TTestMp3.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestMp3.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestMp3.ErrorOf(const AFile: string): string;
var
  R: TMp3Reader;
begin
  Result := '';
  try
    R := TMp3Reader.Create(AFile);
    R.Free;
  except
    on E: Exception do
      Result := E.Message;
  end;
end;

procedure TTestMp3.AFileOfAnotherEncoderIsDecoded;
var
  R: TMp3Reader;
  D: TBytes;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  R := TMp3Reader.Create(FDir + 'a.mp3');
  try
    AssertEquals(2, Integer(R.Channels));
    AssertEquals(24, Integer(R.BitsPerSample));
    AssertEquals(44100, Integer(R.SampleRate));
    D := ReadAll(R, 64 * 1024);
    AssertTrue('The samples as they were when the decoder was checked against another one: ' +
      IntToHex(FnvOf(D), 16), FnvOf(D) = MP3_FIXA_HASH);
    AssertEquals('At the end', 1.0, R.GetProgress, 0.0001);
  finally
    R.Free;
  end;

  // MPEG-2, mono, a constant bit rate
  WriteFileBytes(FDir + 'b.mp3', FixB);
  R := TMp3Reader.Create(FDir + 'b.mp3');
  try
    AssertEquals(1, Integer(R.Channels));
    AssertEquals(22050, Integer(R.SampleRate));
    D := ReadAll(R, 64 * 1024);
    AssertTrue('The samples of the second file: ' + IntToHex(FnvOf(D), 16), FnvOf(D) = MP3_FIXB_HASH);
  finally
    R.Free;
  end;
end;

procedure TTestMp3.TheLengthIsWhatTheFileWasMadeFrom;
var
  R: TMp3Reader;
  D: TBytes;
  I, Loud: Integer;
  V: Integer;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  R := TMp3Reader.Create(FDir + 'a.mp3');
  try
    AssertEquals('The samples the file was made from', Int64(MP3_FIXA_FRAMES), R.TotalFrames);
    AssertEquals(Int64(MP3_FIXA_FRAMES) * 6, R.DataSize);
    D := ReadAll(R, 4096);
    AssertEquals(MP3_FIXA_FRAMES * 6, Length(D));
  finally
    R.Free;
  end;
  // the tone starts with the first sample: no silence of the encoder before it
  Loud := 0;
  for I := 0 to 63 do
  begin
    V := D[I * 6] or (D[I * 6 + 1] shl 8) or (ShortInt(D[I * 6 + 2]) shl 16);
    if Abs(V) > 200000 then Inc(Loud);
  end;
  AssertTrue('Sound within the first 64 samples', Loud > 0);
end;

procedure TTestMp3.OddReadSizesGiveTheSameSamples;
var
  D: TBytes;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  D := Decoded(FDir + 'a.mp3', 6 * 97 + 5);
  AssertTrue('Small reads that are no whole frames', FnvOf(D) = MP3_FIXA_HASH);
  D := Decoded(FDir + 'a.mp3', 6);
  AssertTrue('One frame at a time', FnvOf(D) = MP3_FIXA_HASH);
end;

procedure TTestMp3.ASeekContinuesWithTheSameSamples;
var
  R: TMp3Reader;
  Full, D: TBytes;
  Target, Step: Integer;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  Full := Decoded(FDir + 'a.mp3');
  R := TMp3Reader.Create(FDir + 'a.mp3');
  try
    // to many places, forwards and backwards: always the samples a straight
    // read gives there, bit for bit
    for Step := 1 to 12 do
    begin
      R.Seek(((Step * 7) mod 13) / 13);
      Target := Round(((Step * 7) mod 13) / 13 * MP3_FIXA_FRAMES);
      D := ReadAll(R, 4096);
      AssertEquals(Format('Step %d: what is left', [Step]), (MP3_FIXA_FRAMES - Target) * 6, Length(D));
      AssertTrue(Format('Step %d: the same samples', [Step]), SameBytes(Full, D, Target * 6, 0, Length(D)));
    end;
    R.Seek(0.0);
    AssertTrue('Back at the start', FnvOf(ReadAll(R, 4096)) = MP3_FIXA_HASH);
    R.Seek(1.0);
    AssertEquals('Nothing behind the end', 0, Length(ReadAll(R, 4096)));
  finally
    R.Free;
  end;
end;

procedure TTestMp3.AFileWithErrorProtectionIsCutAsItsHeaderFrameSays;
var
  R: TMp3Reader;
  C, D: TBytes;
  I, Loud, V: Integer;
begin
  C := BytesOf(DecodeStringBase64(MP3_FIXC_B64));
  AssertEquals('The first frame says it carries a checksum', 0, C[1] and 1);
  WriteFileBytes(FDir + 'c.mp3', C);
  R := TMp3Reader.Create(FDir + 'c.mp3');
  try
    AssertEquals('The samples the file was made from', Int64(MP3_FIXC_FRAMES), R.TotalFrames);
    D := ReadAll(R, 4096);
    AssertEquals(MP3_FIXC_FRAMES * 6, Length(D));
  finally
    R.Free;
  end;
  // the tone starts with the first sample: the header frame is no sound
  Loud := 0;
  for I := 0 to 63 do
  begin
    V := D[I * 6] or (D[I * 6 + 1] shl 8) or (ShortInt(D[I * 6 + 2]) shl 16);
    if Abs(V) > 200000 then Inc(Loud);
  end;
  AssertTrue('Sound within the first 64 samples', Loud > 0);
  AssertTrue('The samples as they were when the decoder was checked against another one: ' +
    IntToHex(FnvOf(D), 16), FnvOf(D) = MP3_FIXC_HASH);
end;

procedure TTestMp3.ASeekAtAVeryLowBitRateGivesTheSameSamples;
var
  R: TMp3Reader;
  Full, D: TBytes;
  Total, Target, Step: Integer;
begin
  // frames of 26 bytes, of which 13 are sound: a frame leans on up to twenty
  // frames before it
  WriteFileBytes(FDir + 'd.mp3', BytesOf(DecodeStringBase64(MP3_FIXD_B64)));
  Full := Decoded(FDir + 'd.mp3');
  AssertTrue('The samples as they were when the decoder was checked against another one: ' +
    IntToHex(FnvOf(Full), 16), FnvOf(Full) = MP3_FIXD_HASH);
  R := TMp3Reader.Create(FDir + 'd.mp3');
  try
    AssertEquals(1, Integer(R.Channels));
    AssertEquals(22050, Integer(R.SampleRate));
    Total := R.TotalFrames;
    AssertEquals('Every frame, less the delay of the decoder',
      MP3_FIXD_SOUND_FRAMES * 576 - MP3_DECODER_DELAY, Total);
    AssertEquals(Total * 3, Length(Full));
    for Step := 1 to 40 do
    begin
      R.Seek(((Step * 17) mod 41) / 41);
      Target := Round(((Step * 17) mod 41) / 41 * Total);
      D := ReadAll(R, 4096);
      AssertEquals(Format('Step %d: what is left', [Step]), (Total - Target) * 3, Length(D));
      AssertTrue(Format('Step %d (sample %d): the same samples', [Step, Target]),
        SameBytes(Full, D, Target * 3, 0, Length(D)));
    end;
  finally
    R.Free;
  end;
end;

// Where the header frame of AData keeps the encoder's delay and padding: two
// numbers of 12 bits in three bytes (-1: no such frame)
function DelayBytesAt(const AData: TBytes): Integer;
var
  I, Flags: Integer;
begin
  Result := -1;
  for I := 0 to Length(AData) - 160 do
    if ((AData[I] = Ord('X')) and (AData[I + 1] = Ord('i')) and (AData[I + 2] = Ord('n')) and (AData[I + 3] = Ord('g'))) or
       ((AData[I] = Ord('I')) and (AData[I + 1] = Ord('n')) and (AData[I + 2] = Ord('f')) and (AData[I + 3] = Ord('o'))) then
    begin
      Flags  := AData[I + 7];
      Result := I + 8;
      if (Flags and 1) <> 0 then Inc(Result, 4);
      if (Flags and 2) <> 0 then Inc(Result, 4);
      if (Flags and 4) <> 0 then Inc(Result, 100);
      if (Flags and 8) <> 0 then Inc(Result, 4);
      Inc(Result, 21);
      Exit;
    end;
end;

procedure TTestMp3.APaddingBelowTheDecoderDelayLosesNoSample;
var
  A, Plain, D, Tail: TBytes;
  R: TMp3Reader;
  P, Pad, Total: Integer;
begin
  A := FixA;
  P := DelayBytesAt(A);
  AssertTrue('The file has a header frame with delay and padding', P > 0);
  Pad := ((A[P + 1] and $0F) shl 8) or A[P + 2];
  AssertTrue('Its padding is longer than the delay of the decoder', Pad >= MP3_DECODER_DELAY);
  WriteFileBytes(FDir + 'a.mp3', A);
  Plain := Decoded(FDir + 'a.mp3');
  AssertEquals(MP3_FIXA_FRAMES * 6, Length(Plain));

  // the same frames, said to be music to the last sample
  A[P + 1] := A[P + 1] and $F0;
  A[P + 2] := 0;
  WriteFileBytes(FDir + 'none.mp3', A);
  Total := MP3_FIXA_FRAMES + Pad;
  R := TMp3Reader.Create(FDir + 'none.mp3');
  try
    AssertEquals('Padding 0: every sample the frames hold', Int64(Total), R.TotalFrames);
    D := ReadAll(R, 4096);
    AssertEquals('Padding 0: all of them are read', Total * 6, Length(D));
    AssertTrue('The music before is the same', SameBytes(Plain, D, 0, 0, Length(Plain)));
    // a seek into the last samples gives what the straight read gave
    R.Seek((Total - 100) / Total);
    Tail := ReadAll(R, 4096);
    AssertEquals('The last hundred samples', 100 * 6, Length(Tail));
    AssertTrue('The same after a seek', SameBytes(D, Tail, (Total - 100) * 6, 0, Length(Tail)));
  finally
    R.Free;
  end;

  // a padding of 300
  A[P + 1] := (A[P + 1] and $F0) or (300 shr 8);
  A[P + 2] := 300 and $FF;
  WriteFileBytes(FDir + 'some.mp3', A);
  R := TMp3Reader.Create(FDir + 'some.mp3');
  try
    AssertEquals('Padding 300', Int64(Total - 300), R.TotalFrames);
    Tail := ReadAll(R, 4096);
    AssertEquals((Total - 300) * 6, Length(Tail));
    AssertTrue('The same samples as far as they go', SameBytes(D, Tail, 0, 0, Length(Tail)));
  finally
    R.Free;
  end;
end;

procedure TTestMp3.TagsAroundTheSoundAreNoSound;
var
  Plain, Id3, Ape, V1, Lyr, All: TBytes;
  S: AnsiString;
  I: Integer;
begin
  WriteFileBytes(FDir + 'b.mp3', FixB);
  Plain := Decoded(FDir + 'b.mp3');

  // an ID3v2 tag of 300 bytes that is full of frame headers
  S := 'ID3'#3#0#0#0#0#2#$2C;
  for I := 1 to 75 do
    S := S + #$FF#$FB#$90#$00;
  Id3 := BytesOf(S);
  // an APE tag: 20 bytes of entries, then its footer with the size
  S := StringOfChar(#$FF, 20) + 'APETAGEX' + #$D0#7#0#0 + #52#0#0#0 + #1#0#0#0 + #0#0#0#0 + StringOfChar(#0, 8);
  Ape := BytesOf(S);
  // a Lyrics3 tag: its text, the size in six digits, its end mark
  S := 'LYRICSBEGIN' + StringOfChar(#$FF, 30) + '000041' + 'LYRICS200';
  Lyr := BytesOf(S);
  V1 := BytesOf('TAG' + StringOfChar(#$FF, 125));

  All := Joined(Joined(Joined(Joined(Id3, FixB), Lyr), Ape), V1);
  WriteFileBytes(FDir + 'tagged.mp3', All);
  AssertTrue('The same sound with tags before and behind it',
    FnvOf(Decoded(FDir + 'tagged.mp3')) = FnvOf(Plain));

  // two ID3v2 tags in a row
  WriteFileBytes(FDir + 'two.mp3', Joined(Joined(Id3, Id3), FixB));
  AssertTrue('Two tags at the start', FnvOf(Decoded(FDir + 'two.mp3')) = FnvOf(Plain));

  // bytes that are nothing between the tag and the first frame
  WriteFileBytes(FDir + 'junk.mp3', Joined(BytesOf(StringOfChar(#0, 777) + StringOfChar(#$55, 100)), FixB));
  AssertTrue('Bytes before the first frame are passed over',
    FnvOf(Decoded(FDir + 'junk.mp3')) = FnvOf(Plain));
end;

procedure TTestMp3.WithoutAHeaderFrameOnlyTheDecoderDelayIsCut;
var
  R: TMp3Reader;
begin
  WriteFileBytes(FDir + 'b.mp3', FixB);
  R := TMp3Reader.Create(FDir + 'b.mp3');
  try
    AssertEquals('Every frame, less the delay of the decoder',
      Int64(FIXB_FRAMES * FIXB_SPF - MP3_DECODER_DELAY), R.TotalFrames);
    AssertEquals(Int64(FIXB_FRAMES * FIXB_SPF - MP3_DECODER_DELAY) * 3, Int64(Length(ReadAll(R, 4096))));
  finally
    R.Free;
  end;
end;

procedure TTestMp3.ADamagedFrameIsSilenceOfItsLength;
var
  B, Good, Bad: TBytes;
  FreeFmt, Fs, Off, I, Differ: Integer;
begin
  B := FixB;
  // the fourth frame: the bits behind its header no longer make sense
  FreeFmt := 0;
  Off     := 0;
  for I := 1 to 3 do
  begin
    AssertEquals('A frame where the one before ended', 0, Mp3FindFrame(@B[Off], Length(B) - Off, FreeFmt, Fs));
    Inc(Off, Fs);
  end;
  WriteFileBytes(FDir + 'good.mp3', B);
  Good := Decoded(FDir + 'good.mp3');
  for I := 4 to 20 do
    B[Off + I] := $FF;
  WriteFileBytes(FDir + 'bad.mp3', B);
  Bad := Decoded(FDir + 'bad.mp3');

  AssertEquals('As long as the good file', Length(Good), Length(Bad));
  Differ := 0;
  for I := 0 to High(Good) do
    if Good[I] <> Bad[I] then Inc(Differ);
  AssertTrue('The sound around the damaged frame differs', Differ > 0);
  // the frames well behind it are whole again
  AssertTrue('The end of the file is the same',
    SameBytes(Good, Bad, Length(Good) - 2 * FIXB_SPF * 3, Length(Good) - 2 * FIXB_SPF * 3, 2 * FIXB_SPF * 3));
end;

procedure TTestMp3.LayerTwoAndFilesWithoutFramesAreRefused;
var
  S: AnsiString;
  I: Integer;
begin
  // twelve Layer II frames of 128 kbit/s at 44.1 kHz: 417 bytes each
  S := '';
  for I := 1 to 12 do
    S := S + #$FF#$FD#$80#$00 + StringOfChar(#0, 413);
  WriteFileBytes(FDir + 'layer2.mp3', BytesOf(S));
  AssertEquals(ERR_DECODE_MP3_LAYER, ErrorOf(FDir + 'layer2.mp3'));

  WriteFileBytes(FDir + 'text.mp3', BytesOf(StringOfChar('x', 5000)));
  AssertEquals(ERR_DECODE_MP3_INVALID, ErrorOf(FDir + 'text.mp3'));

  WriteFileBytes(FDir + 'empty.mp3', nil);
  AssertEquals(ERR_DECODE_MP3_INVALID, ErrorOf(FDir + 'empty.mp3'));

  // one header alone is no file
  WriteFileBytes(FDir + 'one.mp3', BytesOf(#$FF#$FB#$90#$00));
  AssertEquals(ERR_DECODE_MP3_INVALID, ErrorOf(FDir + 'one.mp3'));

  AssertTrue('A file that is not there', Pos(ERR_FILE_NOT_FOUND, ErrorOf(FDir + 'none.mp3')) = 1);
end;

procedure TTestMp3.TheHeaderOfAFrame;
const
  // MPEG-1 Layer III, 128 kbit/s, 44.1 kHz, joint stereo
  H1: array[0..3] of Byte = ($FF, $FB, $90, $64);
  // the same with a padding byte
  H2: array[0..3] of Byte = ($FF, $FB, $92, $64);
  // MPEG-2 Layer III, 64 kbit/s, 22.05 kHz, mono
  H3: array[0..3] of Byte = ($FF, $F3, $80, $C4);
  // MPEG-2.5 Layer III, 16 kbit/s, 8 kHz, mono
  H4: array[0..3] of Byte = ($FF, $E3, $28, $C4);
  // not one: a bit rate that does not exist
  H5: array[0..3] of Byte = ($FF, $FB, $F0, $64);
begin
  AssertTrue(Mp3HdrValid(@H1[0]));
  AssertEquals(3, Mp3HdrLayer(@H1[0]));
  AssertEquals(2, Mp3HdrChannels(@H1[0]));
  AssertEquals(44100, Mp3HdrSampleRate(@H1[0]));
  AssertEquals(128, Mp3HdrBitrateKbps(@H1[0]));
  AssertEquals(1152, Mp3HdrFrameSamples(@H1[0]));
  AssertEquals(417, Mp3HdrFrameBytes(@H1[0], 0));
  AssertEquals(0, Mp3HdrPadding(@H1[0]));
  AssertEquals(1, Mp3HdrPadding(@H2[0]));
  AssertTrue('The same kind of stream', Mp3HdrCompare(@H1[0], @H2[0]));

  AssertTrue(Mp3HdrValid(@H3[0]));
  AssertEquals(1, Mp3HdrChannels(@H3[0]));
  AssertEquals(22050, Mp3HdrSampleRate(@H3[0]));
  AssertEquals(64, Mp3HdrBitrateKbps(@H3[0]));
  AssertEquals(576, Mp3HdrFrameSamples(@H3[0]));
  AssertEquals(208, Mp3HdrFrameBytes(@H3[0], 0));
  AssertFalse('Another kind of stream', Mp3HdrCompare(@H1[0], @H3[0]));

  AssertTrue(Mp3HdrValid(@H4[0]));
  AssertEquals(8000, Mp3HdrSampleRate(@H4[0]));
  AssertEquals(16, Mp3HdrBitrateKbps(@H4[0]));
  AssertEquals(576, Mp3HdrFrameSamples(@H4[0]));

  AssertFalse(Mp3HdrValid(@H5[0]));
end;

procedure TTestMp3.TheNamesOfMp3Files;
begin
  AssertTrue(IsMp3File('C:\Music\a.mp3'));
  AssertTrue(IsMp3File('C:\Music\a.MP3'));
  AssertFalse(IsMp3File('C:\Music\a.mp2'));
  AssertTrue('The scanner takes them', IsValidMusicFile('C:\Music\a.mp3'));
  AssertTrue('A lossy format', IsLossyFile('C:\Music\a.mp3'));
  AssertFalse(IsLossyFile('C:\Music\a.flac'));
  AssertFalse(IsLossyFile('C:\Music\a.m4a'));
  AssertEquals('MP3', FormatNameOf('C:\Music\a.mp3'));
end;

procedure TTestMp3.TheFactoryBuildsItsSource;
var
  C: TPlayThreadConfig;
  S: TAudioSource;
  InRate, OutRate: Integer;
begin
  C := Default(TPlayThreadConfig);
  WriteFileBytes(FDir + 'a.mp3', FixA);
  S := CreateSourceFor(C, 0, nil, FDir + 'a.mp3', InRate, OutRate);
  try
    AssertTrue('A source', Assigned(S));
    AssertEquals(44100, OutRate);
    AssertEquals(2, Integer(S.GetChannels));
    AssertEquals(24, Integer(S.GetBitsPerSample));
    AssertEquals('Its length', MP3_FIXA_FRAMES / 44100, S.GetDuration, 0.0001);
  finally
    S.Free;
  end;

  // a mono file comes out on both channels
  WriteFileBytes(FDir + 'b.mp3', FixB);
  S := CreateSourceFor(C, 0, nil, FDir + 'b.mp3', InRate, OutRate);
  try
    AssertEquals(22050, OutRate);
    AssertEquals(2, Integer(S.GetChannels));
  finally
    S.Free;
  end;
end;

procedure TTestMp3.TheLibraryReadsItsProperties;
var
  M: TAudioMetadata;
  F: TFileStream;
  Q: TMp3QuickInfo;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  M := ReadTrackMetadata(FDir + 'a.mp3', False);
  AssertTrue(M.ReadOk);
  AssertEquals('A title', M.Title);
  AssertEquals('An artist', M.Artist);
  AssertEquals(44100, M.SampleRate);
  AssertEquals('An MP3 file has no bit depth', 0, M.BitDepth);
  AssertEquals(2, M.Channels);

  // the length without walking through the file: exact with the header frame
  F := TFileStream.Create(FDir + 'a.mp3', fmOpenRead or fmShareDenyNone);
  try
    Q := Mp3ReadQuickInfo(F);
  finally
    F.Free;
  end;
  AssertTrue(Q.Valid);
  AssertEquals(Int64(MP3_FIXA_FRAMES) * 1000 div 44100, Q.DurationMs);
  AssertTrue('A bit rate', Q.BitrateKbps > 32);

  // and close to it from the bit rate alone
  WriteFileBytes(FDir + 'b.mp3', FixB);
  F := TFileStream.Create(FDir + 'b.mp3', fmOpenRead or fmShareDenyNone);
  try
    Q := Mp3ReadQuickInfo(F);
  finally
    F.Free;
  end;
  AssertTrue(Q.Valid);
  AssertEquals(22050, Q.SampleRate);
  AssertEquals(1, Q.Channels);
  AssertEquals(32, Q.BitrateKbps);
  AssertTrue('About a third of a second: ' + IntToStr(Q.DurationMs), Abs(Q.DurationMs - 365) < 30);

  M := ReadTrackMetadata(FDir + 'b.mp3', False);
  AssertTrue('A file without a tag is read too', M.ReadOk);
  AssertEquals(22050, M.SampleRate);
  AssertEquals(1, M.Channels);
end;

{ TTestMp3Tags }

procedure TTestMp3Tags.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestMp3Tags.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestMp3Tags.SetTitle(const AFile, ATitle: string): Boolean;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    AssertTrue('MP3 tags can be saved', R.isUpdateable);
    R.Tags.SetFrameValue('TIT2', ATitle, TID3Frame);
    Result := R.UpdateFile;
  finally
    R.Free;
  end;
end;

function TTestMp3Tags.Title(const AFile: string): string;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    Result := R.Tags.GetFrameValue('TIT2');
  finally
    R.Free;
  end;
end;

// The length of the ID3v2 tag at the start of AData (0 = none)
function TagBytes(const AData: TBytes): Integer;
begin
  Result := 0;
  if (Length(AData) >= 10) and (AData[0] = Ord('I')) and (AData[1] = Ord('D')) and (AData[2] = Ord('3')) then
    Result := 10 + ((AData[6] shl 21) or (AData[7] shl 14) or (AData[8] shl 7) or AData[9]);
end;

procedure TTestMp3Tags.ASaveKeepsTheSoundAndEverythingAroundIt;
var
  Before, After, Lyr, Ape, V1, Second: TBytes;
  S: AnsiString;
  TB, TA: Integer;
  R: TTagReader;
begin
  // behind the tag: a second tag, the sound, then Lyrics3, APE and ID3v1
  Second := BytesOf('ID3'#3#0#0#0#0#0#20 + StringOfChar(#0, 20));
  S := 'LYRICSBEGIN' + StringOfChar('x', 30) + '000041' + 'LYRICS200';
  Lyr := BytesOf(S);
  S := StringOfChar('y', 20) + 'APETAGEX' + #$D0#7#0#0 + #52#0#0#0 + #1#0#0#0 + #0#0#0#0 + StringOfChar(#0, 8);
  Ape := BytesOf(S);
  V1 := BytesOf('TAG' + StringOfChar('z', 125));
  Before := FixA;
  TB := TagBytes(Before);
  AssertTrue('The fixture has a tag', TB > 10);
  Before := Joined(Joined(Joined(Joined(Joined(Copy(Before, 0, TB), Second), Copy(Before, TB, Length(Before) - TB)), Lyr), Ape), V1);
  WriteFileBytes(FDir + 'a.mp3', Before);

  AssertTrue('Saved', SetTitle(FDir + 'a.mp3', 'Another title that is a good deal longer than the one before it'));
  After := ReadFileBytes(FDir + 'a.mp3');
  TA := TagBytes(After);
  AssertEquals('Another title that is a good deal longer than the one before it', Title(FDir + 'a.mp3'));

  AssertEquals('Everything behind the tag is as long as it was', Length(Before) - TB, Length(After) - TA);
  AssertTrue('And is what it was, byte for byte', SameBytes(Before, After, TB, TA, Length(Before) - TB));
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'a.mp3')) = MP3_FIXA_HASH);

  // the field that was not edited is still there
  R := GetFileTagsObject(FDir + 'a.mp3');
  try
    AssertEquals('An artist', R.Tags.GetFrameValue('TPE1'));
  finally
    R.Free;
  end;
  AssertFalse('No temporary file is left', FileExists(FDir + 'a.~..mp3'));
end;

procedure TTestMp3Tags.TheTagTakesTheRoomOfTheOldOne;
var
  First, Shorter, Longer: TBytes;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  // a longer title: the tag grows and gets room to spare
  AssertTrue(SetTitle(FDir + 'a.mp3', 'A title with a few more letters'));
  First := ReadFileBytes(FDir + 'a.mp3');
  AssertTrue('The file grew', Length(First) > Length(FixA));

  // a shorter one fits into that room: the file keeps its size and the
  // sound stays where it was
  AssertTrue(SetTitle(FDir + 'a.mp3', 'T'));
  Shorter := ReadFileBytes(FDir + 'a.mp3');
  AssertEquals('The same size', Length(First), Length(Shorter));
  AssertEquals('The tag is as long as before', TagBytes(First), TagBytes(Shorter));
  AssertEquals('T', Title(FDir + 'a.mp3'));

  // and so does one a little longer than the first
  AssertTrue(SetTitle(FDir + 'a.mp3', 'A title with a few more letters and some more'));
  Longer := ReadFileBytes(FDir + 'a.mp3');
  AssertEquals('Still the same size', Length(First), Length(Longer));
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'a.mp3')) = MP3_FIXA_HASH);
end;

procedure TTestMp3Tags.AFileWithoutATagGetsOne;
var
  After: TBytes;
  TA: Integer;
begin
  WriteFileBytes(FDir + 'b.mp3', FixB);
  AssertEquals('', Title(FDir + 'b.mp3'));
  AssertTrue(SetTitle(FDir + 'b.mp3', 'A new title'));
  AssertEquals('A new title', Title(FDir + 'b.mp3'));
  After := ReadFileBytes(FDir + 'b.mp3');
  TA := TagBytes(After);
  AssertTrue('A tag at the start', TA > 10);
  AssertEquals('The whole file behind it', Length(FixB), Length(After) - TA);
  AssertTrue(SameBytes(FixB, After, 0, TA, Length(FixB)));
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'b.mp3')) = MP3_FIXB_HASH);
end;

procedure TTestMp3Tags.AnId3v1TagStaysWhereItIs;
var
  V1, Before, After: TBytes;
  S: AnsiString;
begin
  S := 'TAG' + 'An old title' + StringOfChar(#0, 18) + 'An old artist' + StringOfChar(#0, 17) +
       StringOfChar(#0, 30) + '1999' + StringOfChar(#0, 30) + #12;
  V1 := BytesOf(S);
  AssertEquals(128, Length(V1));
  Before := Joined(FixB, V1);
  WriteFileBytes(FDir + 'b.mp3', Before);
  AssertEquals('Read from the tag at the end', 'An old title', Title(FDir + 'b.mp3'));

  AssertTrue(SetTitle(FDir + 'b.mp3', 'A new title'));
  AssertEquals('The tag at the start counts', 'A new title', Title(FDir + 'b.mp3'));
  After := ReadFileBytes(FDir + 'b.mp3');
  AssertTrue('The old tag is still the end of the file',
    SameBytes(Before, After, Length(Before) - 128, Length(After) - 128, 128));
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'b.mp3')) = MP3_FIXB_HASH);
end;

// True when the ID3v2 tag at the start of AData holds the bytes of S
function TagHas(const AData: TBytes; const S: AnsiString): Boolean;
var
  I, N: Integer;
begin
  Result := False;
  N := TagBytes(AData);
  for I := 0 to N - Length(S) do
    if CompareMem(@AData[I], @S[1], Length(S)) then Exit(True);
end;

{ A file with only an ID3v1 tag gets an ID3v2 tag at the first save. The
  fields that were not edited go into it with the bytes they had: text in
  another code page stays readable for the programs that read it before, a
  field ends at its first zero byte, and the edited field is written anew. }
procedure TTestMp3Tags.TheTextOfAnId3v1TagIsCopiedAsItsBytes;
var
  After: TBytes;
  S: AnsiString;
  R: TTagReader;
begin
  S := 'TAG' +
       #$CA#$E8#$ED#$EE + StringOfChar(#0, 26) +                  // a title in Windows-1251
       'Abc'#0'stale bytes' + StringOfChar(#0, 15) +             // an artist with bytes behind its end
       #$93'Quoted'#$94 + StringOfChar(' ', 22) +                 // an album with curly quotes, padded with spaces
       '1999' + StringOfChar(#0, 30) + #12;
  AssertEquals(128, Length(S));
  WriteFileBytes(FDir + 'c.mp3', Joined(FixB, BytesOf(S)));

  R := GetFileTagsObject(FDir + 'c.mp3');
  try
    AssertEquals('The artist ends at its zero byte', 'Abc', R.Tags.GetFrameValue('TPE1'));
    R.Tags.SetFrameValue('TCOM', 'A composer', TID3Frame);
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;

  After := ReadFileBytes(FDir + 'c.mp3');
  AssertTrue('A tag at the start', TagBytes(After) > 10);
  AssertTrue('The title has its four bytes', TagHas(After, 'TIT2'#0#0#0#5#0#0#0#$CA#$E8#$ED#$EE));
  AssertFalse('And is not written as other letters', TagHas(After, #$CA#0#$E8#0));
  AssertTrue('The artist up to its zero byte', TagHas(After, 'TPE1'#0#0#0#4#0#0#0'Abc'));
  AssertFalse('Nothing from behind it', TagHas(After, 'stale'));
  AssertTrue('The album with its quotes', TagHas(After, 'TALB'#0#0#0#9#0#0#0#$93'Quoted'#$94));
  AssertTrue('The year', TagHas(After, 'TYER'#0#0#0#5#0#0#0'1999'));

  R := GetFileTagsObject(FDir + 'c.mp3');
  try
    AssertEquals('The edited field', 'A composer', R.Tags.GetFrameValue('TCOM'));
    AssertEquals('The artist', 'Abc', R.Tags.GetFrameValue('TPE1'));
    AssertEquals('The year', '1999', R.Tags.GetFrameValue('TYER'));
  finally
    R.Free;
  end;
end;

procedure TTestMp3Tags.ASaveWithoutAChangeKeepsEveryByteOfTheSound;
var
  Before, After: TBytes;
  R: TTagReader;
  TB, TA: Integer;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  Before := ReadFileBytes(FDir + 'a.mp3');
  R := GetFileTagsObject(FDir + 'a.mp3');
  try
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  After := ReadFileBytes(FDir + 'a.mp3');
  TB := TagBytes(Before);
  TA := TagBytes(After);
  AssertEquals('The tag in its old room', TB, TA);
  AssertEquals(Length(Before), Length(After));
  AssertTrue(SameBytes(Before, After, TB, TA, Length(Before) - TB));
  AssertEquals('A title', Title(FDir + 'a.mp3'));
end;

procedure TTestMp3Tags.FilesThatAreNotRewritten;

  procedure Refused(const AWhat: string; const AData: TBytes);
  var
    R: TTagReader;
    Saved: Boolean;
  begin
    WriteFileBytes(FDir + 'x.mp3', AData);
    R := GetFileTagsObject(FDir + 'x.mp3');
    try
      if Assigned(R.Tags) then
        R.Tags.SetFrameValue('TIT2', 'Another title', TID3Frame);
      Saved := R.UpdateFile;
    finally
      R.Free;
    end;
    AssertFalse(AWhat + ': not saved', Saved);
    AssertTrue(AWhat + ': the file is as it was',
      SameBytes(AData, ReadFileBytes(FDir + 'x.mp3'), 0, 0, Length(AData)) and
      (Length(AData) = Length(ReadFileBytes(FDir + 'x.mp3'))));
    AssertFalse(AWhat + ': no temporary file is left', FileExists(FDir + 'x.~..mp3'));
  end;

var
  A, D: TBytes;
  TB: Integer;
begin
  A  := FixA;
  TB := TagBytes(A);

  // a tag whose size cannot be right
  D := Copy(A, 0, Length(A));
  D[6] := $80;
  Refused('A damaged tag header', D);

  // a tag that says it is longer than the file
  D := Copy(A, 0, Length(A));
  D[7] := $7F;
  Refused('A tag longer than the file', D);

  // a tag stored with inserted bytes: its pictures could not be written back
  D := Copy(A, 0, Length(A));
  D[5] := $80;
  Refused('An unsynchronised tag', D);

  // damage inside the tag: what lies behind it was not read
  D := Copy(A, 0, Length(A));
  D[10] := $01;
  Refused('Damage inside the tag', D);

  // a tag and nothing behind it
  Refused('No sound', Copy(A, 0, TB));

  // no MP3 at all
  Refused('Not an MP3 file', BytesOf(StringOfChar('x', 3000)));
end;

procedure TTestMp3Tags.ADamagedTagIsRepairedAndPutBack;
var
  Damaged, Old: TBytes;
  R: TTagReader;
begin
  // the first frame of the tag is damaged; the artist stands behind it
  Damaged := FixA;
  Damaged[10] := $01;
  WriteFileBytes(FDir + 'a.mp3', Damaged);

  // a repairing read finds what lies behind the damage, and saves it
  R := GetFileTagsObject(FDir + 'a.mp3', False, True);
  try
    AssertTrue('The damage is seen', (R.Tags as TID3Tags).Recovered);
    AssertEquals('The frame behind it is found', 'An artist', R.Tags.GetFrameValue('TPE1'));
    Old := (R.Tags as TID3Tags).RecoverRaw;
    AssertTrue('The old tag is handed out for a copy', Length(Old) > 10);
    AssertTrue('The repaired tag is saved', R.UpdateFile);
  finally
    R.Free;
  end;
  R := GetFileTagsObject(FDir + 'a.mp3');
  try
    AssertFalse('A plain read finds no damage now', (R.Tags as TID3Tags).HasUnreadableData);
    AssertEquals('An artist', R.Tags.GetFrameValue('TPE1'));
    // and the old tag is put back: the file is as it was, byte for byte
    AssertTrue((R.Tags as TID3Tags).SetRawForWrite(Old));
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'a.mp3')) = MP3_FIXA_HASH);
  AssertEquals(Length(Damaged), Length(ReadFileBytes(FDir + 'a.mp3')));
  AssertTrue('Every byte as before the repair',
    SameBytes(Damaged, ReadFileBytes(FDir + 'a.mp3'), 0, 0, Length(Damaged)));
end;

{ TTestPlaybackMp3 }

procedure TTestPlaybackMp3.PlaysToItsEnd;
var
  D, Want: TBytes;
  F, C, V: Integer;
begin
  WriteFileBytes(FDir + 'a.mp3', FixA);
  Want := Decoded(FDir + 'a.mp3');
  Play(FDir + 'a.mp3');
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  AssertEquals('At the rate of the file', 44100, Integer(FRecorder.Opens(0).Rate));
  D := FRecorder.Data;
  AssertTrue('All samples were played', Length(D) >= MP3_FIXA_FRAMES * 8);
  // the 24-bit samples of the decoder padded to the 32 bits of the device
  for F := 0 to MP3_FIXA_FRAMES - 1 do
    for C := 0 to 1 do
    begin
      V := Want[(F * 2 + C) * 3] or (Want[(F * 2 + C) * 3 + 1] shl 8) or
           (ShortInt(Want[(F * 2 + C) * 3 + 2]) shl 16);
      if PInteger(@D[(F * 2 + C) * 4])^ <> V * 256 then
        Fail(Format('Sample %d, channel %d', [F, C]));
    end;
  CheckSilence('After the last sample', D, MP3_FIXA_FRAMES * 8, Length(D));
  AssertTrue('Nothing is done to what the decoder gives', FThread.IsBitPerfect);
end;

initialization
  RegisterTest(TTestMp3);
  RegisterTest(TTestMp3Tags);
  RegisterTest(TTestPlaybackMp3);

end.
