unit TestAlbum;

{ ==============================================================================
  Aulumic Converter tests - TestAlbum
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tracks of an album as one stream: the new files, put end to end, are
  the samples of the album converted as one file; every length is the length
  of the music; a stream that clips is lowered once, by one value for all its
  tracks.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, fpcunit, testregistry, ACConvert, ACWriters;

type
  TSamples = array of Integer;     // 24 bit, the channels in turn

  TTestAlbum = class(TTestCase)
  private
    FDir: string;
    FOpt: TConvertOptions;
    FRes: TConvertResults;
    FLast: Double;
    FRising: Boolean;
    FCalls: Integer;
    FStopAt: Double;
    FTracks: array of Double;     // what cgTrack said, in order
    FAgain: array of Double;      // what cgAgain said, in order
    function Music(AFrames: Integer): TSamples;
    procedure WriteWav(const AName: string; const ASamples: TSamples; AFirst, AFrames: Integer;
      ARate: Integer = 44100);
    procedure WritePieces(const ASamples: TSamples; const ALengths: array of Integer);
    function Decode(const AName: string): TBytes;
    function Joined(const ANames: array of string): TBytes;
    function Album(const ANames: array of string; const AExt: string): Integer;
    function Whole(const ASamples: TSamples; const AExt: string): TBytes;
    function Watch(AStage: TConvertStage; AFraction: Double): Boolean;
    function FilesLeft: Integer;
    function Top(const ABytes: TBytes; AFrom: Integer = 0): Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheTracksPutTogetherAreTheAlbumAsOneFile;
    procedure TracksConvertedAloneAreNotTheAlbum;
    procedure TheTracksOfACueSheetAreOneStream;
    procedure AnAlbumBecomesApeFilesAsOneStream;
    procedure EveryLengthIsTheLengthOfTheMusic;
    procedure TheEndOfTheMusicIsThere;
    procedure WhatIsNotResampledIsNotJoined;
    procedure AStreamThatClipsIsLoweredAsAWhole;
    procedure ClippingIsCountedWhenItIsNotPrevented;
    procedure ATrackThatIsThereIsLeftAndTheOthersAreMade;
    procedure AFailureFailsTheWholeStream;
    procedure CancellingLeavesNoFile;
    procedure TwoTracksWithOneTargetAreRefused;
    procedure TheTracksOfAStreamAreToldOneAfterTheOther;
    procedure ProgressRunsFromStartToEnd;
    procedure AnAlbumBecomesDsdAsOneStream;
    procedure ADsdAlbumBecomesPcmAsOneStream;
  end;

implementation

uses
  AuAudioTypes, ALReaders, ALSourceFactory, ALCueSheet, ACDsd;

const
  LENGTHS: array[0..2] of Integer = (40001, 50003, 42296);    // 3 s in all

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

function CeilDiv(A, B: Int64): Int64;
begin
  Result := (A + B - 1) div B;
end;

procedure TTestAlbum.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-album-' +
    IntToStr(GetProcessID) + PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir + 'whole');
  ForgetCueSheets;
  FOpt := DefaultConvertOptions;
  FRes := nil;
  FAgain := nil;
  FLast := -1;
  FRising := True;
  FCalls := 0;
  FStopAt := 2;
end;

procedure TTestAlbum.TearDown;
begin
  DeleteTree(FDir);
  ForgetCueSheets;
end;

{ two tones that fit no frame of a filter, another phase in each channel }
function TTestAlbum.Music(AFrames: Integer): TSamples;
var
  I, C: Integer;
begin
  Result := nil;
  SetLength(Result, AFrames * 2);
  for I := 0 to AFrames - 1 do
    for C := 0 to 1 do
      Result[I * 2 + C] := Round(8388607 * (0.4 * Sin(2 * Pi * 997 * I / 44100 + C) +
        0.1 * Sin(2 * Pi * 5003 * I / 44100 + 2 * C)));
end;

procedure TTestAlbum.WriteWav(const AName: string; const ASamples: TSamples; AFirst, AFrames: Integer;
  ARate: Integer);
var
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
  I, V: Integer;
begin
  Buf := nil;
  SetLength(Buf, AFrames * 6);
  for I := 0 to AFrames * 2 - 1 do
  begin
    V := ASamples[AFirst * 2 + I];
    Buf[I * 3] := V and $FF;
    Buf[I * 3 + 1] := (V shr 8) and $FF;
    Buf[I * 3 + 2] := (V shr 16) and $FF;
  end;
  ForceDirectories(ExtractFilePath(FDir + AName));
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TWavWriter.Create(F, ARate, 2, 24, 0, Length(Buf));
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

{ t1.wav, t2.wav ... : ASamples cut into pieces of these lengths }
procedure TTestAlbum.WritePieces(const ASamples: TSamples; const ALengths: array of Integer);
var
  I, At: Integer;
begin
  At := 0;
  for I := 0 to High(ALengths) do
  begin
    WriteWav(Format('t%d.wav', [I + 1]), ASamples, At, ALengths[I]);
    Inc(At, ALengths[I]);
  end;
end;

function TTestAlbum.Decode(const AName: string): TBytes;
var
  Src: TAudioSource;
  Buf: array[0..65535] of Byte;
  Got, Len, Unit_: Integer;
begin
  Result := nil;
  Src := CreatePcmFileSource(FDir + AName);
  AssertNotNull('a file the decoders know: ' + AName, Src);
  try
    Unit_ := Src.GetChannels * (Src.GetBitsPerSample div 8);
    Len := 0;
    repeat
      Got := Src.ReadData(@Buf[0], SizeOf(Buf) - SizeOf(Buf) mod Unit_);
      if Got <= 0 then Break;
      SetLength(Result, Len + Got);
      Move(Buf[0], Result[Len], Got);
      Inc(Len, Got);
    until False;
  finally
    Src.Free;
  end;
end;

function TTestAlbum.Joined(const ANames: array of string): TBytes;
var
  I, Len: Integer;
  B: TBytes;
begin
  Result := nil;
  Len := 0;
  for I := 0 to High(ANames) do
  begin
    B := Decode(ANames[I]);
    SetLength(Result, Len + Length(B));
    if Length(B) > 0 then Move(B[0], Result[Len], Length(B));
    Inc(Len, Length(B));
  end;
end;

{ t1 .. tn of ANames into o1 .. on with this extension; the files made }
function TTestAlbum.Album(const ANames: array of string; const AExt: string): Integer;
var
  S, T: array of string;
  I: Integer;
begin
  S := nil;
  T := nil;
  SetLength(S, Length(ANames));
  SetLength(T, Length(ANames));
  for I := 0 to High(ANames) do
  begin
    if IsCuePath(ANames[I]) then S[I] := ANames[I] else S[I] := FDir + ANames[I];
    T[I] := FDir + Format('o%d%s', [I + 1, AExt]);
  end;
  Result := ConvertAlbum(S, T, FOpt, @Watch, FRes);
end;

{ the album as one file, converted with the same options }
function TTestAlbum.Whole(const ASamples: TSamples; const AExt: string): TBytes;
var
  R: TConvertResult;
begin
  WriteWav('whole\in.wav', ASamples, 0, Length(ASamples) div 2);
  DeleteFile(FDir + 'whole\out' + AExt);
  R := Default(TConvertResult);
  AssertTrue('the album as one file: ' + R.Message,
    ConvertFile(FDir + 'whole\in.wav', FDir + 'whole\out' + AExt, FOpt, nil, R));
  Result := Decode('whole\out' + AExt);
end;

function TTestAlbum.Watch(AStage: TConvertStage; AFraction: Double): Boolean;
begin
  Inc(FCalls);
  if AStage = cgAgain then
  begin
    SetLength(FAgain, Length(FAgain) + 1);
    FAgain[High(FAgain)] := AFraction;
    Exit(True);
  end;
  if AStage = cgTrack then
  begin
    SetLength(FTracks, Length(FTracks) + 1);
    FTracks[High(FTracks)] := AFraction;
  end;
  if AStage = cgConvert then
  begin
    if AFraction < FLast - 1e-9 then FRising := False;
    FLast := AFraction;
  end;
  Result := not ((AStage = cgConvert) and (AFraction >= FStopAt));
end;

{ An album as one stream is written one track after the other, and the
  conversion says which and how far (the job shows the tracks that way) }
procedure TTestAlbum.TheTracksOfAStreamAreToldOneAfterTheOther;
var
  I: Integer;
  Seen: array[0..2] of Boolean;
begin
  WritePieces(Music(132300), LENGTHS);
  FOpt.SampleRate := 96000;
  FOpt.PreventClipping := False;
  FTracks := nil;
  AssertEquals('three files', 3, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
  AssertTrue('one stream', FRes[0].Joined);
  AssertTrue('told', Length(FTracks) > 3);
  Seen[0] := False;
  Seen[1] := False;
  Seen[2] := False;
  for I := 0 to High(FTracks) do
  begin
    AssertTrue(Format('a track of the call: %.3f', [FTracks[I]]), (FTracks[I] >= 0) and (FTracks[I] < 3));
    if I > 0 then
      AssertTrue(Format('never back: %.3f after %.3f', [FTracks[I], FTracks[I - 1]]), FTracks[I] >= FTracks[I - 1]);
    Seen[Trunc(FTracks[I])] := True;
  end;
  AssertTrue('the first track', Seen[0]);
  AssertTrue('the second track', Seen[1]);
  AssertTrue('the last track', Seen[2]);
end;

{ files in the folder of the test, the sub folder left out }
function TTestAlbum.FilesLeft: Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(FDir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then Inc(Result);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
end;

{ the highest 24-bit sample }
function TTestAlbum.Top(const ABytes: TBytes; AFrom: Integer): Integer;
var
  I, V: Integer;
begin
  Result := 0;
  I := AFrom - AFrom mod 3;
  while I + 2 < Length(ABytes) do
  begin
    V := ABytes[I] or (ABytes[I + 1] shl 8) or (ShortInt(ABytes[I + 2]) * 65536);
    if Abs(V) > Result then Result := Abs(V);
    Inc(I, 3);
  end;
end;

procedure TTestAlbum.TheTracksPutTogetherAreTheAlbumAsOneFile;
const
  RATES: array[0..3] of Integer = (96000, 48000, 176400, 32000);
var
  M: TSamples;
  One, Parts: TBytes;
  R, I: Integer;
  Cum, Edge, Before: Int64;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  for R := 0 to High(RATES) do
  begin
    FOpt.SampleRate := RATES[R];
    FOpt.IfExists := ieReplace;
    One := Whole(M, '.wav');
    AssertEquals(Format('%d Hz: three files', [RATES[R]]), 3, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
    Cum := 0;
    Before := 0;
    for I := 0 to 2 do
    begin
      AssertTrue('one stream', FRes[I].Joined and FRes[I].Resampled);
      Inc(Cum, LENGTHS[I]);
      Edge := CeilDiv(Cum * RATES[R], 44100);
      AssertEquals(Format('%d Hz: the length of track %d', [RATES[R], I + 1]), Edge - Before, FRes[I].Frames);
      Before := Edge;
    end;
    Parts := Joined(['o1.wav', 'o2.wav', 'o3.wav']);
    AssertEquals(Format('%d Hz: the length of all', [RATES[R]]), Length(One), Length(Parts));
    AssertTrue(Format('%d Hz: the samples of the album as one file', [RATES[R]]),
      CompareMem(@One[0], @Parts[0], Length(One)));
  end;
end;

{ the control of the test above: a track converted alone differs at its ends }
procedure TTestAlbum.TracksConvertedAloneAreNotTheAlbum;
var
  M: TSamples;
  One, Parts: TBytes;
  R: TConvertResult;
  I: Integer;
begin
  R := Default(TConvertResult);
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.SampleRate := 96000;
  One := Whole(M, '.wav');
  for I := 1 to 3 do
    AssertTrue(R.Message, ConvertFile(FDir + Format('t%d.wav', [I]), FDir + Format('o%d.wav', [I]), FOpt, nil, R));
  Parts := Joined(['o1.wav', 'o2.wav', 'o3.wav']);
  { each rounds its length up: a few samples more in all }
  AssertTrue('about the same length', (Length(Parts) >= Length(One)) and (Length(Parts) - Length(One) <= 18));
  AssertFalse('other samples where the tracks meet', CompareMem(@One[0], @Parts[0], Length(One)));
end;

procedure TTestAlbum.TheTracksOfACueSheetAreOneStream;
var
  M: TSamples;
  One, Parts: TBytes;
  Cue: string;
  F: TFileStream;
begin
  M := Music(132300);
  WriteWav('Album.wav', M, 0, 132300);
  Cue := 'FILE "Album.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:01:10'#13#10'  TRACK 03 AUDIO'#13#10'    INDEX 01 00:02:33'#13#10;
  F := TFileStream.Create(FDir + 'Album.cue', fmCreate);
  try
    F.WriteBuffer(Cue[1], Length(Cue));
  finally
    F.Free;
  end;
  ForgetCueSheets;
  FOpt.SampleRate := 48000;
  FOpt.Target := ctFlac;
  One := Whole(M, '.flac');
  AssertEquals('three files', 3, Album([CueTrackPath(FDir + 'Album.wav', 1), CueTrackPath(FDir + 'Album.wav', 2),
    CueTrackPath(FDir + 'Album.wav', 3)], '.flac'));
  AssertTrue('one stream', FRes[0].Joined and FRes[2].Joined);
  { the second track begins 1 s and 10 frames of a CD in: 49980 samples }
  AssertEquals('the first track', CeilDiv(Int64(49980) * 48000, 44100), FRes[0].Frames);
  Parts := Joined(['o1.flac', 'o2.flac', 'o3.flac']);
  AssertEquals('the length of all', Length(One), Length(Parts));
  AssertTrue('the samples of the file as a whole', CompareMem(@One[0], @Parts[0], Length(One)));
end;

procedure TTestAlbum.AnAlbumBecomesApeFilesAsOneStream;
var
  M: TSamples;
  One, Parts: TBytes;
  Cue: string;
  F: TFileStream;
begin
  M := Music(132300);
  WriteWav('Album.wav', M, 0, 132300);
  Cue := 'FILE "Album.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:01:10'#13#10'  TRACK 03 AUDIO'#13#10'    INDEX 01 00:02:33'#13#10;
  F := TFileStream.Create(FDir + 'Album.cue', fmCreate);
  try
    F.WriteBuffer(Cue[1], Length(Cue));
  finally
    F.Free;
  end;
  ForgetCueSheets;
  FOpt.SampleRate := 48000;
  FOpt.Target := ctApe;
  One := Whole(M, '.ape');
  AssertEquals('three files', 3, Album([CueTrackPath(FDir + 'Album.wav', 1), CueTrackPath(FDir + 'Album.wav', 2),
    CueTrackPath(FDir + 'Album.wav', 3)], '.ape'));
  AssertTrue('one stream', FRes[0].Joined and FRes[2].Joined);
  AssertEquals('the first track', CeilDiv(Int64(49980) * 48000, 44100), FRes[0].Frames);
  Parts := Joined(['o1.ape', 'o2.ape', 'o3.ape']);
  AssertEquals('the length of all', Length(One), Length(Parts));
  AssertTrue('the samples of the file as a whole', CompareMem(@One[0], @Parts[0], Length(One)));
  AssertFalse('no temporary file is left', FileExists(FDir + 'o1.~.tmp.ape'));
end;
procedure TTestAlbum.EveryLengthIsTheLengthOfTheMusic;
const
  RATES: array[0..8] of Integer = (22050, 32000, 48000, 88200, 96000, 176400, 192000, 352800, 384000);
  FRAMES: array[0..2] of Integer = (10000, 10001, 4411);
var
  M: TSamples;
  R, N: Integer;
  One: TConvertResult;
begin
  One := Default(TConvertResult);
  M := Music(10001);
  FOpt.IfExists := ieReplace;
  for N := 0 to High(FRAMES) do
  begin
    WriteWav('in.wav', M, 0, FRAMES[N]);
    for R := 0 to High(RATES) do
    begin
      FOpt.SampleRate := RATES[R];
      AssertTrue(One.Message, ConvertFile(FDir + 'in.wav', FDir + 'out.wav', FOpt, nil, One));
      AssertEquals(Format('%d frames to %d Hz', [FRAMES[N], RATES[R]]),
        CeilDiv(Int64(FRAMES[N]) * RATES[R], 44100), One.Frames);
      AssertEquals('in the file', One.Frames * 6, Int64(Length(Decode('out.wav'))));
    end;
  end;
end;

{ a soft bump that ends with the file: its top must be in the new file, at
  its place and at its height }
procedure TTestAlbum.TheEndOfTheMusicIsThere;
const
  N = 8000;
  WIDTH = 16;
  RATES: array[0..2] of Integer = (176400, 352800, 88200);
var
  M: TSamples;
  B: TBytes;
  I, R, Factor, At, V: Integer;
  One: TConvertResult;
begin
  One := Default(TConvertResult);
  M := nil;
  SetLength(M, N * 2);
  for I := 0 to WIDTH - 1 do
  begin
    V := Round(8388607 * 0.5 * 0.5 * (1 - Cos(2 * Pi * (I + 0.5) / WIDTH)));
    M[(N - WIDTH + I) * 2] := V;
    M[(N - WIDTH + I) * 2 + 1] := V;
  end;
  WriteWav('in.wav', M, 0, N);
  FOpt.IfExists := ieReplace;
  for R := 0 to High(RATES) do
  begin
    Factor := RATES[R] div 44100;
    FOpt.SampleRate := RATES[R];
    AssertTrue(One.Message, ConvertFile(FDir + 'in.wav', FDir + 'out.wav', FOpt, nil, One));
    B := Decode('out.wav');
    AssertEquals('the length', N * Factor * 6, Length(B));
    { the top lies between the two middle samples of the bump }
    At := ((N - WIDTH div 2) * Factor - Factor div 2) * 6;
    V := B[At] or (B[At + 1] shl 8) or (ShortInt(B[At + 2]) * 65536);
    AssertTrue(Format('%d Hz: the top of the bump (%.4f)', [RATES[R], V / 8388608]),
      Abs(V / 8388608 - 0.5) < 0.02);
  end;
end;

procedure TTestAlbum.WhatIsNotResampledIsNotJoined;
var
  M: TSamples;
  I: Integer;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.Bits := 16;
  AssertEquals('three files', 3, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
  for I := 0 to 2 do
  begin
    AssertFalse('on its own', FRes[I].Joined);
    AssertEquals('its length', LENGTHS[I], FRes[I].Frames);
    AssertTrue('its level is known', FRes[I].PeakKnown and (FRes[I].PeakDB < -5.0) and (FRes[I].PeakDB > -8.0));
    AssertEquals('nothing lowered', 0.0, FRes[I].LoweredDB);
  end;
end;

{ the samples +1 +1 -1 -1 are a tone that rises 3 dB above them between two
  samples: resampled, it does not fit }
procedure TTestAlbum.AStreamThatClipsIsLoweredAsAWhole;
var
  Loud, Quiet: TSamples;
  I, C, Free_, Held: Integer;
  Lowered: Double;
  B: TBytes;
begin
  Loud := nil;
  SetLength(Loud, 20000 * 2);
  for I := 0 to 19999 do
    for C := 0 to 1 do
      if (I and 2) = 0 then Loud[I * 2 + C] := 8300000 else Loud[I * 2 + C] := -8300000;
  Quiet := Music(20000);
  WriteWav('t1.wav', Loud, 0, 20000);
  WriteWav('t2.wav', Quiet, 0, 20000);
  FOpt.SampleRate := 88200;
  FOpt.IfExists := ieReplace;

  FOpt.PreventClipping := False;
  AssertEquals(2, Album(['t1.wav', 't2.wav'], '.wav'));
  { away from where the loud track rings into it }
  B := Decode('o2.wav');
  Free_ := Top(B, Length(B) div 2);

  AssertEquals('nothing made again without the setting', 0, Length(FAgain));
  FOpt.PreventClipping := True;
  AssertEquals(2, Album(['t1.wav', 't2.wav'], '.wav'));
  AssertEquals('the second time was told once', 1, Length(FAgain));
  AssertEquals('with the level it is lowered by', FRes[0].LoweredDB, FAgain[0], 1e-9);
  for I := 0 to 1 do
  begin
    AssertEquals('no sample cut off', 0, FRes[I].ClippedSamples);
    AssertFalse('not clipped', FRes[I].Clipped);
    AssertTrue(Format('lowered by about 3 dB (%.2f)', [FRes[I].LoweredDB]),
      (FRes[I].LoweredDB < -2.5) and (FRes[I].LoweredDB > -3.5));
    AssertTrue(Format('the highest level is just below full scale (%.3f)', [FRes[I].PeakDB]),
      (FRes[I].PeakDB <= 0) and (FRes[I].PeakDB > -0.05));
  end;
  AssertEquals('one value for both tracks', FRes[0].LoweredDB, FRes[1].LoweredDB);
  AssertTrue('the loud track ends below full scale', Top(Decode('o1.wav')) < 8388607);
  { the quiet track went down with it }
  B := Decode('o2.wav');
  Held := Top(B, Length(B) div 2);
  Lowered := Power(10.0, FRes[1].LoweredDB / 20.0);
  AssertTrue(Format('the quiet track is lower by the same (%d, %d)', [Free_, Held]),
    Abs(Held / Free_ - Lowered) < 0.002);
end;

procedure TTestAlbum.ClippingIsCountedWhenItIsNotPrevented;
var
  Loud: TSamples;
  I, C: Integer;
  One: TConvertResult;
begin
  One := Default(TConvertResult);
  Loud := nil;
  SetLength(Loud, 20000 * 2);
  for I := 0 to 19999 do
    for C := 0 to 1 do
      if (I and 2) = 0 then Loud[I * 2 + C] := 8300000 else Loud[I * 2 + C] := -8300000;
  WriteWav('t1.wav', Loud, 0, 20000);
  FOpt.SampleRate := 88200;
  FOpt.PreventClipping := False;
  AssertTrue(One.Message, ConvertFile(FDir + 't1.wav', FDir + 'o1.wav', FOpt, nil, One));
  AssertTrue('clipped', One.Clipped);
  AssertTrue(Format('many samples (%d)', [One.ClippedSamples]), One.ClippedSamples > 10000);
  AssertTrue(Format('about 3 dB above full scale (%.2f)', [One.PeakDB]), (One.PeakDB > 2.5) and (One.PeakDB < 3.2));
  AssertEquals('not lowered', 0.0, One.LoweredDB);
  AssertTrue('held at full scale', Top(Decode('o1.wav')) >= 8388607);
end;

procedure TTestAlbum.ATrackThatIsThereIsLeftAndTheOthersAreMade;
var
  M: TSamples;
  One, Parts, Kept: TBytes;
  First, Second: Integer;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.SampleRate := 96000;
  One := Whole(M, '.wav');
  { something is there under the name of the second track }
  WriteWav('o2.wav', M, 0, 100);
  Kept := Decode('o2.wav');
  AssertEquals('two files', 2, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
  AssertTrue('the first', FRes[0].Status = csDone);
  AssertTrue('the second is left', FRes[1].Status = csTargetExists);
  AssertTrue('the third', FRes[2].Status = csDone);
  Parts := Decode('o2.wav');
  AssertTrue('what was there is as it was', (Length(Parts) = Length(Kept)) and CompareMem(@Kept[0], @Parts[0], Length(Kept)));
  { the two that were made are their parts of the album }
  Parts := Decode('o1.wav');
  First := Length(Parts);
  AssertTrue('the first part', CompareMem(@One[0], @Parts[0], First));
  Parts := Decode('o3.wav');
  Second := Length(One) - Length(Parts);
  AssertTrue('the third part', (Second > First) and CompareMem(@One[Second], @Parts[0], Length(Parts)));
  AssertEquals('nothing else in the folder', 6, FilesLeft);
end;

procedure TTestAlbum.AFailureFailsTheWholeStream;
var
  M: TSamples;
  S, T: array of string;
  I: Integer;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.SampleRate := 96000;
  S := nil;
  T := nil;
  SetLength(S, 3);
  SetLength(T, 3);
  for I := 0 to 2 do
  begin
    S[I] := FDir + Format('t%d.wav', [I + 1]);
    T[I] := FDir + Format('o%d.wav', [I + 1]);
  end;
  { the folder of the second target cannot be made: a file has its name }
  T[1] := FDir + 't1.wav\o2.wav';
  AssertEquals('no file', 0, ConvertAlbum(S, T, FOpt, nil, FRes));
  for I := 0 to 2 do
    AssertTrue(Format('track %d failed with the others', [I + 1]), FRes[I].Status = csWriteFailed);
  AssertEquals('only the sources are there', 3, FilesLeft);
end;

procedure TTestAlbum.CancellingLeavesNoFile;
var
  M: TSamples;
  I: Integer;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.SampleRate := 96000;
  FStopAt := 0.5;
  AssertEquals('no file', 0, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
  for I := 0 to 2 do AssertTrue('cancelled', FRes[I].Status = csCancelled);
  AssertEquals('only the sources are there', 3, FilesLeft);
end;

procedure TTestAlbum.TwoTracksWithOneTargetAreRefused;
var
  M: TSamples;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  AssertEquals('one file', 1, ConvertAlbum([FDir + 't1.wav', FDir + 't2.wav'], [FDir + 'same.wav', FDir + 'SAME.wav'],
    FOpt, nil, FRes));
  AssertTrue('the first is made', FRes[0].Status = csDone);
  AssertTrue('the second is refused', FRes[1].Status = csRefused);
end;

procedure TTestAlbum.ProgressRunsFromStartToEnd;
var
  M: TSamples;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  { one stream of three }
  FOpt.SampleRate := 96000;
  AssertEquals(3, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
  AssertTrue('it was told', FCalls > 3);
  AssertTrue('never back', FRising);
  AssertTrue(Format('to the end (%.3f)', [FLast]), FLast > 0.95);
  { three files on their own }
  FLast := -1;
  FOpt.SampleRate := 0;
  FOpt.IfExists := ieReplace;
  AssertEquals(3, Album(['t1.wav', 't2.wav', 't3.wav'], '.wav'));
  AssertTrue('never back', FRising);
  AssertTrue(Format('to the end (%.3f)', [FLast]), FLast > 0.95);
end;

procedure TTestAlbum.AnAlbumBecomesDsdAsOneStream;
var
  M: TSamples;
  I: Integer;
  Cum, Edge, Before, All, Len: Int64;
  Steps: TDsdFileSteps;
begin
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.Target := ctDsf;
  AssertEquals('three files', 3, Album(['t1.wav', 't2.wav', 't3.wav'], '.dsf'));
  Cum := 0;
  Before := 0;
  All := 0;
  for I := 0 to 2 do
  begin
    AssertTrue('one stream', FRes[I].Joined);
    Inc(Cum, LENGTHS[I]);
    { a byte of DSD64 for every sample at 352.8 kHz }
    Edge := CeilDiv(Cum * 352800, 44100);
    Len := Edge - Before;
    AssertEquals(Format('the bits of track %d', [I + 1]), Len * 8, FRes[I].Frames);
    Before := Edge;
    Steps := TDsdFileSteps.Create(FDir + Format('o%d.dsf', [I + 1]));
    try
      AssertEquals('in the file', Len, Steps.Total);
      Inc(All, Steps.Total);
    finally
      Steps.Free;
    end;
  end;
  AssertEquals('three seconds of DSD64 in all', Int64(3) * 2822400 div 8, All);
end;

procedure TTestAlbum.ADsdAlbumBecomesPcmAsOneStream;
var
  M: TSamples;
  I: Integer;
  B, One: TBytes;
  R: TConvertResult;
begin
  R := Default(TConvertResult);
  M := Music(132300);
  WritePieces(M, LENGTHS);
  FOpt.Target := ctDsf;
  AssertEquals('three DSD files', 3, Album(['t1.wav', 't2.wav', 't3.wav'], '.dsf'));
  FOpt.Target := ctWav;
  AssertEquals('three PCM files', 3,
    ConvertAlbum([FDir + 'o1.dsf', FDir + 'o2.dsf', FDir + 'o3.dsf'],
      [FDir + 'p1.wav', FDir + 'p2.wav', FDir + 'p3.wav'], FOpt, nil, FRes));
  for I := 0 to 2 do
  begin
    AssertTrue('one stream', FRes[I].Joined);
    AssertEquals('88.2 kHz', 88200, FRes[I].OutRate);
    AssertFalse('nothing clipped', FRes[I].Clipped);
    { the level of the music it was made from: 0.5 of full scale at most }
    AssertTrue(Format('the highest level (%.2f dB)', [FRes[I].PeakDB]),
      FRes[I].PeakKnown and (FRes[I].PeakDB < -5.0) and (FRes[I].PeakDB > -8.0));
  end;
  B := Joined(['p1.wav', 'p2.wav', 'p3.wav']);
  AssertEquals('three seconds at 88.2 kHz', 3 * 88200 * 6, Length(B));
  { the same music as one DSD file gives the same samples: the filter runs
    on from track to track }
  FOpt.Target := ctDsf;
  WriteWav('whole\in.wav', M, 0, 132300);
  AssertTrue(R.Message, ConvertFile(FDir + 'whole\in.wav', FDir + 'whole\out.dsf', FOpt, nil, R));
  FOpt.Target := ctWav;
  AssertTrue(R.Message, ConvertFile(FDir + 'whole\out.dsf', FDir + 'whole\p.wav', FOpt, nil, R));
  One := Decode('whole\p.wav');
  AssertEquals('the length of the whole', Length(One), Length(B));
  AssertTrue('the samples of the album as one file', CompareMem(@One[0], @B[0], Length(B)));
end;

initialization
  RegisterTest(TTestAlbum);

end.
