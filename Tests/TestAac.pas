unit TestAac;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestAac
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  AAC files (AAC Low Complexity) in .m4a and raw .aac files.

  The decoder (ALDecAac) and the reader (TAacReader) with files of two other
  encoders: the samples are held by their hash, the length of an .m4a file
  must be the number of samples it was made from (what the encoder added is
  cut off by the edit list), every read size gives the same samples, and a
  seek continues with exactly the samples a straight read gives there. The
  fast transform against its formula.

  What is not played is refused by name: the high efficiency kinds, said in
  the description of the stream or only found in its first frame; the Main
  kind; more than two channels; files without a frame. These files are built
  here from their bits: frames of silence with a header each.

  The engine and the library: the names, which reader an .m4a file gets,
  what the library reads, a tag saved into an .m4a file with AAC (the sound
  must stay), a track played to its end.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestAac = class(TTestCase)
  private
    FDir: string;
    function ErrorOf(const AFile: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure FilesOfOtherEncodersAreDecoded;
    procedure TheLengthIsWhatTheFileWasMadeFrom;
    procedure OddReadSizesGiveTheSameSamples;
    procedure ASeekContinuesWithTheSameSamples;
    procedure TheFastTransformIsTheFormula;
    procedure TheDescriptionOfAStream;
    procedure TheHeaderOfARawFrame;
    procedure FramesOfSilenceArePlayed;
    procedure HighEfficiencyFilesAreRefused;
    procedure OtherKindsAndFilesWithoutFramesAreRefused;
    procedure ADamagedFrameIsSilenceOfItsLength;
    procedure TheNamesOfAacFiles;
    procedure AnM4aFileGetsTheReaderOfItsSound;
    procedure TheLibraryReadsItsProperties;
    procedure ATagIsSavedIntoAnM4aFileWithAac;
    procedure ATagIsSavedIntoARawFile;
    procedure ARawFileKeepsItsTagAtTheEnd;
    procedure RawFilesThatAreNotRewritten;
  end;

  TTestPlaybackAac = class(TPlaybackTestBase)
  published
    procedure PlaysToItsEnd;
    procedure TheNextTrackFollowsWithoutAGap;
  end;

implementation

uses
  Math, base64, ALReaders, ALReaderAAC, ALDecAac, ALSourceFactory, ALMetadata,
  uAudioUtils, uAppStrings, AudioTag, baseTag, tag_vorbis, tag_id3v2, TestHelpers;

{$I AacFixtures.inc}
{$I AlacFixtures.inc}

function BytesOf(const S: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

function FixA: TBytes;
begin
  Result := BytesOf(DecodeStringBase64(AAC_FIXA_B64));
end;

function FixB: TBytes;
begin
  Result := BytesOf(DecodeStringBase64(AAC_FIXB_B64));
end;

function FixC: TBytes;
begin
  Result := BytesOf(DecodeStringBase64(AAC_FIXC_B64));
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

function ReadAll(AReader: TAacReader; AChunk: Integer): TBytes;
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
  R: TAacReader;
begin
  R := TAacReader.Create(AFile);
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

{ ---- frames of silence, built from their bits ---- }

type
  TBitsOut = record
    Data: TBytes;
    Acc, N: Integer;
  end;

// ACount bits of AValue, the highest first; whole bytes go into Data
procedure PutBits(var W: TBitsOut; AValue, ACount: Integer);
var
  I: Integer;
begin
  for I := ACount - 1 downto 0 do
  begin
    W.Acc := (W.Acc shl 1) or ((AValue shr I) and 1);
    Inc(W.N);
    if W.N = 8 then
    begin
      SetLength(W.Data, Length(W.Data) + 1);
      W.Data[High(W.Data)] := Byte(W.Acc);
      W.Acc := 0;
      W.N   := 0;
    end;
  end;
end;

// One frame for a raw .aac file: its header and a single channel that holds
// nothing. AKind: 1 = AAC-LC (what the header stores); AWithSbr: a filling
// element behind the channel that says it carries the description of the
// high efficiency kinds.
function SilentFrame(AKind, ASrIndex: Integer; AWithSbr: Boolean): TBytes;
var
  W: TBitsOut;
  Body: TBytes;
  Len: Integer;
begin
  W := Default(TBitsOut);
  begin
    PutBits(W, 0, 3);      // a single channel
    PutBits(W, 0, 4);      // its tag
    PutBits(W, 100, 8);    // global gain
    PutBits(W, 0, 1);      // reserved
    PutBits(W, 0, 2);      // one long window
    PutBits(W, 0, 1);      // sine
    PutBits(W, 0, 6);      // no bands
    PutBits(W, 0, 1);      // no prediction
    PutBits(W, 0, 1);      // no pulses
    PutBits(W, 0, 1);      // no tone shaping
    PutBits(W, 0, 1);      // no gain control
    if AWithSbr then
    begin
      PutBits(W, 6, 3);    // a filling element
      PutBits(W, 2, 4);    //   of two bytes
      PutBits(W, 13, 4);   //   the high efficiency description
      PutBits(W, 0, 12);
    end;
    PutBits(W, 7, 3);      // the end of the frame
    PutBits(W, 0, 7);      // to a whole byte
    Body := W.Data;
  end;
  Len := 7 + Length(Body);
  Result := nil;
  SetLength(Result, 7);
  Result[0] := $FF;
  Result[1] := $F1;
  Result[2] := Byte((AKind shl 6) or (ASrIndex shl 2));          // one channel: its high bit is 0
  Result[3] := Byte((1 shl 6) or ((Len shr 11) and 3));
  Result[4] := Byte((Len shr 3) and $FF);
  Result[5] := Byte(((Len and 7) shl 5) or $1F);
  Result[6] := $FC;
  Result := Joined(Result, Body);
end;

function SilentFile(AFrames, AKind, ASrIndex: Integer; AWithSbr: Boolean): TBytes;
var
  I: Integer;
begin
  Result := nil;
  for I := 1 to AFrames do
    Result := Joined(Result, SilentFrame(AKind, ASrIndex, AWithSbr));
end;

{ TTestAac }

procedure TTestAac.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestAac.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestAac.ErrorOf(const AFile: string): string;
var
  R: TAacReader;
begin
  Result := '';
  try
    R := TAacReader.Create(AFile);
    R.Free;
  except
    on E: Exception do
      Result := E.Message;
  end;
end;

procedure TTestAac.FilesOfOtherEncodersAreDecoded;
var
  R: TAacReader;
  D: TBytes;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  R := TAacReader.Create(FDir + 'a.m4a');
  try
    AssertEquals(2, Integer(R.Channels));
    AssertEquals(24, Integer(R.BitsPerSample));
    AssertEquals(44100, Integer(R.SampleRate));
    D := ReadAll(R, 64 * 1024);
    AssertTrue('The samples as they were when the decoder was checked against another one: ' +
      IntToHex(FnvOf(D), 16), FnvOf(D) = AAC_FIXA_HASH);
    AssertEquals('At the end', 1.0, R.GetProgress, 0.0001);
  finally
    R.Free;
  end;

  // a raw file, mono, a low sample rate
  WriteFileBytes(FDir + 'b.aac', FixB);
  R := TAacReader.Create(FDir + 'b.aac');
  try
    AssertEquals(1, Integer(R.Channels));
    AssertEquals(22050, Integer(R.SampleRate));
    D := ReadAll(R, 64 * 1024);
    AssertEquals(AAC_FIXB_FRAMES * 3, Length(D));
    AssertTrue('The samples of the raw file: ' + IntToHex(FnvOf(D), 16), FnvOf(D) = AAC_FIXB_HASH);
  finally
    R.Free;
  end;

  // the encoder of Windows
  WriteFileBytes(FDir + 'c.m4a', FixC);
  D := Decoded(FDir + 'c.m4a');
  AssertEquals(AAC_FIXC_FRAMES * 6, Length(D));
  AssertTrue('The samples of the second encoder: ' + IntToHex(FnvOf(D), 16), FnvOf(D) = AAC_FIXC_HASH);
end;

procedure TTestAac.TheLengthIsWhatTheFileWasMadeFrom;
var
  R: TAacReader;
  D: TBytes;
  I, Loud, V: Integer;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  R := TAacReader.Create(FDir + 'a.m4a');
  try
    AssertEquals('The samples the file was made from', Int64(AAC_FIXA_FRAMES), R.TotalFrames);
    AssertEquals(Int64(AAC_FIXA_FRAMES) * 6, R.DataSize);
    D := ReadAll(R, 4096);
    AssertEquals(AAC_FIXA_FRAMES * 6, Length(D));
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

procedure TTestAac.OddReadSizesGiveTheSameSamples;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  AssertTrue('Small reads that are no whole frames', FnvOf(Decoded(FDir + 'a.m4a', 6 * 97 + 5)) = AAC_FIXA_HASH);
  AssertTrue('One frame at a time', FnvOf(Decoded(FDir + 'a.m4a', 6)) = AAC_FIXA_HASH);
end;

procedure TTestAac.ASeekContinuesWithTheSameSamples;
var
  R: TAacReader;
  Full, D: TBytes;
  Target, Step: Integer;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  Full := Decoded(FDir + 'a.m4a');
  R := TAacReader.Create(FDir + 'a.m4a');
  try
    for Step := 1 to 12 do
    begin
      R.Seek(((Step * 7) mod 13) / 13);
      Target := Round(((Step * 7) mod 13) / 13 * AAC_FIXA_FRAMES);
      D := ReadAll(R, 4096);
      AssertEquals(Format('Step %d: what is left', [Step]), (AAC_FIXA_FRAMES - Target) * 6, Length(D));
      AssertTrue(Format('Step %d: the same samples', [Step]), SameBytes(Full, D, Target * 6, 0, Length(D)));
    end;
    R.Seek(0.0);
    AssertTrue('Back at the start', FnvOf(ReadAll(R, 4096)) = AAC_FIXA_HASH);
    R.Seek(1.0);
    AssertEquals('Nothing behind the end', 0, Length(ReadAll(R, 4096)));
  finally
    R.Free;
  end;
end;

procedure TTestAac.TheFastTransformIsTheFormula;

  procedure Check(AN: Integer);
  var
    Lines, Fast, Slow: array of Double;
    I: Integer;
    Seed: Cardinal;
    Worst: Double;
  begin
    Lines := nil; Fast := nil; Slow := nil;
    SetLength(Lines, AN div 2);
    SetLength(Fast, AN);
    SetLength(Slow, AN);
    Seed := 12345;
    for I := 0 to High(Lines) do
    begin
      {$push}{$Q-}{$R-}
      Seed := Seed * 1664525 + 1013904223;
      {$pop}
      Lines[I] := (Integer(Seed shr 8) and $FFFF) - 32768;
    end;
    AacImdctFast(@Lines[0], @Fast[0], AN);
    AacImdctByFormula(@Lines[0], @Slow[0], AN);
    Worst := 0;
    for I := 0 to AN - 1 do
      Worst := Max(Worst, Abs(Fast[I] - Slow[I]));
    AssertTrue(Format('%d samples: the largest difference is %g', [AN, Worst]), Worst < 1e-6);
  end;

begin
  Check(2048);
  Check(256);
end;

procedure TTestAac.TheDescriptionOfAStream;
const
  // AAC-LC, 44.1 kHz, stereo
  LC: array[0..1] of Byte = ($12, $10);
  // AAC-LC, 22.05 kHz, mono, and behind it: high efficiency, 44.1 kHz
  LC_SBR: array[0..4] of Byte = ($13, $88, $56, $E5, $A0);
  // high efficiency said first: kind 5, 22.05 kHz, stereo, 44.1 kHz, then AAC-LC
  HE: array[0..3] of Byte = ($2B, $92, $08, $00);
  // the Main kind, 44.1 kHz, stereo
  MAIN: array[0..1] of Byte = ($0A, $10);
  // AAC-LC, 48 kHz, six channels
  SIX: array[0..1] of Byte = ($11, $B0);
  // AAC-LC, 44.1 kHz, stereo, frames of 960 samples
  F960: array[0..1] of Byte = ($12, $14);
var
  C: TAacConfig;
begin
  C := AacParseConfig(@LC[0], 2);
  AssertEquals(AAC_OK, C.Refusal);
  AssertEquals(2, C.ObjectType);
  AssertEquals(44100, C.SampleRate);
  AssertEquals(2, C.ChannelConfig);

  C := AacParseConfig(@LC_SBR[0], 5);
  AssertEquals('High efficiency said behind the core', AAC_HIGH_EFFICIENCY, C.Refusal);
  AssertEquals(22050, C.SampleRate);

  AssertEquals('High efficiency said first', AAC_HIGH_EFFICIENCY, AacParseConfig(@HE[0], 4).Refusal);
  AssertEquals(AAC_KIND, AacParseConfig(@MAIN[0], 2).Refusal);
  AssertEquals(AAC_CHANNELS, AacParseConfig(@SIX[0], 2).Refusal);
  AssertEquals(AAC_FRAME_960, AacParseConfig(@F960[0], 2).Refusal);
  AssertEquals('Nothing to read', AAC_NOT_AAC, AacParseConfig(@LC[0], 1).Refusal);
  AssertEquals(AAC_NOT_AAC, AacParseConfig(nil, 0).Refusal);
end;

procedure TTestAac.TheHeaderOfARawFrame;
var
  F: TBytes;
  H: TAdtsHeader;
begin
  F := SilentFrame(1, 4, False);
  H := AacParseAdts(@F[0], Length(F));
  AssertTrue(H.Valid);
  AssertEquals(7, H.HeaderBytes);
  AssertEquals(Length(F), H.FrameBytes);
  AssertEquals(1, H.Blocks);
  AssertEquals(2, H.Config.ObjectType);
  AssertEquals(44100, H.Config.SampleRate);
  AssertEquals(1, H.Config.ChannelConfig);
  AssertEquals(AAC_OK, H.Config.Refusal);

  F[1] := $F3;   // a layer: MPEG audio of another kind
  AssertFalse(AacParseAdts(@F[0], Length(F)).Valid);
  F[1] := $F1;
  F[0] := $FE;
  AssertFalse(AacParseAdts(@F[0], Length(F)).Valid);
  AssertFalse('Too short', AacParseAdts(@F[0], 6).Valid);
end;

procedure TTestAac.FramesOfSilenceArePlayed;
var
  D: TBytes;
  I: Integer;
begin
  WriteFileBytes(FDir + 's.aac', SilentFile(10, 1, 4, False));
  D := Decoded(FDir + 's.aac');
  AssertEquals('Ten frames of one channel', 10 * 1024 * 3, Length(D));
  for I := 0 to High(D) do
    if D[I] <> 0 then
      Fail('Silence');
end;

procedure TTestAac.HighEfficiencyFilesAreRefused;
begin
  // the header says AAC-LC; only the frames show what the file is
  WriteFileBytes(FDir + 'he.aac', SilentFile(10, 1, 7, True));
  AssertEquals(ERR_DECODE_AAC_HE, ErrorOf(FDir + 'he.aac'));
  AssertEquals('The texts differ', False, ERR_DECODE_AAC_HE = ERR_DECODE_AAC_KIND);
end;

procedure TTestAac.OtherKindsAndFilesWithoutFramesAreRefused;
begin
  // the Main kind
  WriteFileBytes(FDir + 'main.aac', SilentFile(10, 0, 4, False));
  AssertEquals(ERR_DECODE_AAC_KIND, ErrorOf(FDir + 'main.aac'));

  WriteFileBytes(FDir + 'text.aac', BytesOf(StringOfChar('x', 5000)));
  AssertEquals(ERR_DECODE_AAC_INVALID, ErrorOf(FDir + 'text.aac'));
  WriteFileBytes(FDir + 'empty.aac', nil);
  AssertEquals(ERR_DECODE_AAC_INVALID, ErrorOf(FDir + 'empty.aac'));
  AssertTrue('A file that is not there', Pos(ERR_FILE_NOT_FOUND, ErrorOf(FDir + 'none.aac')) = 1);

  // an .m4a file with Apple Lossless is not for this reader
  WriteFileBytes(FDir + 'alac.m4a', BytesOf(DecodeStringBase64(ALAC_FIX16_B64)));
  AssertEquals(ERR_DECODE_M4A_OTHER, ErrorOf(FDir + 'alac.m4a'));
end;

procedure TTestAac.ADamagedFrameIsSilenceOfItsLength;
var
  B, Good, Bad: TBytes;
  H: TAdtsHeader;
  Off, I, Differ: Integer;
begin
  B := FixB;
  // the third frame: the bits behind its header no longer make sense
  Off := 0;
  for I := 1 to 2 do
  begin
    H := AacParseAdts(@B[Off], Length(B) - Off);
    AssertTrue('A frame where the one before ended', H.Valid);
    Inc(Off, H.FrameBytes);
  end;
  WriteFileBytes(FDir + 'good.aac', B);
  Good := Decoded(FDir + 'good.aac');
  for I := 7 to 30 do
    B[Off + I] := $FF;
  WriteFileBytes(FDir + 'bad.aac', B);
  Bad := Decoded(FDir + 'bad.aac');

  AssertEquals('As long as the good file', Length(Good), Length(Bad));
  Differ := 0;
  for I := 0 to High(Good) do
    if Good[I] <> Bad[I] then Inc(Differ);
  AssertTrue('The sound around the damaged frame differs', Differ > 0);
  AssertTrue('The end of the file is the same',
    SameBytes(Good, Bad, Length(Good) - 1024 * 3, Length(Good) - 1024 * 3, 1024 * 3));
end;

procedure TTestAac.TheNamesOfAacFiles;
begin
  AssertTrue(IsAacFile('C:\Music\a.aac'));
  AssertTrue(IsAacFile('C:\Music\a.AAC'));
  AssertFalse(IsAacFile('C:\Music\a.m4a'));
  AssertTrue('The scanner takes them', IsValidMusicFile('C:\Music\a.aac'));
  AssertTrue('A lossy format', IsLossyFile('C:\Music\a.aac'));
  AssertEquals('AAC', FormatNameOf('C:\Music\a.aac'));
end;

procedure TTestAac.AnM4aFileGetsTheReaderOfItsSound;
var
  C: TPlayThreadConfig;
  S: TAudioSource;
  InRate, OutRate: Integer;
begin
  C := Default(TPlayThreadConfig);
  WriteFileBytes(FDir + 'aac.m4a', FixA);
  WriteFileBytes(FDir + 'alac.m4a', BytesOf(DecodeStringBase64(ALAC_FIX16_B64)));
  AssertTrue(M4aHoldsAac(FDir + 'aac.m4a'));
  AssertFalse(M4aHoldsAac(FDir + 'alac.m4a'));
  AssertFalse('A file that is not there', M4aHoldsAac(FDir + 'none.m4a'));

  S := CreateSourceFor(C, 0, nil, FDir + 'aac.m4a', InRate, OutRate);
  try
    AssertTrue('The AAC source', S.FindLayer(TAacSource) <> nil);
    AssertEquals(44100, OutRate);
    AssertEquals(2, Integer(S.GetChannels));
    AssertEquals(24, Integer(S.GetBitsPerSample));
    AssertEquals('Its length', AAC_FIXA_FRAMES / 44100, S.GetDuration, 0.0001);
  finally
    S.Free;
  end;
  S := CreateSourceFor(C, 0, nil, FDir + 'alac.m4a', InRate, OutRate);
  try
    AssertTrue('The Apple Lossless source', S.FindLayer(TAlacSource) <> nil);
    AssertTrue('And not the other one', S.FindLayer(TAacSource) = nil);
  finally
    S.Free;
  end;

  WriteFileBytes(FDir + 'b.aac', FixB);
  S := CreateSourceFor(C, 0, nil, FDir + 'b.aac', InRate, OutRate);
  try
    AssertTrue(S.FindLayer(TAacSource) <> nil);
    AssertEquals(22050, OutRate);
  finally
    S.Free;
  end;
end;

procedure TTestAac.TheLibraryReadsItsProperties;
var
  M: TAudioMetadata;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  M := ReadTrackMetadata(FDir + 'a.m4a', False);
  AssertTrue(M.ReadOk);
  AssertEquals('A title', M.Title);
  AssertEquals('An artist', M.Artist);
  AssertEquals(44100, M.SampleRate);
  AssertEquals('An AAC file has no bit depth', 0, M.BitDepth);
  AssertTrue('But a bit rate', M.BitrateKbps > 0);
  AssertEquals(2, M.Channels);

  // Apple Lossless keeps its bit depth
  WriteFileBytes(FDir + 'alac.m4a', BytesOf(DecodeStringBase64(ALAC_FIX16_B64)));
  AssertEquals(16, ReadTrackMetadata(FDir + 'alac.m4a', False).BitDepth);
  AssertEquals('A lossless file shows no bit rate', 0, ReadTrackMetadata(FDir + 'alac.m4a', False).BitrateKbps);

  WriteFileBytes(FDir + 'b.aac', FixB);
  M := ReadTrackMetadata(FDir + 'b.aac', False);
  AssertTrue('A raw file is read too', M.ReadOk);
  AssertEquals(22050, M.SampleRate);
  AssertEquals(0, M.BitDepth);
  AssertTrue('A raw file has a bit rate too', M.BitrateKbps > 0);
  AssertEquals(1, M.Channels);
end;

procedure TTestAac.ATagIsSavedIntoAnM4aFileWithAac;
var
  R: TTagReader;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  R := GetFileTagsObject(FDir + 'a.m4a');
  try
    AssertFalse(R.LoadFailed);
    R.Tags.SetFrameValue('TITLE', 'Another title that is a good deal longer than the one before', TVorbisFrame);
    AssertTrue('Saved: ' + R.LastUpdateError, R.UpdateFile);
  finally
    R.Free;
  end;
  R := GetFileTagsObject(FDir + 'a.m4a');
  try
    AssertEquals('Another title that is a good deal longer than the one before', R.Tags.GetFrameValue('TITLE'));
    AssertEquals('An artist', R.Tags.GetFrameValue('ARTIST'));
  finally
    R.Free;
  end;
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'a.m4a')) = AAC_FIXA_HASH);
end;

// The length of the ID3v2 tag at the start of AData (0 = none)
function TagBytes(const AData: TBytes): Integer;
begin
  Result := 0;
  if (Length(AData) >= 10) and (AData[0] = Ord('I')) and (AData[1] = Ord('D')) and (AData[2] = Ord('3')) then
    Result := 10 + ((AData[6] shl 21) or (AData[7] shl 14) or (AData[8] shl 7) or AData[9]);
end;

function SetRawTitle(const AFile, ATitle: string): Boolean;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    if Assigned(R.Tags) then
      R.Tags.SetFrameValue('TIT2', ATitle, TID3Frame);
    Result := R.UpdateFile;
  finally
    R.Free;
  end;
end;

function RawTitle(const AFile: string): string;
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

procedure TTestAac.ATagIsSavedIntoARawFile;
var
  First, Shorter: TBytes;
  TA: Integer;
  R: TTagReader;
begin
  WriteFileBytes(FDir + 'b.aac', FixB);
  R := GetFileTagsObject(FDir + 'b.aac');
  try
    AssertFalse(R.LoadFailed);
    AssertTrue('The tags of a raw file can be saved', R.isUpdateable);
  finally
    R.Free;
  end;
  AssertEquals('', RawTitle(FDir + 'b.aac'));

  // a file without a tag gets one in front; the sound behind it is untouched
  AssertTrue('Saved', SetRawTitle(FDir + 'b.aac', 'A title with a few more letters'));
  AssertEquals('A title with a few more letters', RawTitle(FDir + 'b.aac'));
  First := ReadFileBytes(FDir + 'b.aac');
  TA := TagBytes(First);
  AssertTrue('A tag at the start', TA > 10);
  AssertEquals('The whole file behind it', Length(FixB), Length(First) - TA);
  AssertTrue(SameBytes(FixB, First, 0, TA, Length(FixB)));
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'b.aac')) = AAC_FIXB_HASH);
  AssertFalse('No temporary file is left', FileExists(FDir + 'b.~..aac'));

  // a shorter title fits into the room of the tag: the file keeps its size
  AssertTrue(SetRawTitle(FDir + 'b.aac', 'T'));
  Shorter := ReadFileBytes(FDir + 'b.aac');
  AssertEquals('The same size', Length(First), Length(Shorter));
  AssertEquals('The tag is as long as before', TA, TagBytes(Shorter));
  AssertEquals('T', RawTitle(FDir + 'b.aac'));
  AssertTrue('The sound still decodes the same', FnvOf(Decoded(FDir + 'b.aac')) = AAC_FIXB_HASH);

  // the library reads the file as before
  AssertTrue(ReadTrackMetadata(FDir + 'b.aac', False).ReadOk);
  AssertEquals('T', ReadTrackMetadata(FDir + 'b.aac', False).Title);
end;

procedure TTestAac.ARawFileKeepsItsTagAtTheEnd;
var
  V1, Before, After: TBytes;
  S: AnsiString;
begin
  S := 'TAG' + 'An old title' + StringOfChar(#0, 18) + 'An old artist' + StringOfChar(#0, 17) +
       StringOfChar(#0, 30) + '1999' + StringOfChar(#0, 30) + #12;
  V1 := BytesOf(S);
  AssertEquals(128, Length(V1));
  Before := Joined(FixB, V1);
  WriteFileBytes(FDir + 'b.aac', Before);
  AssertEquals('Read from the tag at the end', 'An old title', RawTitle(FDir + 'b.aac'));

  AssertTrue(SetRawTitle(FDir + 'b.aac', 'A new title'));
  AssertEquals('The tag at the start counts', 'A new title', RawTitle(FDir + 'b.aac'));
  After := ReadFileBytes(FDir + 'b.aac');
  AssertTrue('The old tag is still the end of the file',
    SameBytes(Before, After, Length(Before) - 128, Length(After) - 128, 128));
  AssertTrue('The sound decodes the same', FnvOf(Decoded(FDir + 'b.aac')) = AAC_FIXB_HASH);
end;

procedure TTestAac.RawFilesThatAreNotRewritten;

  procedure Refused(const AWhat: string; const AData: TBytes);
  begin
    WriteFileBytes(FDir + 'x.aac', AData);
    AssertFalse(AWhat + ': not saved', SetRawTitle(FDir + 'x.aac', 'Another title'));
    AssertTrue(AWhat + ': the file is as it was',
      (Length(AData) = Length(ReadFileBytes(FDir + 'x.aac'))) and
      SameBytes(AData, ReadFileBytes(FDir + 'x.aac'), 0, 0, Length(AData)));
    AssertFalse(AWhat + ': no temporary file is left', FileExists(FDir + 'x.~..aac'));
  end;

var
  A, D: TBytes;
  TB: Integer;
begin
  // a good file with a tag, made by a save
  WriteFileBytes(FDir + 'b.aac', FixB);
  AssertTrue(SetRawTitle(FDir + 'b.aac', 'A title'));
  A  := ReadFileBytes(FDir + 'b.aac');
  TB := TagBytes(A);
  AssertTrue(TB > 10);

  // a tag whose size cannot be right
  D := Copy(A, 0, Length(A));
  D[6] := $80;
  Refused('A damaged tag header', D);

  // a tag that says it is longer than the file
  D := Copy(A, 0, Length(A));
  D[7] := $7F;
  Refused('A tag longer than the file', D);

  // damage inside the tag: what lies behind it was not read
  D := Copy(A, 0, Length(A));
  D[10] := $01;
  Refused('Damage inside the tag', D);

  // a tag and nothing behind it
  Refused('No sound', Copy(A, 0, TB));

  // no AAC at all
  Refused('Not an AAC file', BytesOf(StringOfChar('x', 3000)));
end;

{ TTestPlaybackAac }

procedure TTestPlaybackAac.PlaysToItsEnd;
var
  D, Want: TBytes;
  F, C, V: Integer;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  Want := Decoded(FDir + 'a.m4a');
  Play(FDir + 'a.m4a');
  AssertTrue('The thread ends by itself', WaitForEnd(20000));
  CheckNoError;
  AssertEquals('At the rate of the file', 44100, Integer(FRecorder.Opens(0).Rate));
  D := FRecorder.Data;
  AssertTrue('All samples were played', Length(D) >= AAC_FIXA_FRAMES * 8);
  for F := 0 to AAC_FIXA_FRAMES - 1 do
    for C := 0 to 1 do
    begin
      V := Want[(F * 2 + C) * 3] or (Want[(F * 2 + C) * 3 + 1] shl 8) or
           (ShortInt(Want[(F * 2 + C) * 3 + 2]) shl 16);
      if PInteger(@D[(F * 2 + C) * 4])^ <> V * 256 then
        Fail(Format('Sample %d, channel %d', [F, C]));
    end;
  CheckSilence('After the last sample', D, AAC_FIXA_FRAMES * 8, Length(D));
end;

procedure TTestPlaybackAac.TheNextTrackFollowsWithoutAGap;
var
  D, Want: TBytes;
  F, C, V, K: Integer;
begin
  WriteFileBytes(FDir + 'a.m4a', FixA);
  WriteFileBytes(FDir + 'b.m4a', FixA);
  Want := Decoded(FDir + 'a.m4a');

  FRecorder.HoldAfterBuffers(1);
  Play(FDir + 'a.m4a');
  AssertTrue('Held after a buffer', FRecorder.WaitUntilHeld(5000));
  AssertTrue('Next track queued', FThread.SetNextFile(FDir + 'b.m4a'));
  FRecorder.GoOn;

  AssertTrue('Ends after the second track', WaitForEnd(20000));
  CheckNoError;
  AssertEquals('Not reopened', 1, FRecorder.OpenCount);
  D := FRecorder.Data;
  AssertTrue('Both tracks were played', Length(D) >= 2 * AAC_FIXA_FRAMES * 8);
  // the second track begins with the sample behind the last one of the first
  for K := 0 to 1 do
    for F := 0 to AAC_FIXA_FRAMES - 1 do
      for C := 0 to 1 do
      begin
        V := Want[(F * 2 + C) * 3] or (Want[(F * 2 + C) * 3 + 1] shl 8) or
             (ShortInt(Want[(F * 2 + C) * 3 + 2]) shl 16);
        if PInteger(@D[((K * AAC_FIXA_FRAMES + F) * 2 + C) * 4])^ <> V * 256 then
          Fail(Format('Track %d, sample %d, channel %d', [K + 1, F, C]));
      end;
  CheckSilence('After the second track', D, 2 * AAC_FIXA_FRAMES * 8, Length(D));
end;

initialization
  RegisterTest(TTestAac);
  RegisterTest(TTestPlaybackAac);

end.
