unit TestApe;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestApe
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Monkey's Audio (.ape).

  The decoder (ALDecApe) and the reader (TApeReader) against files made by
  the official library: every sample must be the one the file was made from -
  at each of the five compression levels, in 16 and 24 bit, mono, 8 bit, with
  both channels the same (one is stored) and across five frames of which the
  first four are silence. Read sizes and seeking. A frame whose bytes were changed
  is reported, and the frame after it decodes as before. The files that are
  not played are refused with their own messages; these and the changed frame
  exist in memory only. The loops in assembler against the Pascal ones; files
  compressed from AIFF originals; the two ways 24 bit is calculated.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, TestPlayback;

type
  TTestApe = class(TTestCase)
  private
    FDir: string;
    function Save(const AName: string; const AData: TBytes): string;
    procedure CheckFile(const AWhat, AB64: string; AHash: QWord; ABytes, AChannels, ABits, ARate, ALevel: Integer);
    procedure Refused(const AData: TBytes; const AMessage, AWhat: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure EveryCompressionLevelIsDecodedExactly;
    procedure TwentyFourBitMonoAndEightBit;
    procedure ChannelsThatAreTheSameAreStoredOnce;
    procedure FiveFramesFourOfThemSilence;
    procedure SeekContinuesAtTheTarget;
    procedure AChangedFrameIsReportedAndTheNextDecodes;
    procedure FilesThatAreNotPlayedAreRefusedByName;
    procedure ATagInFrontOfTheFileIsPassedOver;
    procedure TheLoopsInAssemblerGiveThePascalSamples;
    procedure FilesMadeFromAiffHoldTheSameSamples;
    procedure TwentyFourBitHasTwoWaysOfCalculating;
    procedure TheNamesOfApeFiles;
    procedure TheFactoryBuildsItsSource;
    procedure TheLibraryReadsItsPropertiesAndTags;
  end;

  TTestPlaybackApe = class(TPlaybackTestBase)
  published
    procedure PlaysBitPerfect;
  end;

  { The tags of a Monkey's Audio file (file_ape): what a save keeps, changes
    and checks. Files in order only; damaged tags are in TestDamagedFiles. }
  TTestApeTags = class(TTestCase)
  private
    FDir: string;
    // Sets AField to AValue ('' removes it) and saves; '' when saved
    function SetField(const AFile, AField, AValue: string): string;
    function Field(const AFile, AField: string): string;
    // The file still decodes to the samples of the 16 bit test file
    procedure CheckSound(const AFile: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AFileWithoutTagsGetsThem;
    procedure ASaveKeepsEveryItemThatWasNotEdited;
    procedure ASaveWithoutAChangeLeavesTheFileAsItWas;
    procedure ATagOfTheFirstVersionIsWrittenAsTheSecond;
    procedure SeveralValuesAndFieldsRemoved;
    procedure TheCoverIsReadReplacedAndRemoved;
    procedure AnId3v1TagFollowsTheFieldsThatAreEdited;
    procedure TheNamesOfTheFields;
  end;

{ One item of an APE tag, and a whole tag (version 2 with its head, or
  version 1 without) - for the tests that build files from their bytes }
function ApeItem(const AKey: AnsiString; AFlags: Cardinal; const AValue: AnsiString): AnsiString;
function ApeTagBytes(const AItems: AnsiString; ACount: Integer; AVersion: Integer = 2000): AnsiString;
{ The 16 bit test file with a tag of ten items of every kind }
function ApeFileWithTags: AnsiString;

implementation

uses
  base64, ALDecApe, ALReaderAPE, ALAudioTypes, ALReaders, ALSourceFactory, ALMetadata, uAudioUtils, uAppStrings,
  AudioTag, baseTag, tag_vorbis, file_ape, TestHelpers;

{$I ApeFixtures.inc}

const
  DESCRIPTOR = 52;      // the bytes of the descriptor in front of the header

function BytesOf(const AB64: string): TBytes;
var
  S: string;
begin
  Result := nil;
  S := DecodeStringBase64(AB64);
  SetLength(Result, Length(S));
  if S <> '' then Move(S[1], Result[0], Length(S));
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

// Everything the reader still has, in reads of ASize bytes
function ReadAll(R: TApeReader; ASize: Integer): TBytes;
var
  N, Total: Integer;
begin
  Result := nil;
  Total := 0;
  repeat
    SetLength(Result, Total + ASize);
    N := R.ReadData(@Result[Total], ASize);
    Inc(Total, N);
  until N = 0;
  SetLength(Result, Total);
end;

procedure PutLE16(var AData: TBytes; AAt, AValue: Integer);
begin
  AData[AAt] := AValue and $FF;
  AData[AAt + 1] := (AValue shr 8) and $FF;
end;

function LE32At(const AData: TBytes; AAt: Integer): Cardinal;
begin
  Result := Cardinal(AData[AAt]) or (Cardinal(AData[AAt + 1]) shl 8) or (Cardinal(AData[AAt + 2]) shl 16)
    or (Cardinal(AData[AAt + 3]) shl 24);
end;

{ ---- TTestApe ---- }

procedure TTestApe.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestApe.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestApe.Save(const AName: string; const AData: TBytes): string;
begin
  Result := FDir + AName;
  WriteFileBytes(Result, AData);
end;

procedure TTestApe.CheckFile(const AWhat, AB64: string; AHash: QWord; ABytes, AChannels, ABits, ARate, ALevel: Integer);
var
  R: TApeReader;
  D: TBytes;
  F: string;
  OutBits: Integer;
begin
  F := Save('a.ape', BytesOf(AB64));
  if ABits = 8 then OutBits := 16 else OutBits := ABits;
  R := TApeReader.Create(F);
  try
    AssertEquals(AWhat + ': channels', AChannels, Integer(R.Channels));
    AssertEquals(AWhat + ': bits of the file', ABits, R.Info.Bits);
    AssertEquals(AWhat + ': bits handed out', OutBits, Integer(R.BitsPerSample));
    AssertEquals(AWhat + ': sample rate', ARate, Integer(R.SampleRate));
    AssertEquals(AWhat + ': level', ALevel, R.Info.Level);
    AssertEquals(AWhat + ': the size it names', Int64(ABytes), R.DataSize);
    D := ReadAll(R, 64 * 1024);
    AssertEquals(AWhat + ': bytes', ABytes, Length(D));
    AssertTrue(AWhat + ': every sample is the one the file was made from', FnvOf(D) = AHash);
    AssertEquals(AWhat + ': no frame was damaged', 0, R.DamagedFrames);
    AssertEquals(AWhat + ': at the end', 1.0, R.GetProgress, 1e-12);
  finally
    R.Free;
  end;
  // and whatever the read sizes
  R := TApeReader.Create(F);
  try
    D := ReadAll(R, AChannels * (OutBits div 8) * 61 + 3);
    AssertEquals(AWhat + ': bytes in small reads', ABytes, Length(D));
    AssertTrue(AWhat + ': the same samples in small reads', FnvOf(D) = AHash);
  finally
    R.Free;
  end;
end;

procedure TTestApe.EveryCompressionLevelIsDecodedExactly;
begin
  CheckFile('fast', APE_D16_1000_B64, APE_D16_1000_HASH, APE_D16_1000_BYTES, 2, 16, 44100, APE_LEVEL_FAST);
  CheckFile('normal', APE_D16_2000_B64, APE_D16_2000_HASH, APE_D16_2000_BYTES, 2, 16, 44100, APE_LEVEL_NORMAL);
  CheckFile('high', APE_D16_3000_B64, APE_D16_3000_HASH, APE_D16_3000_BYTES, 2, 16, 44100, APE_LEVEL_HIGH);
  CheckFile('extra high', APE_D16_4000_B64, APE_D16_4000_HASH, APE_D16_4000_BYTES, 2, 16, 44100, APE_LEVEL_EXTRA_HIGH);
  CheckFile('insane', APE_D16_5000_B64, APE_D16_5000_HASH, APE_D16_5000_BYTES, 2, 16, 44100, APE_LEVEL_INSANE);
  { one signal, so one hash for all five }
  AssertTrue(APE_D16_1000_HASH = APE_D16_5000_HASH);
end;

procedure TTestApe.TwentyFourBitMonoAndEightBit;
begin
  CheckFile('24 bit', APE_D24_2000_B64, APE_D24_2000_HASH, APE_D24_2000_BYTES, 2, 24, 96000, APE_LEVEL_NORMAL);
  CheckFile('mono', APE_M16_4000_B64, APE_M16_4000_HASH, APE_M16_4000_BYTES, 1, 16, 44100, APE_LEVEL_EXTRA_HIGH);
  { 8 bit comes out as 16: twice the bytes of the file's samples }
  CheckFile('8 bit', APE_U8_2000_B64, APE_U8_2000_HASH, APE_U8_2000_BYTES, 1, 8, 22050, APE_LEVEL_NORMAL);
  AssertEquals(2000 * 2, APE_U8_2000_BYTES);
end;

procedure TTestApe.ChannelsThatAreTheSameAreStoredOnce;
var
  R: TApeReader;
  D: TBytes;
  I: Integer;
begin
  CheckFile('same channels', APE_SAME16_2000_B64, APE_SAME16_2000_HASH, APE_SAME16_2000_BYTES, 2, 16, 44100,
    APE_LEVEL_NORMAL);
  R := TApeReader.Create(FDir + 'a.ape');
  try
    D := ReadAll(R, 64 * 1024);
  finally
    R.Free;
  end;
  for I := 0 to Length(D) div 4 - 1 do
    if (D[I * 4] <> D[I * 4 + 2]) or (D[I * 4 + 1] <> D[I * 4 + 3]) then
      Fail(Format('Left and right differ at frame %d', [I]));
  { ... and it is far smaller than the file whose channels differ }
  AssertTrue(Length(BytesOf(APE_SAME16_2000_B64)) * 3 < Length(BytesOf(APE_D16_2000_B64)) * 2);
end;

procedure TTestApe.FiveFramesFourOfThemSilence;
const
  PER_FRAME = 73728;    // the samples of a frame at this level
  SILENT = 4 * PER_FRAME;
  SOUND = 600;
var
  R: TApeReader;
  All, D: TBytes;
  I, At: Integer;
begin
  CheckFile('five frames', APE_SILENT16_1000_B64, APE_SILENT16_1000_HASH, APE_SILENT16_1000_BYTES, 2, 16, 44100, APE_LEVEL_FAST);
  AssertEquals((SILENT + SOUND) * 4, APE_SILENT16_1000_BYTES);
  R := TApeReader.Create(FDir + 'a.ape');
  try
    AssertEquals('Five frames', Int64(5), R.Info.Frames);
    AssertEquals(Int64(PER_FRAME), R.Info.BlocksPerFrame);
    AssertEquals(Int64(SOUND), R.Info.FinalBlocks);
    All := ReadAll(R, 64 * 1024);
    for I := 0 to SILENT * 4 - 1 do
      if All[I] <> 0 then Fail(Format('The first four frames are not silence at byte %d', [I]));
    At := 0;
    for I := SILENT * 4 to High(All) do
      if All[I] <> 0 then Inc(At);
    AssertTrue('The last frame holds sound', At > SOUND);

    // into the last frame
    At := SILENT + 100;
    R.Seek(At / (SILENT + SOUND));
    AssertEquals(At / (SILENT + SOUND), R.GetProgress, 1e-9);
    D := ReadAll(R, 4096);
    AssertEquals((SOUND - 100) * 4, Length(D));
    AssertTrue('The samples from the target on', CompareMem(@D[0], @All[At * 4], Length(D)));

    // back into the frame before it, and across the border between the two
    R.Seek((SILENT - 50) / (SILENT + SOUND));
    D := ReadAll(R, 1000);
    AssertEquals((SOUND + 50) * 4, Length(D));
    AssertTrue('Across the two frames', CompareMem(@D[0], @All[(SILENT - 50) * 4], Length(D)));

    // into the third frame: its samples and all that follow
    At := 2 * PER_FRAME + 12345;
    R.Seek(At / (SILENT + SOUND));
    D := ReadAll(R, 64 * 1024);
    AssertEquals((SILENT + SOUND - At) * 4, Length(D));
    AssertTrue('From the third frame on', CompareMem(@D[0], @All[At * 4], Length(D)));
  finally
    R.Free;
  end;
end;

procedure TTestApe.SeekContinuesAtTheTarget;
const
  FRAMES = 2000;
  SPOTS: array[0..3] of Double = (0.3, 0.0, 0.9995, 0.61);
var
  R: TApeReader;
  All, D: TBytes;
  K, At: Integer;
begin
  R := TApeReader.Create(Save('a.ape', BytesOf(APE_D16_5000_B64)));
  try
    All := ReadAll(R, 64 * 1024);
    AssertEquals(FRAMES * 4, Length(All));
    for K := 0 to High(SPOTS) do
    begin
      R.Seek(SPOTS[K]);
      At := Round(SPOTS[K] * FRAMES);
      D := ReadAll(R, 4 * 97 + 1);
      AssertEquals(Format('From %g: bytes', [SPOTS[K]]), (FRAMES - At) * 4, Length(D));
      AssertTrue(Format('From %g: the samples', [SPOTS[K]]), CompareMem(@D[0], @All[At * 4], Length(D)));
    end;
    R.Seek(1.0);
    AssertEquals('Nothing behind the end', 0, Length(ReadAll(R, 4096)));
    R.Seek(-3);
    AssertEquals('Before the start is the start', FRAMES * 4, Length(ReadAll(R, 4096)));
  finally
    R.Free;
  end;
end;

procedure TTestApe.AChangedFrameIsReportedAndTheNextDecodes;
var
  Data, Frame, Changed, Pcm: TBytes;
  S: TBytesStream;
  Info: TApeInfo;
  Dec: TApeDecoder;
  Size, I: Integer;
begin
  Data := BytesOf(APE_D16_3000_B64);
  S := TBytesStream.Create(Copy(Data));
  try
    ApeReadInfo(S, Info);
  finally
    S.Free;
  end;
  AssertEquals(Int64(1), Info.Frames);
  Size := Integer(Info.DataEnd - Info.Seek[0]);
  AssertTrue(Size > 1000);
  { the frame, a word of zero behind it, and the room the decoder asks for }
  Frame := nil;
  SetLength(Frame, Size + 4 + APE_FRAME_PADDING);
  Move(Data[Info.Seek[0]], Frame[0], Size);
  Pcm := nil;
  SetLength(Pcm, Info.TotalBlocks * 4);

  Dec := TApeDecoder.Create(Info.Level, Info.Bits, Info.Channels);
  try
    AssertTrue('The frame as it is', Dec.DecodeFrame(@Frame[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertTrue(FnvOf(Pcm) = APE_D16_3000_HASH);

    { one byte changed, at several places: the checksum of the frame, its
      first numbers, its middle, its end }
    for I := 0 to 5 do
    begin
      Changed := Copy(Frame);
      case I of
        0: Changed[1] := Changed[1] xor $10;
        1: Changed[9] := Changed[9] xor $01;
        2: Changed[Size div 2] := Changed[Size div 2] xor $80;
        3: Changed[Size - 9] := Changed[Size - 9] xor $04;
        4: FillChar(Changed[Size div 3], Size - Size div 3, $FF);
        5: FillChar(Changed[8], Size - 8, 0);
      end;
      AssertFalse(Format('Change %d is reported', [I]),
        Dec.DecodeFrame(@Changed[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    end;
    { the frame cut short }
    Changed := Copy(Frame);
    FillChar(Changed[Size div 2], Length(Changed) - Size div 2, 0);
    AssertFalse('Half a frame is reported', Dec.DecodeFrame(@Changed[0], Size div 2, 0, Info.TotalBlocks, @Pcm[0]));
    AssertFalse('No bytes at all', Dec.DecodeFrame(@Changed[0], 0, 0, Info.TotalBlocks, @Pcm[0]));

    { ... and the decoder is as good as new for the next frame }
    FillChar(Pcm[0], Length(Pcm), $55);
    AssertTrue('The good frame after them', Dec.DecodeFrame(@Frame[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertTrue(FnvOf(Pcm) = APE_D16_3000_HASH);
    Dec.CheckGuards;
  finally
    Dec.Free;
  end;
end;

procedure TTestApe.Refused(const AData: TBytes; const AMessage, AWhat: string);
var
  S: TBytesStream;
  Info: TApeInfo;
begin
  S := TBytesStream.Create(Copy(AData));
  try
    try
      ApeReadInfo(S, Info);
    except
      on E: EApeFormat do
      begin
        AssertEquals(AWhat, AMessage, E.Message);
        Exit;
      end;
    end;
    Fail(AWhat + ': not refused');
  finally
    S.Free;
  end;
end;

procedure TTestApe.FilesThatAreNotPlayedAreRefusedByName;
var
  Good, D: TBytes;
  I: Integer;
begin
  Good := BytesOf(APE_D16_2000_B64);
  AssertEquals('The descriptor of the test file', DESCRIPTOR, Integer(LE32At(Good, 8)));

  { made before 3.99 }
  D := Copy(Good); PutLE16(D, 4, 3970); Refused(D, ERR_DECODE_APE_OLD, 'version 3.97');
  D := Copy(Good); PutLE16(D, 4, 3980); Refused(D, ERR_DECODE_APE_OLD, 'version 3.98');
  D := Copy(Good); PutLE16(D, 4, 3989); Refused(D, ERR_DECODE_APE_OLD, 'version 3.989');
  { kinds that are not decoded }
  D := Copy(Good); PutLE16(D, DESCRIPTOR + 16, 32); Refused(D, ERR_DECODE_APE_FORMAT, '32 bit');
  D := Copy(Good); PutLE16(D, DESCRIPTOR + 18, 6); Refused(D, ERR_DECODE_APE_FORMAT, 'six channels');
  D := Copy(Good); D[DESCRIPTOR + 3] := D[DESCRIPTOR + 3] or $10; Refused(D, ERR_DECODE_APE_FORMAT, 'floating point');
  D := Copy(Good); D[3] := Ord('F'); Refused(D, ERR_DECODE_APE_FORMAT, 'the floating point kind of file');
  D := Copy(Good); PutLE16(D, 4, 4000); Refused(D, ERR_DECODE_APE_FORMAT, 'a later version');
  { no Monkey's Audio file, or a damaged one }
  D := nil;
  SetLength(D, 300);
  Move('RIFF'[1], D[0], 4);
  Refused(D, ERR_DECODE_APE_INVALID, 'another file');
  Refused(Copy(Good, 0, 5), ERR_DECODE_APE_INVALID, 'five bytes');
  Refused(Copy(Good, 0, 30), ERR_DECODE_APE_INVALID, 'the descriptor cut off');
  Refused(Copy(Good, 0, DESCRIPTOR + 10), ERR_DECODE_APE_INVALID, 'the header cut off');
  Refused(Copy(Good, 0, DESCRIPTOR + 24 + 2), ERR_DECODE_APE_INVALID, 'the table of the frames cut off');
  D := Copy(Good); PutLE16(D, DESCRIPTOR, 2500); Refused(D, ERR_DECODE_APE_INVALID, 'a level there is none of');
  D := Copy(Good); PutLE16(D, DESCRIPTOR + 16, 12); Refused(D, ERR_DECODE_APE_INVALID, '12 bit');
  D := Copy(Good); PutLE16(D, DESCRIPTOR + 18, 0); Refused(D, ERR_DECODE_APE_INVALID, 'no channel');
  D := Copy(Good);
  for I := 0 to 3 do D[DESCRIPTOR + 12 + I] := 0;
  Refused(D, ERR_DECODE_APE_INVALID, 'no frame');
  D := Copy(Good);
  for I := 0 to 3 do D[DESCRIPTOR + 12 + I] := $7F;
  Refused(D, ERR_DECODE_APE_INVALID, 'more frames than the table has');
  D := Copy(Good);
  for I := 0 to 3 do D[DESCRIPTOR + 4 + I] := $7F;
  Refused(D, ERR_DECODE_APE_INVALID, 'frames of two thousand million samples');
  D := Copy(Good);
  for I := 0 to 3 do D[DESCRIPTOR + 20 + I] := 0;
  Refused(D, ERR_DECODE_APE_INVALID, 'no sample rate');
  D := Copy(Good);
  for I := 0 to 3 do D[DESCRIPTOR + 24 + I] := $7F;
  Refused(D, ERR_DECODE_APE_INVALID, 'a frame that begins behind the end of the file');
  D := Copy(Good);
  for I := 0 to 3 do D[8 + I] := $FF;
  Refused(D, ERR_DECODE_APE_INVALID, 'a descriptor larger than the file');
  D := Copy(Good);
  for I := 0 to 3 do D[16 + I] := $FF;
  Refused(D, ERR_DECODE_APE_INVALID, 'a table larger than the file');
end;

procedure TTestApe.ATagInFrontOfTheFileIsPassedOver;
const
  TAG = 10 + 300;
var
  Good, D: TBytes;
  R: TApeReader;
begin
  Good := BytesOf(APE_D16_2000_B64);
  { an ID3v2 tag of 300 bytes, and some padding behind it }
  D := nil;
  SetLength(D, TAG + 7 + Length(Good));
  D[0] := Ord('I'); D[1] := Ord('D'); D[2] := Ord('3'); D[3] := 4;
  D[8] := 300 shr 7;
  D[9] := 300 and 127;
  Move(Good[0], D[TAG + 7], Length(Good));
  R := TApeReader.Create(Save('tagged.ape', D));
  try
    AssertEquals(Int64(TAG + 7) + LE32At(Good, DESCRIPTOR + 24), R.Info.Seek[0]);
    D := ReadAll(R, 64 * 1024);
    AssertEquals(APE_D16_2000_BYTES, Length(D));
    AssertTrue('The samples behind the tag', FnvOf(D) = APE_D16_2000_HASH);
    AssertEquals(0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestApe.TheLoopsInAssemblerGiveThePascalSamples;
var
  Pass: Integer;
begin
  try
    for Pass := 0 to 1 do
    begin
      SetApeSimd(Pass = 1);
      { (a build without the assembler loops runs the Pascal ones twice) }
      CheckFile('normal', APE_D16_2000_B64, APE_D16_2000_HASH, APE_D16_2000_BYTES, 2, 16, 44100, APE_LEVEL_NORMAL);
      CheckFile('high', APE_D16_3000_B64, APE_D16_3000_HASH, APE_D16_3000_BYTES, 2, 16, 44100, APE_LEVEL_HIGH);
      CheckFile('extra high', APE_D16_4000_B64, APE_D16_4000_HASH, APE_D16_4000_BYTES, 2, 16, 44100,
        APE_LEVEL_EXTRA_HIGH);
      CheckFile('insane', APE_D16_5000_B64, APE_D16_5000_HASH, APE_D16_5000_BYTES, 2, 16, 44100, APE_LEVEL_INSANE);
      CheckFile('24 bit', APE_D24_2000_B64, APE_D24_2000_HASH, APE_D24_2000_BYTES, 2, 24, 96000, APE_LEVEL_NORMAL);
      CheckFile('24 bit, loud', APE_L24_3000_B64, APE_L24_3000_HASH, APE_L24_3000_BYTES, 2, 24, 96000, APE_LEVEL_HIGH);
      CheckFile('mono', APE_M16_4000_B64, APE_M16_4000_HASH, APE_M16_4000_BYTES, 1, 16, 44100, APE_LEVEL_EXTRA_HIGH);
    end;
  finally
    SetApeSimd(True);
  end;
end;

procedure TTestApe.FilesMadeFromAiffHoldTheSameSamples;
const
  FLAG_BIG_ENDIAN = 1 shl 9;
  FLAG_SIGNED_8_BIT = 1 shl 11;
var
  S: TBytesStream;
  Info: TApeInfo;
begin
  { the flags say what the original file was; the samples are stored as
    those of a WAV file }
  CheckFile('from a 16 bit AIFF', APE_A16_2000_B64, APE_D16_2000_HASH, APE_D16_2000_BYTES, 2, 16, 44100,
    APE_LEVEL_NORMAL);
  AssertTrue(APE_A16_2000_HASH = APE_D16_2000_HASH);
  S := TBytesStream.Create(BytesOf(APE_A16_2000_B64));
  try
    ApeReadInfo(S, Info);
    AssertTrue('Marked big-endian', (Info.Flags and FLAG_BIG_ENDIAN) <> 0);
  finally
    S.Free;
  end;
  CheckFile('from a signed 8 bit AIFF', APE_A8_2000_B64, APE_U8_2000_HASH, APE_U8_2000_BYTES, 1, 8, 22050,
    APE_LEVEL_NORMAL);
  S := TBytesStream.Create(BytesOf(APE_A8_2000_B64));
  try
    ApeReadInfo(S, Info);
    AssertTrue('Marked signed 8 bit', (Info.Flags and FLAG_SIGNED_8_BIT) <> 0);
  finally
    S.Free;
  end;
end;

procedure TTestApe.TwentyFourBitHasTwoWaysOfCalculating;
var
  Frame, Changed, Pcm: TBytes;
  Info: TApeInfo;
  Dec: TApeDecoder;
  Size: Integer;

  procedure Take(const AB64: string);
  var
    Data: TBytes;
    S: TBytesStream;
  begin
    Data := BytesOf(AB64);
    S := TBytesStream.Create(Copy(Data));
    try
      ApeReadInfo(S, Info);
    finally
      S.Free;
    end;
    AssertEquals(Int64(1), Info.Frames);
    AssertEquals(24, Info.Bits);
    Size := Integer(Info.DataEnd - Info.Seek[0]);
    Frame := nil;
    SetLength(Frame, Size + 4 + APE_FRAME_PADDING);
    Move(Data[Info.Seek[0]], Frame[0], Size);
    Pcm := nil;
    SetLength(Pcm, Info.TotalBlocks * 6);
  end;

begin
  { a quiet file: no sum is large enough for the two ways to differ, so both
    decode it and the decoder stays with the one it has }
  Take(APE_Q24_3000_B64);
  Dec := TApeDecoder.Create(Info.Level, Info.Bits, Info.Channels);
  try
    AssertFalse('It begins the way of the format', Dec.Wide);
    AssertTrue(Dec.DecodeFrame(@Frame[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertTrue(FnvOf(Pcm) = APE_Q24_3000_HASH);
    AssertFalse(Dec.Wide);
    Dec.Wide := True;
    FillChar(Pcm[0], Length(Pcm), $55);
    AssertTrue('The other way decodes a quiet file too', Dec.DecodeFrame(@Frame[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertTrue(FnvOf(Pcm) = APE_Q24_3000_HASH);
    AssertTrue('... and stays', Dec.Wide);
  finally
    Dec.Free;
  end;

  { a loud file: only the way it was made with fits. Begun the other way,
    the decoder finds that out at the first frame and changes }
  Take(APE_L24_3000_B64);
  Dec := TApeDecoder.Create(Info.Level, Info.Bits, Info.Channels);
  try
    Dec.Wide := True;
    AssertTrue('Decoded although begun the other way', Dec.DecodeFrame(@Frame[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertTrue(FnvOf(Pcm) = APE_L24_3000_HASH);
    AssertFalse('The way that fitted is kept', Dec.Wide);

    { a frame that fits neither way is damaged: the way stays as it was }
    Changed := Copy(Frame);
    Changed[Size div 2] := Changed[Size div 2] xor $40;
    AssertFalse(Dec.DecodeFrame(@Changed[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertFalse('Still the way of the format', Dec.Wide);
    AssertTrue(Dec.DecodeFrame(@Frame[0], Size + 4, 0, Info.TotalBlocks, @Pcm[0]));
    AssertTrue(FnvOf(Pcm) = APE_L24_3000_HASH);
    Dec.CheckGuards;
  finally
    Dec.Free;
  end;
end;

procedure TTestApe.TheNamesOfApeFiles;
begin
  AssertTrue(IsApeFile('C:\Music\a.ape'));
  AssertTrue(IsApeFile('C:\Music\a.APE'));
  AssertFalse(IsApeFile('C:\Music\a.apl'));
  AssertTrue('The scanner takes them', IsValidMusicFile('C:\Music\a.ape'));
  AssertEquals('APE', FormatNameOf('C:\Music\a.ape'));
  AssertFalse('Lossless', IsLossyFile('C:\Music\a.ape'));
end;

procedure TTestApe.TheFactoryBuildsItsSource;
var
  C: TPlayThreadConfig;
  S: TAudioSource;
  InRate, OutRate: Integer;
  Buf: TBytes;
begin
  C := Default(TPlayThreadConfig);
  S := CreateSourceFor(C, 0, nil, Save('a.ape', BytesOf(APE_D24_2000_B64)), InRate, OutRate);
  try
    AssertTrue('A source', Assigned(S));
    AssertTrue('Of its own kind', S.FindLayer(TApeSource) <> nil);
    AssertEquals(96000, OutRate);
    AssertEquals(2, Integer(S.GetChannels));
    AssertEquals(24, Integer(S.GetBitsPerSample));
    AssertEquals('Its length', 2000 / 96000, S.GetDuration, 0.0001);
    Buf := nil;
    SetLength(Buf, APE_D24_2000_BYTES);
    AssertEquals('All of its sound in one read', APE_D24_2000_BYTES, S.ReadData(@Buf[0], Length(Buf)));
    AssertTrue(FnvOf(Buf) = APE_D24_2000_HASH);
    AssertEquals(0, DamagedFramesOf(S));
  finally
    S.Free;
  end;
  { 8 bit plays as 16 (and a mono file as the engine hands every mono file on) }
  S := CreateSourceFor(C, 0, nil, Save('b.ape', BytesOf(APE_U8_2000_B64)), InRate, OutRate);
  try
    AssertEquals(22050, OutRate);
    AssertEquals(16, Integer(S.GetBitsPerSample));
    AssertEquals('Its length', 2000 / 22050, S.GetDuration, 0.0001);
  finally
    S.Free;
  end;
end;

procedure TTestPlaybackApe.PlaysBitPerfect;
var
  D, Want: TBytes;
  R: TApeReader;
  B: TBytes;
  S: string;
  I, Frames, N, Total: Integer;
begin
  { five frames, four of them silence, then sound }
  S := DecodeStringBase64(APE_SILENT16_1000_B64);
  B := nil;
  SetLength(B, Length(S));
  Move(S[1], B[0], Length(S));
  WriteFileBytes(FDir + 'a.ape', B);
  Want := nil;
  SetLength(Want, APE_SILENT16_1000_BYTES);
  R := TApeReader.Create(FDir + 'a.ape');
  try
    Total := 0;
    while Total < Length(Want) do
    begin
      N := R.ReadData(@Want[Total], Length(Want) - Total);
      if N = 0 then Break;
      Inc(Total, N);
    end;
    AssertEquals(Length(Want), Total);
  finally
    R.Free;
  end;
  Frames := Length(Want) div 4;

  Play(FDir + 'a.ape');
  AssertTrue('The thread ends by itself', WaitForEnd(30000));
  CheckNoError;
  AssertEquals('At the rate of the file', 44100, Integer(FRecorder.Opens(0).Rate));
  D := FRecorder.Data;
  AssertTrue('All frames were played', Length(D) >= Frames * 8);
  // the 16-bit samples padded to the 32 bits of the device
  for I := 0 to Frames * 2 - 1 do
    if PInteger(@D[I * 4])^ <> Integer(PSmallInt(@Want[I * 2])^) * 65536 then
      Fail(Format('Sample %d', [I]));
  CheckSilence('After the last frame', D, Frames * 8, Length(D));
  AssertTrue('Bit-perfect', FThread.IsBitPerfect);
end;

{ ---- the bytes of a tag ---- }

function LE32Str(V: Cardinal): AnsiString;
begin
  Result := AnsiChar(V and $FF) + AnsiChar((V shr 8) and $FF) + AnsiChar((V shr 16) and $FF) + AnsiChar(V shr 24);
end;

function ApeItem(const AKey: AnsiString; AFlags: Cardinal; const AValue: AnsiString): AnsiString;
begin
  Result := LE32Str(Length(AValue)) + LE32Str(AFlags) + AKey + #0 + AValue;
end;

function ApeTagBytes(const AItems: AnsiString; ACount: Integer; AVersion: Integer): AnsiString;
var
  Foot: AnsiString;
begin
  Foot := 'APETAGEX' + LE32Str(AVersion) + LE32Str(Length(AItems) + 32) + LE32Str(ACount);
  if AVersion >= 2000 then
    Result := Foot + LE32Str($A0000000) + StringOfChar(#0, 8) + AItems + Foot + LE32Str($80000000) + StringOfChar(#0, 8)
  else
    Result := AItems + Foot + LE32Str(0) + StringOfChar(#0, 8);
end;

const
  KIND_BINARY = 2;
  KIND_LINK = 4;
  READ_ONLY = 1;
  TAG_ITEMS = 10;

function PngPicture: AnsiString;
begin
  Result := #$89'PNG'#13#10#26#10 + StringOfChar(#9, 700) + #0#0#5;
end;

function ItemTitle: AnsiString;   begin Result := ApeItem('TITLE', 0, 'The title'); end;
function ItemArtist: AnsiString;  begin Result := ApeItem('Artist', 0, 'First artist'#0'Second artist'); end;
function ItemBand: AnsiString;    begin Result := ApeItem('Album Artist', 0, 'The band'); end;
function ItemYear: AnsiString;    begin Result := ApeItem('Year', 0, '2019'); end;
function ItemTrack: AnsiString;   begin Result := ApeItem('Track', 0, '3/12'); end;
function ItemPrivate: AnsiString; begin Result := ApeItem('Private Data', KIND_BINARY, #1#0#2#0#0#255'xyz'); end;
function ItemLink: AnsiString;    begin Result := ApeItem('File', KIND_LINK, 'http://example.invalid/x'); end;
function ItemLabel: AnsiString;   begin Result := ApeItem('Publisher', READ_ONLY, 'A label'); end;
function ItemGain: AnsiString;    begin Result := ApeItem('replaygain_track_gain', 0, '-6.50 dB'); end;
function ItemCover: AnsiString;
begin
  Result := ApeItem('Cover Art (Front)', KIND_BINARY, 'Cover Art (Front).png'#0 + PngPicture);
end;

function TagItems: AnsiString;
begin
  Result := ItemTitle + ItemArtist + ItemBand + ItemYear + ItemTrack + ItemPrivate + ItemLink + ItemLabel +
    ItemGain + ItemCover;
end;

function ApeFileWithTags: AnsiString;
begin
  Result := DecodeStringBase64(APE_D16_2000_B64) + ApeTagBytes(TagItems, TAG_ITEMS);
end;

function FileText(const AFile: string): AnsiString;
var
  B: TBytes;
begin
  B := ReadFileBytes(AFile);
  Result := '';
  SetString(Result, PAnsiChar(@B[0]), Length(B));
end;

procedure SaveText(const AFile: string; const AData: AnsiString);
var
  B: TBytes;
begin
  B := nil;
  SetLength(B, Length(AData));
  Move(AData[1], B[0], Length(AData));
  WriteFileBytes(AFile, B);
end;

function CountFiles(const ADir: string): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(ADir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then Inc(Result);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
end;

procedure TTestApe.TheLibraryReadsItsPropertiesAndTags;
var
  M: TAudioMetadata;
  F: string;
begin
  F := FDir + 'a.ape';
  SaveText(F, ApeFileWithTags);
  M := ReadTrackMetadata(F, False);
  AssertTrue(M.ReadOk);
  AssertEquals(44100, M.SampleRate);
  AssertEquals(16, M.BitDepth);
  AssertEquals(2, M.Channels);
  AssertEquals('The title', M.Title);
  AssertEquals('The band', M.AlbumArtist);
  AssertTrue('Its cover is seen', M.HasCover);
end;

{ ---- TTestApeTags ---- }

procedure TTestApeTags.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestApeTags.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestApeTags.SetField(const AFile, AField, AValue: string): string;
var
  R: TTagReader;
  I: Integer;
begin
  R := GetFileTagsObject(AFile);
  try
    if R.LoadFailed then
      Exit('not loaded');
    if AValue = '' then
    begin
      for I := R.Tags.Count - 1 downto 0 do
        if SameText(R.Tags.Frames[I].ID, AField) then
          R.Tags.Remove(R.Tags.Frames[I]);
    end
    else
      R.Tags.SetFrameValue(AField, AValue, TVorbisFrame);
    if R.UpdateFile then
      Result := ''
    else
      Result := 'not saved: ' + R.LastUpdateError;
  finally
    R.Free;
  end;
end;

function TTestApeTags.Field(const AFile, AField: string): string;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    Result := R.Tags.GetFrameValue(AField);
  finally
    R.Free;
  end;
end;

procedure TTestApeTags.CheckSound(const AFile: string);
var
  R: TApeReader;
  D: TBytes;
begin
  R := TApeReader.Create(AFile);
  try
    D := ReadAll(R, 64 * 1024);
    AssertEquals('The length of the sound', APE_D16_2000_BYTES, Length(D));
    AssertTrue('Every sample as before', FnvOf(D) = APE_D16_2000_HASH);
    AssertEquals(0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestApeTags.AFileWithoutTagsGetsThem;
var
  F: string;
  Plain, After: AnsiString;
  R: TTagReader;
begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  F := FDir + 'a.ape';
  SaveText(F, Plain);
  R := GetFileTagsObject(F);
  try
    AssertTrue('Its own reader', R is TApeTagReader);
    AssertFalse(R.LoadFailed);
    AssertEquals('No field', 0, R.Tags.Count);
    AssertEquals(44100, R.MediaProperty.Sampling);
    AssertEquals(16, R.MediaProperty.BitDepth);
    AssertEquals(2, R.MediaProperty.Channels);
    AssertEquals('2000 frames at 44.1 kHz', Int64(45), R.Duration);
  finally
    R.Free;
  end;

  AssertEquals('Saved', '', SetField(F, 'TITLE', 'A title for a file that had none'));
  AssertEquals('', SetField(F, 'ALBUMARTIST', 'The band'));
  AssertEquals('', SetField(F, 'REPLAYGAIN_TRACK_GAIN', '-1.00 dB'));
  AssertEquals('', SetField(F, 'WORK', 'Suite'));
  AssertEquals('A title for a file that had none', Field(F, 'TITLE'));
  AssertEquals('The band', Field(F, 'ALBUMARTIST'));
  AssertEquals('-1.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('Suite', Field(F, 'WORK'));
  After := FileText(F);
  AssertTrue('Everything in front of the tag is the file as it was', Copy(After, 1, Length(Plain)) = Plain);
  { the names other programs know }
  AssertTrue(Pos(ApeItem('Title', 0, 'A title for a file that had none'), After) > Length(Plain));
  AssertTrue(Pos(ApeItem('Album Artist', 0, 'The band'), After) > 0);
  AssertTrue(Pos(ApeItem('replaygain_track_gain', 0, '-1.00 dB'), After) > 0);
  AssertTrue(Pos(ApeItem('WORK', 0, 'Suite'), After) > 0);
  AssertTrue('It ends with the foot of the tag', Copy(After, Length(After) - 31, 8) = 'APETAGEX');
  AssertEquals('No file of the save is left', 1, CountFiles(FDir));
  CheckSound(F);
end;

procedure TTestApeTags.ASaveKeepsEveryItemThatWasNotEdited;
var
  F: string;
  Before, After, Plain: AnsiString;
  R: TTagReader;
  I, N, Last, P: Integer;
  Kept: array[0..8] of AnsiString;
begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  Before := ApeFileWithTags;
  F := FDir + 'a.ape';
  SaveText(F, Before);

  { what it shows }
  AssertEquals('The title', Field(F, 'TITLE'));
  AssertEquals('The band', Field(F, 'ALBUMARTIST'));
  AssertEquals('2019', Field(F, 'DATE'));
  AssertEquals('3/12', Field(F, 'TRACKNUMBER'));
  AssertEquals('-6.50 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('A label', Field(F, 'PUBLISHER'));
  R := GetFileTagsObject(F);
  try
    N := 0;
    for I := 0 to R.Tags.Count - 1 do
      if SameText(R.Tags.Frames[I].ID, 'ARTIST') then Inc(N);
    AssertEquals('Two artists', 2, N);
    AssertEquals('No field for the binary item or the link', '', R.Tags.GetFrameValue('PRIVATE DATA') + R.Tags.GetFrameValue('FILE'));
    AssertEquals(1, R.Tags.ImageCount);
  finally
    R.Free;
  end;

  AssertEquals('Saved', '', SetField(F, 'TITLE', 'A new and much longer title than before'));
  AssertEquals('', SetField(F, 'ALBUM', 'The album'));
  After := FileText(F);
  AssertEquals('A new and much longer title than before', Field(F, 'TITLE'));
  AssertEquals('The album', Field(F, 'ALBUM'));
  AssertTrue('Everything in front of the tag is the file as it was', Copy(After, 1, Length(Plain)) = Plain);

  { every other item byte for byte, in the order it had }
  Kept[0] := ItemArtist; Kept[1] := ItemBand; Kept[2] := ItemYear; Kept[3] := ItemTrack; Kept[4] := ItemPrivate;
  Kept[5] := ItemLink; Kept[6] := ItemLabel; Kept[7] := ItemGain; Kept[8] := ItemCover;
  Last := Length(Plain);
  for I := 0 to High(Kept) do
  begin
    P := Pos(Kept[I], After);
    AssertTrue(Format('Item %d is there and behind the one before it', [I]), P > Last);
    Last := P;
  end;
  AssertEquals('The old title is gone', 0, Pos(ItemTitle, After));
  AssertTrue('The title under the name it had', Pos(ApeItem('TITLE', 0, 'A new and much longer title than before'), After) > 0);
  AssertTrue('The new field behind the others', Pos(ApeItem('Album', 0, 'The album'), After) > Last);
  AssertEquals('The file grew by what was added',
    Length(Before) + Length('A new and much longer title than before') - Length('The title')
    + Length(ApeItem('Album', 0, 'The album')), Length(After));
  { the count of the items, in the foot }
  AssertEquals(TAG_ITEMS + 1, Ord(After[Length(After) - 15]));
  CheckSound(F);

  { an item that may not be changed keeps its mark when it is }
  AssertEquals('', SetField(F, 'PUBLISHER', 'Another label'));
  AssertTrue(Pos(ApeItem('Publisher', READ_ONLY, 'Another label'), FileText(F)) > 0);
end;

procedure TTestApeTags.ASaveWithoutAChangeLeavesTheFileAsItWas;
var
  F: string;
  Before: AnsiString;
  R: TTagReader;
begin
  Before := ApeFileWithTags;
  F := FDir + 'a.ape';
  SaveText(F, Before);
  AssertEquals('Saved', '', SetField(F, 'TITLE', 'The title'));
  AssertTrue('Byte for byte the file it was', FileText(F) = Before);
  R := GetFileTagsObject(F);
  try
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('Also with nothing set at all', FileText(F) = Before);
end;

procedure TTestApeTags.ATagOfTheFirstVersionIsWrittenAsTheSecond;
var
  F: string;
  Plain, Old, After: AnsiString;
begin
  { no head, and text that is not UTF-8 }
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  { ... and flags that mean nothing: what the second version reads as "other data" }
  Old := ApeItem('Title', 0, 'Caf'#$E9) + ApeItem('Artist', 0, 'Plain') + ApeItem('Album', 2, 'An album');
  F := FDir + 'a.ape';
  SaveText(F, Plain + ApeTagBytes(Old, 3, 1000));
  AssertEquals('Every item of the first version is text', 'An album', Field(F, 'ALBUM'));
  AssertEquals('Read as western European text', 'Caf'#$C3#$A9, Field(F, 'TITLE'));
  AssertEquals('Plain', Field(F, 'ARTIST'));

  AssertEquals('Saved', '', SetField(F, 'ARTIST', 'Another'));
  After := FileText(F);
  AssertEquals('Another', Field(F, 'ARTIST'));
  AssertEquals('Caf'#$C3#$A9, Field(F, 'TITLE'));
  { under the mark of the second version text is UTF-8: an item that was not
    edited is written as it was read, not as its bytes were }
  AssertTrue('The item that was not edited, as UTF-8', Pos(ApeItem('Title', 0, 'Caf'#$C3#$A9), After) > 0);
  AssertEquals('... and not as the bytes it had', 0, Pos(ApeItem('Title', 0, 'Caf'#$E9), After));
  AssertTrue('Its flags are those of text', Pos(ApeItem('Album', 0, 'An album'), After) > 0);
  AssertTrue('The sound in front of the tag', Copy(After, 1, Length(Plain)) = Plain);
  AssertTrue('Now with a head: the marker stands right behind the sound',
    Copy(After, Length(Plain) + 1, 8) = 'APETAGEX');
  { edited, it becomes UTF-8 }
  AssertEquals('', SetField(F, 'TITLE', 'Caf'#$C3#$A9' two'));
  AssertTrue(Pos(ApeItem('Title', 0, 'Caf'#$C3#$A9' two'), FileText(F)) > 0);
  CheckSound(F);
end;

procedure TTestApeTags.SeveralValuesAndFieldsRemoved;
var
  F: string;
  Plain, After: AnsiString;
  R: TTagReader;
  I: Integer;
  Fr: TVorbisFrame;
begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  F := FDir + 'a.ape';
  SaveText(F, ApeFileWithTags);

  { three artists where there were two }
  R := GetFileTagsObject(F);
  try
    for I := R.Tags.Count - 1 downto 0 do
      if SameText(R.Tags.Frames[I].ID, 'ARTIST') then R.Tags.Remove(R.Tags.Frames[I]);
    for I := 1 to 3 do
    begin
      Fr := TVorbisFrame.Create('ARTIST');
      Fr.AsString := 'Artist ' + IntToStr(I);
      R.Tags.Add(Fr);
    end;
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  After := FileText(F);
  AssertTrue('One item, the values divided by zero bytes',
    Pos(ApeItem('Artist', 0, 'Artist 1'#0'Artist 2'#0'Artist 3'), After) > 0);

  { a field removed: its item is gone, the others stay }
  AssertEquals('', SetField(F, 'DATE', ''));
  After := FileText(F);
  AssertEquals(0, Pos(ItemYear, After));
  AssertEquals('', Field(F, 'DATE'));
  AssertTrue(Pos(ItemTrack, After) > 0);
  AssertEquals(TAG_ITEMS - 1, Ord(After[Length(After) - 15]));

  { everything removed: no tag is left, and the file is the plain one }
  R := GetFileTagsObject(F);
  try
    for I := R.Tags.Count - 1 downto 0 do R.Tags.Remove(R.Tags.Frames[I]);
    R.Tags.ClearImages;
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  After := FileText(F);
  { (the binary item, the link and the item no field shows are still there) }
  AssertTrue(Pos(ItemPrivate, After) > 0);
  AssertTrue(Pos(ItemLink, After) > 0);
  AssertEquals(0, Pos('The title', After));
  AssertEquals(0, Pos('Cover Art', After));
  AssertTrue(Copy(After, 1, Length(Plain)) = Plain);
  CheckSound(F);

  { a file whose tag had fields alone ends as the plain file }
  SaveText(F, Plain + ApeTagBytes(ItemTitle + ItemTrack, 2));
  R := GetFileTagsObject(F);
  try
    for I := R.Tags.Count - 1 downto 0 do R.Tags.Remove(R.Tags.Frames[I]);
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('No tag at all', FileText(F) = Plain);
end;

procedure TTestApeTags.TheCoverIsReadReplacedAndRemoved;
var
  F: string;
  Before, NewPic: AnsiString;
  R: TTagReader;
  Pic: TImageElement;

  procedure SetCover(const AData: AnsiString);
  begin
    R := GetFileTagsObject(F);
    try
      R.Tags.ClearImages;
      if AData <> '' then
      begin
        Pic := TImageElement.Create;
        Pic.MIMEType := 'image/jpeg';
        Pic.PictureType := 3;
        Pic.Image.WriteBuffer(AData[1], Length(AData));
        Pic.Image.Position := 0;
        R.Tags.AddImage(Pic);
      end;
      AssertTrue('Saved', R.UpdateFile);
    finally
      R.Free;
    end;
  end;

  function CoverOf(out AMime: string): AnsiString;
  var
    Rd: TTagReader;
  begin
    Result := '';
    AMime := '';
    Rd := GetFileTagsObject(F);
    try
      if Rd.Tags.ImageCount > 0 then
      begin
        SetLength(Result, Rd.Tags.Images[0].Image.Size);
        Rd.Tags.Images[0].Image.Position := 0;
        Rd.Tags.Images[0].Image.ReadBuffer(Result[1], Length(Result));
        AMime := Rd.Tags.Images[0].MIMEType;
        AssertEquals('The front cover', 3, Rd.Tags.Images[0].PictureType);
      end;
    finally
      Rd.Free;
    end;
  end;

var
  Mime: string;
begin
  NewPic := #$FF#$D8#$FF#$E0 + StringOfChar(#3, 2000) + #0#0;
  Before := ApeFileWithTags;
  F := FDir + 'a.ape';
  SaveText(F, Before);
  AssertTrue('The picture of the file, without the name in front of it', CoverOf(Mime) = PngPicture);
  AssertEquals('image/png', Mime);

  { a reader that wants the text alone has no picture, and does not save }
  R := GetFileTagsObject(F, True);
  try
    AssertEquals('The title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals(0, R.Tags.ImageCount);
    R.Tags.SetFrameValue('TITLE', 'Not to be saved', TVorbisFrame);
    AssertFalse('It refuses to save', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('The file as it was', FileText(F) = Before);

  SetCover(NewPic);
  AssertTrue('The new picture', CoverOf(Mime) = NewPic);
  AssertEquals('image/jpeg', Mime);
  AssertEquals('The old one is gone', 0, Pos(PngPicture, FileText(F)));
  AssertTrue('As other programs write it',
    Pos(ApeItem('Cover Art (Front)', KIND_BINARY, 'Cover Art (Front).jpg'#0 + NewPic), FileText(F)) > 0);
  AssertEquals('The title stays', 'The title', Field(F, 'TITLE'));
  AssertTrue('And the binary item', Pos(ItemPrivate, FileText(F)) > 0);
  CheckSound(F);

  SetCover('');
  AssertTrue('No picture', CoverOf(Mime) = '');
  AssertEquals(0, Pos('Cover Art', FileText(F)));
  CheckSound(F);

  SetCover(NewPic);
  AssertTrue('A picture for a file that has none', CoverOf(Mime) = NewPic);
  CheckSound(F);
end;

procedure TTestApeTags.AnId3v1TagFollowsTheFieldsThatAreEdited;
const
  V1_FIELDS: array[0..6] of string = ('TITLE', 'ARTIST', 'ALBUM', 'DATE', 'COMMENT', 'TRACKNUMBER', 'GENRE');
var
  F: string;
  Plain, V1, V1New, After: AnsiString;
  I: Integer;

  function Padded(const S: AnsiString; ALen: Integer): AnsiString;
  begin
    Result := S + StringOfChar(#0, ALen - Length(S));
  end;

begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  { title, artist, album, year, comment with a track number, genre }
  V1 := 'TAG' + Padded('Old title', 30) + Padded('Old artist', 30) + Padded('Old album', 30) + '1999' +
    Padded('A comment', 28) + #0#7 + #8;
  AssertEquals(128, Length(V1));

  { alone: its fields are shown }
  F := FDir + 'a.ape';
  SaveText(F, Plain + V1);
  AssertEquals('Old title', Field(F, 'TITLE'));
  AssertEquals('Old artist', Field(F, 'ARTIST'));
  AssertEquals('1999', Field(F, 'DATE'));
  AssertEquals('7', Field(F, 'TRACKNUMBER'));
  AssertEquals('Jazz', Field(F, 'GENRE'));
  AssertEquals('Saved', '', SetField(F, 'ALBUM', 'A new album'));
  After := FileText(F);
  AssertTrue('The sound', Copy(After, 1, Length(Plain)) = Plain);
  V1New := 'TAG' + Padded('Old title', 30) + Padded('Old artist', 30) + Padded('A new album', 30) + '1999' +
    Padded('A comment', 28) + #0#7 + #8;
  AssertTrue('The ID3v1 tag is still the end of the file: the new album, the rest as it was',
    Copy(After, Length(After) - 127, 128) = V1New);
  AssertTrue('The foot of the new tag in front of it', Copy(After, Length(After) - 127 - 32, 8) = 'APETAGEX');
  AssertEquals('A new album', Field(F, 'ALBUM'));
  AssertEquals('The fields it showed are in the new tag', 'Old title', Field(F, 'TITLE'));
  AssertTrue(Pos(ApeItem('Title', 0, 'Old title'), After) > 0);
  CheckSound(F);

  { a track number and a genre of its list; a comment that takes all the room }
  AssertEquals('', SetField(F, 'TRACKNUMBER', '12/20'));
  AssertEquals('', SetField(F, 'GENRE', 'Rock'));
  After := FileText(F);
  AssertEquals(12, Ord(After[Length(After) - 1]));
  AssertEquals('The number of Rock', 17, Ord(After[Length(After)]));

  { alone again, and every field cleared: nothing comes back, the file is its sound }
  SaveText(F, Plain + V1);
  for I := 0 to High(V1_FIELDS) do
  begin
    AssertEquals(V1_FIELDS[I], '', SetField(F, V1_FIELDS[I], ''));
    AssertEquals(V1_FIELDS[I] + ' does not come back', '', Field(F, V1_FIELDS[I]));
  end;
  AssertEquals('The first one cleared is still gone', '', Field(F, 'TITLE'));
  AssertEquals('No tag is left: the file is as long as the sound', Length(Plain), Length(FileText(F)));
  AssertTrue('... and is the sound', FileText(F) = Plain);

  { behind an APE tag: the APE tag is the one shown and changed }
  SaveText(F, ApeFileWithTags + V1);
  AssertEquals('The title', Field(F, 'TITLE'));
  AssertEquals('', SetField(F, 'TITLE', 'Changed'));
  After := FileText(F);
  AssertEquals('Changed', Field(F, 'TITLE'));
  V1New := 'TAG' + Padded('Changed', 30) + Copy(V1, 34, 95);
  AssertTrue('The title in the ID3v1 tag too, the rest as it was', Copy(After, Length(After) - 127, 128) = V1New);
  AssertTrue(Pos(ItemCover, After) > 0);
  AssertTrue(Copy(After, 1, Length(Plain)) = Plain);
  CheckSound(F);

  { a save that changes nothing leaves an ID3v1 tag that says other things as it is }
  SaveText(F, ApeFileWithTags + V1);
  AssertEquals('', SetField(F, 'TITLE', 'The title'));
  AssertTrue('Byte for byte the file it was', FileText(F) = ApeFileWithTags + V1);
end;

procedure TTestApeTags.TheNamesOfTheFields;
begin
  AssertEquals('TITLE', ApeFieldName('Title'));
  AssertEquals('TITLE', ApeFieldName('TITLE'));
  AssertEquals('ALBUMARTIST', ApeFieldName('Album Artist'));
  AssertEquals('ALBUMARTIST', ApeFieldName('albumartist'));
  AssertEquals('DATE', ApeFieldName('Year'));
  AssertEquals('TRACKNUMBER', ApeFieldName('track'));
  AssertEquals('DISCNUMBER', ApeFieldName('Disc'));
  AssertEquals('REPLAYGAIN_ALBUM_GAIN', ApeFieldName('replaygain_album_gain'));
  AssertEquals('WORK', ApeFieldName('Work'));
  AssertEquals('Title', ApeKeyName('TITLE'));
  AssertEquals('Album Artist', ApeKeyName('ALBUMARTIST'));
  AssertEquals('Year', ApeKeyName('DATE'));
  AssertEquals('Track', ApeKeyName('TRACKNUMBER'));
  AssertEquals('replaygain_album_peak', ApeKeyName('REPLAYGAIN_ALBUM_PEAK'));
  AssertEquals('WORK', ApeKeyName('WORK'));
end;

initialization
  RegisterTest(TTestApe);
  RegisterTest(TTestApeTags);
  RegisterTest(TTestPlaybackApe);

end.
