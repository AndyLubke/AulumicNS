unit TestDsd;

{ ==============================================================================
  Aulumic Converter tests - TestDsd
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  DSD in the converter: the DSF writer (what it writes is read again by the
  DSF reader of the engine), PCM into DSF and back, DSD files copied bit for
  bit into DSF files, and the channel order of files with more than two
  channels.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ALAudioTypes, ACWriters, ACDsd, ACConvert;

type
  TSteps = array of Byte;

  TTestDsd = class(TTestCase)
  private
    FDir: string;
    FOpt: TConvertOptions;
    FRes: TConvertResult;
    function Pattern(ASteps, AChannels: Integer): TSteps;
    procedure WriteDsf(const AName: string; const ASteps: TSteps; ARate, AChannels, AType: Integer);
    procedure WriteDff(const AName: string; const ASteps: TSteps; ARate: Integer; const AIds: array of string);
    function ReadSteps(const AName: string; out ARate, AChannels, AType: Integer): TSteps;
    procedure WriteSineWav(const AName: string; ARate, AChannels, AFrames: Integer; ALevel: Double);
    function Level(const AName: string; out AChannels, ARate: Integer): Double;
    function Convert(const ASource, ATarget: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheWriterGivesTheBitsBack;
    procedure EveryLengthAroundABlockComesBack;
    procedure TheChannelTypeOfALayout;
    procedure ADsfFileIsCopiedBitForBit;
    procedure ADffFileBecomesADsfFileWithTheSameBits;
    procedure ADffFileWithOneChannelKeepsItsOneChannel;
    procedure TheChannelsOfADffFileArePutInTheOrderOfADsfFile;
    procedure ALayoutADsfFileCannotNameIsRefused;
    procedure PcmBecomesDsdAndComesBackAtItsLevel;
    procedure TheBitsOfTheNewDsdFileAreInTheirOrder;
    procedure EveryDsdRateIsMade;
    procedure OneChannelStaysOneChannelInDsd;
    procedure SixChannelsBecomeStereoDsd;
    procedure ADsdFileBecomesPcm;
    procedure ADsdFileAtAnotherDsdRateGoesThroughPcm;
    procedure ADsdRateThatDoesNotExistIsRefused;
    procedure NothingIsLeftWhenTheSourceIsNoDsdFile;
  end;

implementation

uses
  ALReaders, ALSourceFactory;

const
  { bytes of DSD64 a file may be shorter by at its end }
  { the stream is cut at the length of the music }
  END_SLACK = 0;
  { the most that may be left below 22 kHz beside a sine that went through DSD64, in dB of full scale: about -79 is measured, -39 with the bytes of the stream in another order }
  REST_LIMIT_DB = -70.0;

{$push}{$R-}{$Q-}
function NextSeed(var ASeed: Cardinal): Cardinal;
begin
  ASeed := ASeed * 1664525 + 1013904223;
  Result := ASeed;
end;
{$pop}

procedure DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  D: string;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  if not DirectoryExists(D) then Exit;
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then DeleteTree(D + SR.Name)
      else DeleteFile(D + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

procedure TTestDsd.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-dsd-' + IntToStr(GetProcessID) +
    PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
  FOpt := DefaultConvertOptions;
  FOpt.Target := ctDsf;
end;

procedure TTestDsd.TearDown;
begin
  DeleteTree(FDir);
end;

function TTestDsd.Pattern(ASteps, AChannels: Integer): TSteps;
var
  I: Integer;
  Seed: Cardinal;
begin
  Result := nil;
  SetLength(Result, ASteps * AChannels);
  Seed := 777 + AChannels;
  for I := 0 to High(Result) do Result[I] := NextSeed(Seed) shr 24;
end;

procedure TTestDsd.WriteDsf(const AName: string; const ASteps: TSteps; ARate, AChannels, AType: Integer);
var
  F: TFileStream;
  W: TDsfWriter;
  Pos, Take: Integer;
begin
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TDsfWriter.Create(F, ARate, AChannels, AType);
    try
      { in pieces of an odd size }
      Pos := 0;
      while Pos < Length(ASteps) do
      begin
        Take := 1777 * AChannels;
        if Take > Length(ASteps) - Pos then Take := Length(ASteps) - Pos;
        W.Write(@ASteps[Pos], Take);
        Inc(Pos, Take);
      end;
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestDsd.WriteDff(const AName: string; const ASteps: TSteps; ARate: Integer; const AIds: array of string);
const
  CMPR_NAME: AnsiString = 'not compressed';
var
  F: TFileStream;
  N, C: Integer;
  DataSize, ChnlSize, PropSize: Int64;

  procedure Tag(const S: AnsiString);
  begin
    F.WriteBuffer(S[1], 4);
  end;

  procedure U32(V: Cardinal);
  begin
    V := NtoBE(V);
    F.WriteBuffer(V, 4);
  end;

  procedure U64(V: Int64);
  begin
    U32(Cardinal(V shr 32));
    U32(Cardinal(V and $FFFFFFFF));
  end;

begin
  N := Length(AIds);
  DataSize := Length(ASteps);
  ChnlSize := 2 + 4 * N;
  PropSize := 4 + (12 + 4) + (12 + ChnlSize) + (12 + 20);
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    Tag('FRM8'); U64(4 + (12 + 4) + (12 + PropSize) + (12 + DataSize + (DataSize and 1))); Tag('DSD ');
    Tag('FVER'); U64(4); U32($01050000);
    Tag('PROP'); U64(PropSize); Tag('SND ');
    Tag('FS  '); U64(4); U32(Cardinal(ARate));
    Tag('CHNL'); U64(ChnlSize); F.WriteByte(0); F.WriteByte(N);
    for C := 0 to N - 1 do Tag(AIds[C]);
    Tag('CMPR'); U64(19); Tag('DSD ');
    F.WriteByte(Length(CMPR_NAME));
    F.WriteBuffer(CMPR_NAME[1], Length(CMPR_NAME));
    F.WriteByte(0);
    Tag('DSD '); U64(DataSize);
    F.WriteBuffer(ASteps[0], DataSize);
    if Odd(DataSize) then F.WriteByte(0);
  finally
    F.Free;
  end;
end;

function TTestDsd.ReadSteps(const AName: string; out ARate, AChannels, AType: Integer): TSteps;
var
  S: TDsdFileSteps;
  Got, Len: Integer;
begin
  Result := nil;
  S := TDsdFileSteps.Create(FDir + AName);
  try
    ARate := S.DsdRate;
    AChannels := S.Channels;
    AType := S.ChannelType;
    Len := 0;
    repeat
      SetLength(Result, Len + 3000 * AChannels);
      Got := S.Read(@Result[Len], 3000);
      Inc(Len, Got * AChannels);
    until Got <= 0;
    SetLength(Result, Len);
  finally
    S.Free;
  end;
end;

procedure TTestDsd.WriteSineWav(const AName: string; ARate, AChannels, AFrames: Integer; ALevel: Double);
var
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
  I, C, V, P: Integer;
  Mask: Cardinal;
begin
  Buf := nil;
  SetLength(Buf, AFrames * AChannels * 3);
  P := 0;
  for I := 0 to AFrames - 1 do
    for C := 0 to AChannels - 1 do
    begin
      V := Round(ALevel * 8388607 * Sin(2 * Pi * 1000 * I / ARate));
      Buf[P] := V and $FF;
      Buf[P + 1] := (V shr 8) and $FF;
      Buf[P + 2] := (V shr 16) and $FF;
      Inc(P, 3);
    end;
  Mask := UsualChannelMask(AChannels);
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TWavWriter.Create(F, ARate, AChannels, 24, Mask, Length(Buf));
    try
      W.Write(@Buf[0], Length(Buf));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

{ The level of the middle half of a PCM file, as the peak a sine of that
  loudness has (1 = full scale) }
function TTestDsd.Level(const AName: string; out AChannels, ARate: Integer): Double;
var
  Src: TAudioSource;
  All: array of Byte;
  Buf: array[0..65535] of Byte;
  Got, Len, Step, Frames, I, V: Integer;
  Sum: Double;
  P: PByte;
begin
  All := nil;
  Src := CreatePcmFileSource(FDir + AName);
  AssertNotNull('the file opens', Src);
  try
    AChannels := Src.GetChannels;
    ARate := Src.GetSampleRate;
    Step := Src.GetBitsPerSample div 8;
    Len := 0;
    repeat
      Got := Src.ReadData(@Buf[0], SizeOf(Buf) - SizeOf(Buf) mod (AChannels * Step));
      if Got <= 0 then Break;
      SetLength(All, Len + Got);
      Move(Buf[0], All[Len], Got);
      Inc(Len, Got);
    until False;
  finally
    Src.Free;
  end;
  Frames := Len div (AChannels * Step);
  Sum := 0;
  for I := Frames div 4 to Frames * 3 div 4 - 1 do
  begin
    { the first channel }
    P := @All[I * AChannels * Step];
    if Step = 2 then V := SmallInt(P[0] or (P[1] shl 8)) * 256
    else
    begin
      V := P[Step - 3] or (P[Step - 2] shl 8) or (P[Step - 1] shl 16);
      if V >= $800000 then Dec(V, $1000000);
    end;
    Sum := Sum + Sqr(V / 8388608.0);
  end;
  Result := Sqrt(2 * Sum / (Frames div 2));
end;

function TTestDsd.Convert(const ASource, ATarget: string): Boolean;
begin
  Result := ConvertFile(FDir + ASource, FDir + ATarget, FOpt, nil, FRes);
end;

procedure TTestDsd.TheWriterGivesTheBitsBack;
var
  A, B: TSteps;
  C, Rate, Ch, Kind: Integer;
begin
  for C := 1 to 2 do
  begin
    A := Pattern(20000, C);
    WriteDsf('w.dsf', A, 2822400 * C, C, C);
    B := ReadSteps('w.dsf', Rate, Ch, Kind);
    AssertEquals('rate', 2822400 * C, Rate);
    AssertEquals('channels', C, Ch);
    AssertEquals('length', Length(A), Length(B));
    AssertTrue('the bits', CompareMem(@A[0], @B[0], Length(A)));
  end;
end;

procedure TTestDsd.EveryLengthAroundABlockComesBack;
const
  LENGTHS: array[0..7] of Integer = (1, 2, 4095, 4096, 4097, 8191, 8192, 8193);
var
  A, B: TSteps;
  I, Rate, Ch, Kind: Integer;
  F: TFileStream;
begin
  for I := 0 to High(LENGTHS) do
  begin
    A := Pattern(LENGTHS[I], 2);
    WriteDsf('l.dsf', A, 2822400, 2, 2);
    B := ReadSteps('l.dsf', Rate, Ch, Kind);
    AssertEquals(Format('%d steps: length', [LENGTHS[I]]), Length(A), Length(B));
    AssertTrue(Format('%d steps: the bits', [LENGTHS[I]]), CompareMem(@A[0], @B[0], Length(A)));
    { whole blocks of every channel behind the header, and the size in it }
    F := TFileStream.Create(FDir + 'l.dsf', fmOpenRead);
    try
      AssertEquals('whole blocks', 0, (F.Size - 92) mod (2 * DSF_BLOCK));
      F.Position := 12;
      AssertEquals('the size in the header', F.Size, Int64(F.ReadQWord));
    finally
      F.Free;
    end;
  end;
end;

procedure TTestDsd.TheChannelTypeOfALayout;
var
  Roles: TChannelRoles;
  Map: array[0..5] of Integer;
  Kind: Integer;
begin
  AssertTrue('mono', DsfChannelTypeFor(nil, 1, Kind, Map) and (Kind = 1));
  AssertTrue('stereo', DsfChannelTypeFor(nil, 2, Kind, Map) and (Kind = 2));
  AssertFalse('three channels nothing is known of', DsfChannelTypeFor(nil, 3, Kind, Map));
  Roles := TChannelRoles.Create(chLeft, chRight, chCentre, chLfe, chSurroundLeft, chSurroundRight);
  AssertTrue('5.1', DsfChannelTypeFor(Roles, 6, Kind, Map) and (Kind = 7) and (Map[3] = 3));
  Roles := TChannelRoles.Create(chCentre, chLeft, chRight, chSurroundLeft, chSurroundRight, chLfe);
  AssertTrue('5.1 in another order', DsfChannelTypeFor(Roles, 6, Kind, Map) and (Kind = 7));
  AssertEquals('left', 1, Map[0]);
  AssertEquals('right', 2, Map[1]);
  AssertEquals('centre', 0, Map[2]);
  AssertEquals('LFE', 5, Map[3]);
  AssertEquals('surround left', 3, Map[4]);
  Roles := TChannelRoles.Create(chLeft, chRight, chCentre, chLfe);
  AssertTrue('four with LFE', DsfChannelTypeFor(Roles, 4, Kind, Map) and (Kind = 5));
  Roles := TChannelRoles.Create(chLeft, chRight, chSurroundLeft, chSurroundRight);
  AssertTrue('quadraphonic', DsfChannelTypeFor(Roles, 4, Kind, Map) and (Kind = 4));
  Roles := TChannelRoles.Create(chLeft, chRight, chRear);
  AssertFalse('a rear channel', DsfChannelTypeFor(Roles, 3, Kind, Map));
end;

procedure TTestDsd.ADsfFileIsCopiedBitForBit;
var
  A, B: TSteps;
  Rate, Ch, Kind: Integer;
begin
  A := Pattern(30001, 2);
  WriteDsf('in.dsf', A, 5644800, 2, 2);
  AssertTrue('converted: ' + FRes.Message, Convert('in.dsf', 'out.dsf'));
  AssertTrue('as a copy of the bits', FRes.DsdCopied);
  AssertEquals('bits of a channel', Int64(30001) * 8, FRes.Frames);
  B := ReadSteps('out.dsf', Rate, Ch, Kind);
  AssertEquals('rate', 5644800, Rate);
  AssertEquals('length', Length(A), Length(B));
  AssertTrue('the bits', CompareMem(@A[0], @B[0], Length(A)));
  AssertFalse('no temporary file is left', FileExists(FDir + 'out.~.tmp.dsf'));
  { asked for the rate it has: the same }
  FOpt.DsdRate := 128;
  AssertTrue('its own rate asked for', Convert('in.dsf', 'out2.dsf'));
  AssertTrue('is a copy too', FRes.DsdCopied);
end;

procedure TTestDsd.ADffFileBecomesADsfFileWithTheSameBits;
var
  A, B: TSteps;
  Rate, Ch, Kind: Integer;
begin
  A := Pattern(25000, 2);
  WriteDff('in.dff', A, 2822400, ['SLFT', 'SRGT']);
  AssertTrue('converted: ' + FRes.Message, Convert('in.dff', 'out.dsf'));
  AssertTrue('as a copy of the bits', FRes.DsdCopied);
  B := ReadSteps('out.dsf', Rate, Ch, Kind);
  AssertEquals('rate', 2822400, Rate);
  AssertEquals('channels', 2, Ch);
  AssertEquals('length', Length(A), Length(B));
  AssertTrue('the bits', CompareMem(@A[0], @B[0], Length(A)));
end;

procedure TTestDsd.ADffFileWithOneChannelKeepsItsOneChannel;
var
  A, B: TSteps;
  Rate, Ch, Kind: Integer;
begin
  A := Pattern(12345, 1);
  WriteDff('in.dff', A, 2822400, ['C000']);
  AssertTrue('converted: ' + FRes.Message, Convert('in.dff', 'out.dsf'));
  AssertEquals('one channel', 1, FRes.OutChannels);
  B := ReadSteps('out.dsf', Rate, Ch, Kind);
  AssertEquals('channels in the file', 1, Ch);
  AssertEquals('length', Length(A), Length(B));
  AssertTrue('the bits', CompareMem(@A[0], @B[0], Length(A)));
end;

procedure TTestDsd.TheChannelsOfADffFileArePutInTheOrderOfADsfFile;
const
  { the order of a DSF file with 5.1: left, right, centre, LFE, surround left, surround right }
  FROM_DFF: array[0..5] of Integer = (1, 2, 0, 5, 3, 4);
var
  A, B: TSteps;
  Rate, Ch, Kind, I, C: Integer;
begin
  A := Pattern(9000, 6);
  WriteDff('in.dff', A, 2822400, ['C   ', 'SLFT', 'SRGT', 'LS  ', 'RS  ', 'LFE ']);
  AssertTrue('converted: ' + FRes.Message, Convert('in.dff', 'out.dsf'));
  B := ReadSteps('out.dsf', Rate, Ch, Kind);
  AssertEquals('channels', 6, Ch);
  AssertEquals('5.1', 7, Kind);
  AssertEquals('length', Length(A), Length(B));
  for I := 0 to 8999 do
    for C := 0 to 5 do
      if B[I * 6 + C] <> A[I * 6 + FROM_DFF[C]] then
        Fail(Format('step %d, channel %d is not the channel it should be', [I, C]));
end;

procedure TTestDsd.ALayoutADsfFileCannotNameIsRefused;
var
  A: TSteps;
begin
  A := Pattern(5000, 3);
  WriteDff('in.dff', A, 2822400, ['SLFT', 'SRGT', 'C001']);
  AssertFalse('not converted', Convert('in.dff', 'out.dsf'));
  AssertTrue('refused', FRes.Status = csRefused);
  AssertFalse('no file', FileExists(FDir + 'out.dsf'));
  AssertFalse('no temporary file', FileExists(FDir + 'out.~.tmp.dsf'));
end;

procedure TTestDsd.PcmBecomesDsdAndComesBackAtItsLevel;
var
  L: Double;
  Ch, Rate: Integer;
begin
  { a sine at half of full scale }
  WriteSineWav('sine.wav', 44100, 2, 44100, 0.5);
  AssertTrue('to DSD: ' + FRes.Message, Convert('sine.wav', 'sine.dsf'));
  AssertEquals('DSD64', 2822400, FRes.OutRate);
  AssertEquals('stereo', 2, FRes.OutChannels);
  AssertTrue('resampled on the way', FRes.Resampled);
  AssertFalse('no copy of bits', FRes.DsdCopied);
  AssertEquals('a second of bits', 2822400, FRes.Frames);
  { back to PCM: the full level of DSD is the full scale of the PCM file }
  FOpt.Target := ctWav;
  AssertTrue('back to PCM: ' + FRes.Message, Convert('sine.dsf', 'back.wav'));
  AssertEquals('88.2 kHz', 88200, FRes.OutRate);
  AssertEquals('24 bit', 24, FRes.OutBits);
  AssertEquals('from DSD', 1, FRes.InBits);
  L := Level('back.wav', Ch, Rate);
  AssertEquals('channels', 2, Ch);
  AssertTrue(Format('the level of the PCM file it came from (%.4f)', [L]), Abs(L - 0.5) < 0.02);
  AssertFalse('nothing clipped', FRes.Clipped);
  AssertTrue('the highest level is known', FRes.PeakKnown and (Abs(FRes.PeakDB + 6.0) < 0.3));
  { without the gain it is 6 dB lower }
  FOpt.DsdGainDB := 0;
  AssertTrue('without gain', Convert('sine.dsf', 'quiet.wav'));
  L := Level('quiet.wav', Ch, Rate);
  AssertTrue(Format('a quarter of full scale (%.4f)', [L]), Abs(L - 0.25) < 0.01);
end;

{ A sine made into DSD and back: what is left beside the sine in the music
  band is far below it. Bits or bytes in another order than they were made
  in would fold the noise above the band into it. }
procedure TTestDsd.TheBitsOfTheNewDsdFileAreInTheirOrder;
var
  Src: TAudioSource;
  All: array of Byte;
  Buf: array[0..65535] of Byte;
  Got, Len, Frames, I, N, V: Integer;
  X, S, C, SumS, SumC, Rest, Db: Double;
  P: PByte;
begin
  WriteSineWav('sine.wav', 44100, 2, 44100, 0.5);
  AssertTrue('to DSD: ' + FRes.Message, Convert('sine.wav', 'sine.dsf'));
  FOpt.Target := ctWav;
  FOpt.SampleRate := 44100;
  AssertTrue('back: ' + FRes.Message, Convert('sine.dsf', 'back.wav'));
  All := nil;
  Len := 0;
  Src := CreatePcmFileSource(FDir + 'back.wav');
  try
    AssertEquals('24 bit', 24, Src.GetBitsPerSample);
    repeat
      Got := Src.ReadData(@Buf[0], 65532);
      if Got <= 0 then Break;
      SetLength(All, Len + Got);
      Move(Buf[0], All[Len], Got);
      Inc(Len, Got);
    until False;
  finally
    Src.Free;
  end;
  Frames := Len div 6;
  { whole cycles from the middle of the file: 1 kHz at 44.1 kHz }
  N := 22050;
  AssertTrue('long enough', Frames > N + 8000);
  SumS := 0;
  SumC := 0;
  for I := 0 to N - 1 do
  begin
    P := @All[(I + 8000) * 6];
    V := P[0] or (P[1] shl 8) or (P[2] shl 16);
    if V >= $800000 then Dec(V, $1000000);
    X := V / 8388608.0;
    SumS := SumS + X * Sin(2 * Pi * 1000 * I / 44100);
    SumC := SumC + X * Cos(2 * Pi * 1000 * I / 44100);
  end;
  S := 2 * SumS / N;
  C := 2 * SumC / N;
  Rest := 0;
  for I := 0 to N - 1 do
  begin
    P := @All[(I + 8000) * 6];
    V := P[0] or (P[1] shl 8) or (P[2] shl 16);
    if V >= $800000 then Dec(V, $1000000);
    X := V / 8388608.0 - S * Sin(2 * Pi * 1000 * I / 44100) - C * Cos(2 * Pi * 1000 * I / 44100);
    Rest := Rest + X * X;
  end;
  Db := 10 * Ln(Rest / N + 1e-30) / Ln(10);
  AssertTrue(Format('what is left beside the sine: %.1f dB', [Db]), Db < REST_LIMIT_DB);
end;

procedure TTestDsd.EveryDsdRateIsMade;
const
  RATES: array[0..3] of Integer = (64, 128, 256, 512);
var
  I, Rate, Ch, Kind: Integer;
  B: TSteps;
begin
  WriteSineWav('sine.wav', 48000, 2, 9600, 0.5);
  for I := 0 to High(RATES) do
  begin
    FOpt.DsdRate := RATES[I];
    AssertTrue(Format('DSD%d: %s', [RATES[I], FRes.Message]), Convert('sine.wav', Format('r%d.dsf', [RATES[I]])));
    B := ReadSteps(Format('r%d.dsf', [RATES[I]]), Rate, Ch, Kind);
    AssertEquals('rate', 44100 * RATES[I], Rate);
    { a fifth of a second, give or take the last frame }
    AssertTrue(Format('DSD%d: length %d', [RATES[I], Length(B)]),
      Abs(Length(B) div 2 - (44100 * RATES[I] div 8) div 5) <= END_SLACK * RATES[I] div 64);
  end;
end;

procedure TTestDsd.OneChannelStaysOneChannelInDsd;
var
  Rate, Ch, Kind: Integer;
  B: TSteps;
begin
  WriteSineWav('mono.wav', 44100, 1, 22050, 0.5);
  AssertTrue('converted: ' + FRes.Message, Convert('mono.wav', 'mono.dsf'));
  AssertEquals('one channel', 1, FRes.OutChannels);
  B := ReadSteps('mono.dsf', Rate, Ch, Kind);
  AssertEquals('channels in the file', 1, Ch);
  AssertEquals('mono', 1, Kind);
  AssertTrue(Format('half a second (%d)', [Length(B)]), Abs(Length(B) - 2822400 div 16) <= END_SLACK);
end;

procedure TTestDsd.SixChannelsBecomeStereoDsd;
begin
  WriteSineWav('six.wav', 48000, 6, 9600, 0.3);
  AssertTrue('converted: ' + FRes.Message, Convert('six.wav', 'six.dsf'));
  AssertTrue('mixed', FRes.Mixed);
  AssertEquals('stereo', 2, FRes.OutChannels);
end;

procedure TTestDsd.ADsdFileBecomesPcm;
var
  L: Double;
  Ch, Rate: Integer;
begin
  WriteSineWav('sine.wav', 44100, 2, 44100, 0.5);
  FOpt.DsdRate := 256;
  AssertTrue('to DSD256', Convert('sine.wav', 'sine.dsf'));
  { to FLAC at 16 bit and 44.1 kHz }
  FOpt.Target := ctFlac;
  FOpt.SampleRate := 44100;
  FOpt.Bits := 16;
  AssertTrue('to FLAC: ' + FRes.Message, Convert('sine.dsf', 'sine.flac'));
  AssertEquals('rate', 44100, FRes.OutRate);
  AssertEquals('bits', 16, FRes.OutBits);
  AssertTrue('rounded with dither', FRes.Dithered);
  L := Level('sine.flac', Ch, Rate);
  AssertEquals('rate of the file', 44100, Rate);
  AssertTrue(Format('the level (%.4f)', [L]), Abs(L - 0.5) < 0.02);
  { with nothing asked for: the DSD rate / 32 }
  FOpt.SampleRate := 0;
  FOpt.Bits := 0;
  FOpt.Target := ctAiff;
  AssertTrue('to AIFF', Convert('sine.dsf', 'sine.aiff'));
  AssertEquals('352.8 kHz', 352800, FRes.OutRate);
  AssertEquals('24 bit', 24, FRes.OutBits);
end;

procedure TTestDsd.ADsdFileAtAnotherDsdRateGoesThroughPcm;
var
  Rate, Ch, Kind: Integer;
  B: TSteps;
begin
  WriteSineWav('sine.wav', 44100, 2, 22050, 0.5);
  AssertTrue('to DSD64', Convert('sine.wav', 'a.dsf'));
  FOpt.DsdRate := 128;
  AssertTrue('to DSD128: ' + FRes.Message, Convert('a.dsf', 'b.dsf'));
  AssertFalse('no copy of bits', FRes.DsdCopied);
  B := ReadSteps('b.dsf', Rate, Ch, Kind);
  AssertEquals('rate', 5644800, Rate);
  AssertTrue(Format('twice the bytes (%d)', [Length(B) div 2]), Abs(Length(B) div 2 - 5644800 div 16) <= 4 * END_SLACK);
end;

procedure TTestDsd.ADsdRateThatDoesNotExistIsRefused;
begin
  WriteSineWav('sine.wav', 44100, 2, 4410, 0.5);
  FOpt.DsdRate := 100;
  AssertFalse('not converted', Convert('sine.wav', 'x.dsf'));
  AssertTrue('refused', FRes.Status = csRefused);
end;

procedure TTestDsd.NothingIsLeftWhenTheSourceIsNoDsdFile;
var
  F: TFileStream;
begin
  F := TFileStream.Create(FDir + 'bad.dsf', fmCreate);
  try
    F.WriteAnsiString('this is no DSD file at all, only some text of a fair length');
  finally
    F.Free;
  end;
  AssertFalse('not converted', Convert('bad.dsf', 'sub\x.dsf'));
  AssertTrue('the source failed', FRes.Status = csSourceFailed);
  AssertFalse('no folder was made for it', DirectoryExists(FDir + 'sub'));
  FOpt.Target := ctWav;
  AssertFalse('nor as PCM', Convert('bad.dsf', 'x.wav'));
  AssertFalse('no temporary file', FileExists(FDir + 'x.~.tmp.wav'));
end;

initialization
  RegisterTest(TTestDsd);

end.
