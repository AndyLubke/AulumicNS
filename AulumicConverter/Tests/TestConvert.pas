unit TestConvert;

{ ==============================================================================
  Aulumic Converter tests - TestConvert
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The conversion of one file: what the new file holds, what happens to a
  target that is there or in use, and that nothing is left behind when a
  conversion does not end well.

  The source files are valid WAV files written here byte by byte (not by the
  program's own writer), in a scratch folder under %TEMP%.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACConvert, ACWriters;

type
  TByteArray = array of Byte;

  { TTestConvert }

  TTestConvert = class(TTestCase)
  private
    FDir: string;
    FOpt: TConvertOptions;
    FRes: TConvertResult;
    FAsked: Integer;
    FStopAt: Double;
    FCalls: Integer;
    procedure DeleteTree(const ADir: string);
    procedure MakeWav(const AName: string; ARate, AChannels, ABits, AFrames: Integer; AMask: Cardinal = 0);
    function Decode(const AName: string; out ARate, AChannels, ABits: Integer): TByteArray;
    function Sound(const AName: string): TByteArray;
    function FileBytes(const AName: string): TByteArray;
    function Sample(const A: TByteArray; AIndex, ABits: Integer): Integer;
    function Leftovers: Integer;
    function Convert(const ASource, ATarget: string): Boolean;
    function StopSoon(AStage: TConvertStage; AFraction: Double): Boolean;
    function StopAtThird: Boolean;
    procedure AssertSame(const AMsg: string; const A, B: TByteArray);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AFileThatKeepsItsFormatIsCopiedSampleForSample;
    procedure AiffAndBackGivesTheSameSamples;
    procedure OneChannelStaysOneChannel;
    procedure SixChannelsAreCopiedWhenNothingElseChanges;
    procedure SixChannelsAreMixedWhenAskedOrResampled;
    procedure ANewRateGivesThatRate;
    procedure TheHighestRatesInEveryFormat;
    procedure FewerBitsAreRoundedWithDither;
    procedure MoreBitsHoldTheSameSamples;
    procedure ATargetThatIsThereIsLeft;
    procedure ATargetIsReplacedWhenAsked;
    procedure ATargetGetsANumberWhenAsked;
    procedure ATargetInUseIsReportedAndLeft;
    procedure ANameAnotherConversionHoldsIsPassedOver;
    procedure ASourceByAnotherNameIsNotReplaced;
    procedure LookingAtAFolderStopsWhenAsked;
    procedure TheSourceIsNeverTheTarget;
    procedure AStoppedConversionLeavesNothing;
    procedure WhatCannotBeConvertedIsRefused;
    procedure ALargeWavTakesTheLargeForm;
    procedure MoreThanAnAiffHoldsIsRefused;
    procedure TheRateOfAnAiffHeader;
    procedure ATrackOfACueSheetIsItsPartOfTheFile;
    procedure AVorbisFileBecomesALosslessFileOfItsSamples;
    procedure AnOpusFileBecomesALosslessFileOfItsSamples;
    procedure AWmaLosslessFileBecomesAFileOfItsSamples;
  end;

implementation

uses
  base64, AuAudioTypes, ALReaders, ALSourceFactory, ALCueSheet;

{$I ..\..\Tests\VorbisFixtures.inc}
{$I ..\..\Tests\OpusFixtures.inc}
{$I ..\..\Tests\WmaFixtures.inc}

{$push}{$R-}{$Q-}
function NextSeed(ASeed: Cardinal): Cardinal;
begin
  Result := ASeed * 1664525 + 1013904223;
end;
{$pop}

procedure TTestConvert.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('AulumicConverterTests-%d', [GetProcessID]) + PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
  { the folder is a new one for every test }
  ForgetCueSheets;
  FOpt := DefaultConvertOptions;
  FStopAt := 2;
  FCalls := 0;
end;

procedure TTestConvert.TearDown;
begin
  DeleteTree(FDir);
end;

procedure TTestConvert.DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  D: string;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  if not DirectoryExists(D) then Exit;
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then DeleteTree(D + SR.Name)
      else SysUtils.DeleteFile(D + SR.Name);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

{ A tone per channel with a little noise on it, so every bit of a sample is
  in use and no two channels are alike }
procedure TTestConvert.MakeWav(const AName: string; ARate, AChannels, ABits, AFrames: Integer; AMask: Cardinal);
const
  GUID_TAIL: array[0..13] of Byte = ($00, $00, $00, $00, $10, $00, $80, $00, $00, $AA, $00, $38, $9B, $71);
var
  F: TFileStream;
  Data: array of Byte;
  I, C, P, Step, V: Integer;
  Seed: Cardinal;
  Ext: Boolean;

  procedure L16(X: Word); begin F.WriteBuffer(X, 2); end;
  procedure L32(X: Cardinal); begin F.WriteBuffer(X, 4); end;
  procedure Tag(const S: string); begin F.WriteBuffer(S[1], 4); end;

begin
  Step := ABits div 8;
  Data := nil;
  SetLength(Data, AFrames * AChannels * Step);
  Seed := 12345;
  P := 0;
  for I := 0 to AFrames - 1 do
    for C := 0 to AChannels - 1 do
    begin
      Seed := NextSeed(Seed);
      V := Round(Sin(2 * Pi * (220 + 110 * C) * I / ARate) * 0.4 * 2147483647) +
        (Integer(Seed shr 12) - 524288) * 16;
      V := SarLongint(V, 32 - ABits);
      Data[P] := Byte(V and $FF);
      Data[P + 1] := Byte((V shr 8) and $FF);
      if Step > 2 then Data[P + 2] := Byte((V shr 16) and $FF);
      if Step > 3 then Data[P + 3] := Byte((V shr 24) and $FF);
      Inc(P, Step);
    end;
  Ext := (AMask <> 0) or (AChannels > 2);
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    Tag('RIFF');
    if Ext then L32(60 + Length(Data)) else L32(36 + Length(Data));
    Tag('WAVE');
    Tag('fmt ');
    if Ext then L32(40) else L32(16);
    if Ext then L16($FFFE) else L16(1);
    L16(AChannels);
    L32(ARate);
    L32(ARate * AChannels * Step);
    L16(AChannels * Step);
    L16(ABits);
    if Ext then
    begin
      L16(22);
      L16(ABits);
      L32(AMask);
      L16(1);
      F.WriteBuffer(GUID_TAIL, SizeOf(GUID_TAIL));
    end;
    Tag('data');
    L32(Length(Data));
    F.WriteBuffer(Data[0], Length(Data));
  finally
    F.Free;
  end;
end;

function TTestConvert.Decode(const AName: string; out ARate, AChannels, ABits: Integer): TByteArray;
var
  Src: TAudioSource;
  Buf: array[0..65535] of Byte;
  Got, N, Whole: Integer;
begin
  Result := nil;
  Src := CreatePcmFileSource(FDir + AName);
  AssertNotNull('a file the decoders know: ' + AName, Src);
  try
    ARate := Src.GetSampleRate;
    AChannels := Src.GetChannels;
    ABits := Src.GetBitsPerSample;
    Whole := SizeOf(Buf) - SizeOf(Buf) mod (AChannels * (ABits div 8));
    N := 0;
    repeat
      Got := Src.ReadData(@Buf[0], Whole);
      if Got <= 0 then Break;
      SetLength(Result, N + Got);
      Move(Buf[0], Result[N], Got);
      Inc(N, Got);
    until False;
  finally
    Src.Free;
  end;
end;

function TTestConvert.Sound(const AName: string): TByteArray;
var
  R, C, B: Integer;
begin
  Result := Decode(AName, R, C, B);
end;

function TTestConvert.FileBytes(const AName: string): TByteArray;
var
  F: TFileStream;
begin
  Result := nil;
  F := TFileStream.Create(FDir + AName, fmOpenRead or fmShareDenyNone);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then F.ReadBuffer(Result[0], F.Size);
  finally
    F.Free;
  end;
end;

function TTestConvert.Sample(const A: TByteArray; AIndex, ABits: Integer): Integer;
var
  P: Integer;
begin
  P := AIndex * (ABits div 8);
  case ABits of
    16: Result := SmallInt(A[P] or (A[P + 1] shl 8));
    24: begin
          Result := A[P] or (A[P + 1] shl 8) or (A[P + 2] shl 16);
          if Result >= $800000 then Dec(Result, $1000000);
        end;
  else
    Result := Integer(Cardinal(A[P]) or (Cardinal(A[P + 1]) shl 8) or (Cardinal(A[P + 2]) shl 16) or
      (Cardinal(A[P + 3]) shl 24));
  end;
end;

{ files in the scratch folder that a conversion would have had to tidy }
function TTestConvert.Leftovers: Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(FDir + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if Pos('.~.', SR.Name) > 0 then Inc(Result);
    until FindNext(SR) <> 0;
  finally
    FindClose(SR);
  end;
end;

function TTestConvert.StopSoon(AStage: TConvertStage; AFraction: Double): Boolean;
begin
  Inc(FCalls);
  Result := not ((AStage = cgConvert) and (AFraction >= FStopAt));
end;

function TTestConvert.Convert(const ASource, ATarget: string): Boolean;
begin
  Result := ConvertFile(FDir + ASource, FDir + ATarget, FOpt, @StopSoon, FRes);
end;

procedure TTestConvert.AssertSame(const AMsg: string; const A, B: TByteArray);
begin
  AssertEquals(AMsg + ': length', Length(A), Length(B));
  if Length(A) > 0 then
    AssertTrue(AMsg + ': bytes', CompareMem(@A[0], @B[0], Length(A)));
end;

procedure TTestConvert.AFileThatKeepsItsFormatIsCopiedSampleForSample;
var
  Before, New: TByteArray;
  R, C, B: Integer;
begin
  MakeWav('in.wav', 44100, 2, 16, 30000);
  Before := FileBytes('in.wav');
  AssertTrue(FRes.Message, Convert('in.wav', 'out.wav'));
  AssertEquals(FDir + 'out.wav', FRes.TargetFile);
  AssertSame('the sound', Sound('in.wav'), Decode('out.wav', R, C, B));
  AssertEquals(44100, R);
  AssertEquals(2, C);
  AssertEquals(16, B);
  AssertEquals(30000, FRes.Frames);
  AssertFalse(FRes.Resampled or FRes.Mixed or FRes.Dithered or FRes.Clipped);
  { 16 bit stereo: the plain header, and nothing but the sound behind it }
  New := FileBytes('out.wav');
  AssertSame('the whole file', Before, New);
  AssertSame('the source afterwards', Before, FileBytes('in.wav'));
  AssertEquals(0, Leftovers);
  AssertTrue('progress was reported', FCalls > 0);
end;

procedure TTestConvert.AiffAndBackGivesTheSameSamples;
var
  R, C, B: Integer;
  Wav: TByteArray;
begin
  MakeWav('in.wav', 96000, 2, 24, 20001);
  FOpt.Target := ctAiff;
  AssertTrue(FRes.Message, Convert('in.wav', 'mid.aiff'));
  AssertSame('the AIFF file', Sound('in.wav'), Decode('mid.aiff', R, C, B));
  AssertEquals(96000, R);
  AssertEquals(2, C);
  AssertEquals(24, B);
  FOpt.Target := ctWav;
  AssertTrue(FRes.Message, Convert('mid.aiff', 'back.wav'));
  AssertSame('and the WAV file made from it', Sound('in.wav'), Sound('back.wav'));
  { 24 bit: the extensible form with the mask of two channels }
  Wav := FileBytes('back.wav');
  AssertEquals($FE, Wav[20]);
  AssertEquals($FF, Wav[21]);
  AssertEquals(3, Wav[40]);
end;

procedure TTestConvert.OneChannelStaysOneChannel;
var
  R, C, B: Integer;
begin
  { an odd number of bytes of sound: the chunk gets its filling byte }
  MakeWav('mono.wav', 48000, 1, 24, 10001);
  AssertTrue(FRes.Message, Convert('mono.wav', 'out.wav'));
  AssertSame('WAV', Sound('mono.wav'), Decode('out.wav', R, C, B));
  AssertEquals(1, C);
  AssertEquals(0, Length(FileBytes('out.wav')) mod 2);
  FOpt.Target := ctAiff;
  AssertTrue(FRes.Message, Convert('mono.wav', 'out.aiff'));
  AssertSame('AIFF', Sound('mono.wav'), Decode('out.aiff', R, C, B));
  AssertEquals(1, C);
  FOpt.Target := ctWav;
  FOpt.SampleRate := 96000;
  AssertTrue(FRes.Message, Convert('mono.wav', 'up.wav'));
  Decode('up.wav', R, C, B);
  AssertEquals('resampled: still one channel', 1, C);
  AssertEquals(96000, R);
end;

procedure TTestConvert.SixChannelsAreCopiedWhenNothingElseChanges;
var
  R, C, B: Integer;
  Wav: TByteArray;
begin
  MakeWav('six.wav', 48000, 6, 24, 8000, $3F);
  AssertTrue(FRes.Message, Convert('six.wav', 'out.wav'));
  AssertFalse(FRes.Mixed);
  AssertSame('WAV', Sound('six.wav'), Decode('out.wav', R, C, B));
  AssertEquals(6, C);
  Wav := FileBytes('out.wav');
  AssertEquals('the channel mask', $3F, Wav[40]);
  FOpt.Target := ctAiff;
  AssertTrue(FRes.Message, Convert('six.wav', 'out.aiff'));
  AssertSame('AIFF', Sound('six.wav'), Decode('out.aiff', R, C, B));
  AssertEquals(6, C);
end;

procedure TTestConvert.SixChannelsAreMixedWhenAskedOrResampled;
var
  R, C, B: Integer;
begin
  MakeWav('six.wav', 48000, 6, 24, 8000, $3F);
  FOpt.Stereo := True;
  AssertTrue(FRes.Message, Convert('six.wav', 'mix.wav'));
  AssertTrue(FRes.Mixed);
  Decode('mix.wav', R, C, B);
  AssertEquals(2, C);
  AssertEquals('the bit depth of the file, not of the mix', 24, B);
  AssertEquals(8000, FRes.Frames);
  FOpt.Stereo := False;
  FOpt.SampleRate := 96000;
  AssertTrue(FRes.Message, Convert('six.wav', 'up.wav'));
  AssertTrue('a new rate mixes', FRes.Mixed);
  Decode('up.wav', R, C, B);
  AssertEquals(2, C);
  MakeWav('odd.wav', 48000, 6, 16, 4000, $60F);
  FOpt.SampleRate := 0;
  AssertTrue(FRes.Message, Convert('odd.wav', 'odd-out.wav'));
  Decode('odd-out.wav', R, C, B);
  AssertEquals('5.1 with side channels has the roles of 5.1: copied', 6, C);
  { a back centre and one side channel: no usual layout }
  MakeWav('wide.wav', 48000, 6, 16, 4000, $30F);
  AssertTrue(FRes.Message, Convert('wide.wav', 'wide-out.wav'));
  AssertTrue(FRes.Mixed);
  Decode('wide-out.wav', R, C, B);
  AssertEquals(2, C);
end;

procedure TTestConvert.ANewRateGivesThatRate;
var
  R, C, B: Integer;
  S: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 44100);
  FOpt.SampleRate := 88200;
  AssertTrue(FRes.Message, Convert('in.wav', 'up.wav'));
  AssertTrue(FRes.Resampled);
  S := Decode('up.wav', R, C, B);
  AssertEquals(88200, R);
  AssertEquals(16, B);
  AssertTrue('about twice the frames: ' + IntToStr(FRes.Frames), Abs(FRes.Frames - 88200) < 200);
  AssertEquals(FRes.Frames * 4, Length(S));
  FOpt.SampleRate := 22050;
  FOpt.Bits := 24;
  AssertTrue(FRes.Message, Convert('in.wav', 'down.wav'));
  Decode('down.wav', R, C, B);
  AssertEquals(22050, R);
  AssertEquals(24, B);
  AssertTrue('about half the frames: ' + IntToStr(FRes.Frames), Abs(FRes.Frames - 22050) < 200);
end;

{ 705.6 and 768 kHz, the highest rates offered, in every PCM format: a FLAC
  frame cannot name such a rate in its header and refers to the STREAMINFO
  block's }
procedure TTestConvert.TheHighestRatesInEveryFormat;
const
  TARGETS: array[0..3] of TConvertTarget = (ctWav, ctAiff, ctFlac, ctApe);
  RATES: array[0..1] of Integer = (705600, 768000);
var
  T, K, R, C, B, Want: Integer;
  S: TByteArray;
  Name: string;
begin
  MakeWav('in.wav', 44100, 2, 16, 4410);
  for T := 0 to High(TARGETS) do
    for K := 0 to High(RATES) do
    begin
      FOpt.Target := TARGETS[T];
      FOpt.SampleRate := RATES[K];
      Name := Format('out%d_%d%s', [T, RATES[K], TargetExtension(TARGETS[T])]);
      AssertTrue(Name + ': ' + FRes.Message, Convert('in.wav', Name));
      S := Decode(Name, R, C, B);
      AssertEquals(Name + ': the rate', RATES[K], R);
      AssertEquals(Name + ': the channels', 2, C);
      AssertEquals(Name + ': the bit depth', 16, B);
      Want := (4410 * Int64(RATES[K]) + 44099) div 44100;
      AssertEquals(Name + ': the length', Want, FRes.Frames);
      AssertEquals(Name + ': the samples', Want * 4, Length(S));
    end;
  AssertEquals('Nothing else is left', 0, Leftovers);
end;

procedure TTestConvert.FewerBitsAreRoundedWithDither;
var
  R, C, B, I, D, Worst, Differ: Integer;
  A, N: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 24, 20000);
  FOpt.Bits := 16;
  AssertTrue(FRes.Message, Convert('in.wav', 'out.wav'));
  AssertTrue(FRes.Dithered);
  A := Sound('in.wav');
  N := Decode('out.wav', R, C, B);
  AssertEquals(16, B);
  AssertEquals(40000 * 2, Length(N));
  Worst := 0;
  Differ := 0;
  for I := 0 to 39999 do
  begin
    D := Abs(Sample(N, I, 16) * 256 - Sample(A, I, 24));
    if D > Worst then Worst := D;
    if Sample(N, I, 16) <> SarLongint(Sample(A, I, 24) + 128, 8) then Inc(Differ);
  end;
  AssertTrue('never more than one and a half steps away: ' + IntToStr(Worst), Worst <= 384);
  AssertTrue('and not plain rounding: ' + IntToStr(Differ), Differ > 1000);
end;

procedure TTestConvert.MoreBitsHoldTheSameSamples;
var
  R, C, B, I: Integer;
  A, N: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 5000);
  FOpt.Bits := 24;
  AssertTrue(FRes.Message, Convert('in.wav', 'out.wav'));
  AssertFalse(FRes.Dithered);
  A := Sound('in.wav');
  N := Decode('out.wav', R, C, B);
  AssertEquals(24, B);
  for I := 0 to 9999 do
    if Sample(N, I, 24) <> Sample(A, I, 16) * 256 then
      Fail('sample ' + IntToStr(I));
  FOpt.Bits := 32;
  AssertTrue(FRes.Message, Convert('in.wav', 'out32.wav'));
  N := Decode('out32.wav', R, C, B);
  AssertEquals(32, B);
  for I := 0 to 9999 do
    if Sample(N, I, 32) <> Sample(A, I, 16) * 65536 then
      Fail('32 bit, sample ' + IntToStr(I));
end;

procedure TTestConvert.ATargetThatIsThereIsLeft;
var
  Before: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 3000);
  MakeWav('out.wav', 48000, 1, 16, 100);
  Before := FileBytes('out.wav');
  AssertFalse(Convert('in.wav', 'out.wav'));
  AssertTrue(FRes.Status = csTargetExists);
  AssertTrue(FRes.Message <> '');
  AssertSame('the file that was there', Before, FileBytes('out.wav'));
  AssertEquals(0, Leftovers);
end;

procedure TTestConvert.ATargetIsReplacedWhenAsked;
begin
  MakeWav('in.wav', 44100, 2, 16, 3000);
  MakeWav('out.wav', 48000, 1, 16, 100);
  FOpt.IfExists := ieReplace;
  AssertTrue(FRes.Message, Convert('in.wav', 'out.wav'));
  AssertSame('the new sound', Sound('in.wav'), Sound('out.wav'));
  AssertEquals(0, Leftovers);
end;

procedure TTestConvert.ATargetGetsANumberWhenAsked;
var
  Before: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 3000);
  MakeWav('out.wav', 48000, 1, 16, 100);
  Before := FileBytes('out.wav');
  FOpt.IfExists := ieNumber;
  AssertTrue(FRes.Message, Convert('in.wav', 'out.wav'));
  AssertEquals(FDir + 'out (2).wav', FRes.TargetFile);
  AssertTrue(Convert('in.wav', 'out.wav'));
  AssertEquals(FDir + 'out (3).wav', FRes.TargetFile);
  AssertSame('the file that was there', Before, FileBytes('out.wav'));
  AssertSame('the new sound', Sound('in.wav'), Sound('out (3).wav'));
end;

procedure TTestConvert.ATargetInUseIsReportedAndLeft;
var
  Held: TFileStream;
  Before: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 3000);
  MakeWav('out.wav', 48000, 1, 16, 100);
  Before := FileBytes('out.wav');
  FOpt.IfExists := ieReplace;
  Held := TFileStream.Create(FDir + 'out.wav', fmOpenRead or fmShareDenyNone);
  try
    AssertFalse(Convert('in.wav', 'out.wav'));
    AssertTrue(FRes.Status = csTargetInUse);
    AssertEquals(0, Leftovers);
  finally
    Held.Free;
  end;
  AssertSame('the file that was there', Before, FileBytes('out.wav'));
end;

function TTestConvert.StopAtThird: Boolean;
begin
  Inc(FAsked);
  Result := FAsked >= 3;
end;

{ two conversions at a time never write under one name }
procedure TTestConvert.ANameAnotherConversionHoldsIsPassedOver;
begin
  MakeWav('in.wav', 44100, 2, 16, 3000);
  MakeWav('out.wav', 44100, 2, 16, 100);
  FOpt.IfExists := ieNumber;
  AssertTrue('held', HoldName(FDir + 'out (2).wav'));
  try
    AssertFalse('not twice', HoldName(FDir + 'OUT (2).WAV'));
    AssertTrue(FRes.Message, Convert('in.wav', 'out.wav'));
    AssertEquals('the next number', FDir + 'out (3).wav', FRes.TargetFile);
  finally
    LetGoName(FDir + 'out (2).wav');
  end;
  { the conversion let its names go }
  AssertTrue('its target', HoldName(FDir + 'out (3).wav'));
  LetGoName(FDir + 'out (3).wav');
  AssertTrue('its temporary name', HoldName(FDir + 'out (3).~.tmp.wav'));
  LetGoName(FDir + 'out (3).~.tmp.wav');
  { a plain name that is held is refused }
  FOpt.IfExists := ieLeave;
  AssertTrue(HoldName(FDir + 'new.wav'));
  try
    AssertFalse(Convert('in.wav', 'new.wav'));
    AssertTrue('refused', FRes.Status = csRefused);
  finally
    LetGoName(FDir + 'new.wav');
  end;
  AssertTrue(FRes.Message, Convert('in.wav', 'new.wav'));
  AssertEquals(0, Leftovers);
end;

function MakeHardLink(ANew, AExisting: PWideChar; ASecurity: Pointer): LongBool; stdcall;
  external 'kernel32' name 'CreateHardLinkW';

{ link.wav is kept.wav under another name: "Replace it" must not let a new
  file take its place }
procedure TTestConvert.ASourceByAnotherNameIsNotReplaced;
var
  Before: TByteArray;
  Res: TConvertResults;
begin
  MakeWav('src.wav', 44100, 2, 16, 3000);
  MakeWav('kept.wav', 44100, 2, 16, 500);
  if not MakeHardLink(PWideChar(UTF8Decode(FDir + 'link.wav')), PWideChar(UTF8Decode(FDir + 'kept.wav')), nil) then
  begin
    Ignore('this drive has no hard links');
    Exit;
  end;
  Before := FileBytes('kept.wav');
  FOpt.IfExists := ieReplace;
  AssertEquals('both made', 2, ConvertAlbum([FDir + 'src.wav', FDir + 'kept.wav'],
    [FDir + 'link.wav', FDir + 'other.wav'], FOpt, nil, Res));
  AssertEquals('a number, not the source''s other name', FDir + 'link (2).wav', Res[0].TargetFile);
  AssertSame('the source', Before, FileBytes('kept.wav'));
  AssertSame('its other name', Before, FileBytes('link.wav'));
  { a file that is no source is replaced as asked }
  MakeWav('old.wav', 44100, 2, 16, 100);
  AssertTrue(FRes.Message, Convert('src.wav', 'old.wav'));
  AssertEquals(FDir + 'old.wav', FRes.TargetFile);
  AssertEquals(3000, FRes.Frames);
end;

procedure TTestConvert.LookingAtAFolderStopsWhenAsked;
var
  S: array of string;
  I: Integer;
begin
  S := nil;
  SetLength(S, 5);
  for I := 0 to 4 do
  begin
    MakeWav(Format('t%d.wav', [I]), 44100, 2, 16, 2000);
    S[I] := FDir + Format('t%d.wav', [I]);
  end;
  FOpt.SampleRate := 48000;
  AssertEquals('one stream of five', 5, AlbumRunLength(S, 0, FOpt));
  FAsked := 0;
  AssertEquals('asked before each file, stopped at the third', 2, AlbumRunLength(S, 0, FOpt, @StopAtThird));
  AssertEquals(3, FAsked);
end;

procedure TTestConvert.TheSourceIsNeverTheTarget;
var
  Before: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 3000);
  Before := FileBytes('in.wav');
  FOpt.IfExists := ieReplace;
  FOpt.Bits := 24;
  AssertFalse(Convert('in.wav', 'IN.WAV'));
  AssertTrue(FRes.Status = csRefused);
  AssertFalse(ConvertFile(FDir + 'in.wav', FDir + 'sub\..\in.wav', FOpt, nil, FRes));
  AssertTrue(FRes.Status = csRefused);
  AssertSame('the source', Before, FileBytes('in.wav'));
  AssertEquals(0, Leftovers);
end;

procedure TTestConvert.AStoppedConversionLeavesNothing;
begin
  MakeWav('in.wav', 44100, 2, 16, 200000);
  FStopAt := 0.3;
  AssertFalse(Convert('in.wav', 'out.wav'));
  AssertTrue(FRes.Status = csCancelled);
  AssertFalse(FileExists(FDir + 'out.wav'));
  AssertEquals(0, Leftovers);
end;

procedure TTestConvert.WhatCannotBeConvertedIsRefused;
begin
  MakeWav('in.wav', 44100, 2, 16, 1000);
  AssertFalse('a source that is not there', Convert('gone.wav', 'out.wav'));
  AssertTrue(FRes.Status = csSourceFailed);
  AssertTrue(FRes.Message <> '');
  AssertFalse('no music file', Convert('notes.txt', 'out.wav'));
  AssertTrue(FRes.Status = csSourceFailed);
  AssertFalse('a DSD file that is not there', Convert('album.dsf', 'out.wav'));
  AssertTrue(FRes.Status = csSourceFailed);
  AssertFalse('the wrong ending', Convert('in.wav', 'out.aiff'));
  AssertTrue(FRes.Status = csRefused);
  FOpt.Bits := 20;
  AssertFalse('a bit depth no file has', Convert('in.wav', 'out.wav'));
  AssertTrue(FRes.Status = csRefused);
  FOpt.Bits := 0;
  FOpt.SampleRate := 100;
  AssertFalse('a rate no file has', Convert('in.wav', 'out.wav'));
  AssertTrue(FRes.Status = csRefused);
  AssertFalse(FileExists(FDir + 'out.wav'));
  AssertEquals(0, Leftovers);
end;

procedure TTestConvert.ALargeWavTakesTheLargeForm;
var
  OldLimit, OldRoom: Int64;
  Wav: TByteArray;
begin
  MakeWav('in.wav', 44100, 2, 16, 5000);
  OldLimit := WavPlainLimit;
  OldRoom := WavRoomFrom;
  try
    WavRoomFrom := 1000;
    AssertTrue(FRes.Message, Convert('in.wav', 'roomy.wav'));
    Wav := FileBytes('roomy.wav');
    AssertEquals('room kept, not needed: an ordinary file', 'RIFF', Chr(Wav[0]) + Chr(Wav[1]) + Chr(Wav[2]) + Chr(Wav[3]));
    AssertSame('its sound', Sound('in.wav'), Sound('roomy.wav'));
    WavPlainLimit := 1000;
    AssertTrue(FRes.Message, Convert('in.wav', 'large.wav'));
    Wav := FileBytes('large.wav');
    AssertEquals('RF64', Chr(Wav[0]) + Chr(Wav[1]) + Chr(Wav[2]) + Chr(Wav[3]));
    AssertEquals('ds64', Chr(Wav[12]) + Chr(Wav[13]) + Chr(Wav[14]) + Chr(Wav[15]));
    AssertSame('its sound', Sound('in.wav'), Sound('large.wav'));
    { a file laid out as small that grows past the limit is not written wrongly }
    WavRoomFrom := High(Int64);
    AssertFalse(Convert('in.wav', 'small.wav'));
    AssertTrue(FRes.Status = csWriteFailed);
    AssertFalse(FileExists(FDir + 'small.wav'));
    AssertEquals(0, Leftovers);
  finally
    WavPlainLimit := OldLimit;
    WavRoomFrom := OldRoom;
  end;
end;

procedure TTestConvert.MoreThanAnAiffHoldsIsRefused;
var
  Old: Int64;
begin
  MakeWav('in.wav', 44100, 2, 16, 5000);
  Old := AiffLimit;
  try
    AiffLimit := 1000;
    FOpt.Target := ctAiff;
    AssertFalse(Convert('in.wav', 'out.aiff'));
    AssertTrue(FRes.Status = csWriteFailed);
    AssertTrue(FRes.Message <> '');
    AssertFalse(FileExists(FDir + 'out.aiff'));
    AssertEquals(0, Leftovers);
  finally
    AiffLimit := Old;
  end;
end;

procedure TTestConvert.TheRateOfAnAiffHeader;
const
  RATES: array[0..5] of Integer = (8000, 22050, 44100, 96000, 352800, 768000);
var
  E: array[0..9] of Byte;
  I, R, C, B: Integer;
begin
  RateToExtended(44100, E);
  AssertEquals($40, E[0]);
  AssertEquals($0E, E[1]);
  AssertEquals($AC, E[2]);
  AssertEquals($44, E[3]);
  AssertEquals(0, E[4]);
  FOpt.Target := ctAiff;
  for I := 0 to High(RATES) do
  begin
    MakeWav('in.wav', RATES[I], 2, 16, 500);
    FOpt.IfExists := ieReplace;
    AssertTrue(FRes.Message, Convert('in.wav', 'out.aiff'));
    Decode('out.aiff', R, C, B);
    AssertEquals(RATES[I], R);
  end;
end;

{ An Ogg Vorbis file is a source as every other: the new file holds the
  samples its decoder hands out, at 24 bit }
procedure TTestConvert.AVorbisFileBecomesALosslessFileOfItsSamples;
var
  S: RawByteString;
  F: TFileStream;
  A, B: TByteArray;
  Rate, Channels, Bits: Integer;
begin
  S := DecodeStringBase64(VORBIS_A_B64);
  F := TFileStream.Create(FDir + 'in.ogg', fmCreate);
  try
    F.WriteBuffer(S[1], Length(S));
  finally
    F.Free;
  end;
  A := Decode('in.ogg', Rate, Channels, Bits);
  AssertEquals(VORBIS_A_FRAMES * 6, Length(A));
  AssertEquals(24, Bits);

  FOpt.Target := ctWav;
  AssertTrue(FRes.Message, Convert('in.ogg', 'out.wav'));
  B := Decode('out.wav', Rate, Channels, Bits);
  AssertEquals(44100, Rate);
  AssertEquals(2, Channels);
  AssertEquals(24, Bits);
  AssertSame('WAV', A, B);

  FOpt.Target := ctFlac;
  AssertTrue(FRes.Message, Convert('in.ogg', 'out.flac'));
  B := Decode('out.flac', Rate, Channels, Bits);
  AssertEquals(24, Bits);
  AssertSame('FLAC', A, B);
  AssertEquals('Nothing else is left', 0, Leftovers);
end;

procedure TTestConvert.AnOpusFileBecomesALosslessFileOfItsSamples;
var
  S: RawByteString;
  F: TFileStream;
  A, B: TByteArray;
  Rate, Channels, Bits: Integer;
begin
  S := DecodeStringBase64(OPUS_A_B64);
  F := TFileStream.Create(FDir + 'in.opus', fmCreate);
  try
    F.WriteBuffer(S[1], Length(S));
  finally
    F.Free;
  end;
  A := Decode('in.opus', Rate, Channels, Bits);
  AssertEquals('0.3 s at 48 kHz', 14400 * 6, Length(A));
  AssertEquals(24, Bits);

  FOpt.Target := ctWav;
  AssertTrue(FRes.Message, Convert('in.opus', 'out.wav'));
  B := Decode('out.wav', Rate, Channels, Bits);
  AssertEquals(48000, Rate);
  AssertEquals(2, Channels);
  AssertEquals(24, Bits);
  AssertSame('WAV', A, B);

  FOpt.Target := ctFlac;
  AssertTrue(FRes.Message, Convert('in.opus', 'out.flac'));
  B := Decode('out.flac', Rate, Channels, Bits);
  AssertEquals(24, Bits);
  AssertSame('FLAC', A, B);
  AssertEquals('Nothing else is left', 0, Leftovers);
end;

procedure TTestConvert.AWmaLosslessFileBecomesAFileOfItsSamples;
var
  S: RawByteString;
  F: TFileStream;
  A, B: TByteArray;
  Rate, Channels, Bits, I: Integer;
begin
  F := TFileStream.Create(FDir + 'in.wma', fmCreate);
  try
    for I := 0 to High(WMA_A_B64) do
    begin
      S := DecodeStringBase64(WMA_A_B64[I]);
      F.WriteBuffer(S[1], Length(S));
    end;
  finally
    F.Free;
  end;
  A := Decode('in.wma', Rate, Channels, Bits);
  AssertEquals('two seconds at 44.1 kHz in 16 bit', WMA_A_FRAMES * 4, Length(A));
  AssertEquals(16, Bits);

  FOpt.Target := ctWav;
  AssertTrue(FRes.Message, Convert('in.wma', 'out.wav'));
  B := Decode('out.wav', Rate, Channels, Bits);
  AssertEquals(44100, Rate);
  AssertEquals(2, Channels);
  AssertEquals(16, Bits);
  AssertSame('WAV', A, B);

  FOpt.Target := ctFlac;
  AssertTrue(FRes.Message, Convert('in.wma', 'out.flac'));
  B := Decode('out.flac', Rate, Channels, Bits);
  AssertEquals(16, Bits);
  AssertSame('FLAC', A, B);
  AssertEquals('Nothing else is left', 0, Leftovers);
end;

procedure TTestConvert.ATrackOfACueSheetIsItsPartOfTheFile;
var
  F: TFileStream;
  Cue: string;
  All, Part: TByteArray;
  R, C, B: Integer;
begin
  { two seconds; the second track begins at one second }
  MakeWav('Album.wav', 44100, 2, 16, 88200);
  Cue := 'FILE "Album.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:01:00'#13#10;
  F := TFileStream.Create(FDir + 'Album.cue', fmCreate);
  try
    F.WriteBuffer(Cue[1], Length(Cue));
  finally
    F.Free;
  end;
  AssertTrue(FRes.Message, ConvertFile(CueTrackPath(FDir + 'Album.wav', 2), FDir + 'two.wav', FOpt, nil, FRes));
  AssertEquals(44100, FRes.Frames);
  All := Sound('Album.wav');
  Part := Decode('two.wav', R, C, B);
  AssertEquals(44100 * 4, Length(Part));
  AssertTrue('the second half of the file', CompareMem(@All[44100 * 4], @Part[0], Length(Part)));
  AssertTrue(FRes.Message, ConvertFile(CueTrackPath(FDir + 'Album.wav', 1), FDir + 'one.wav', FOpt, nil, FRes));
  Part := Sound('one.wav');
  AssertEquals(44100 * 4, Length(Part));
  AssertTrue('the first half', CompareMem(@All[0], @Part[0], Length(Part)));
end;

initialization
  RegisterTest(TTestConvert);

end.
