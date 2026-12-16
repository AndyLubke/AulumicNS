unit TestAlbumRows;

{ ==============================================================================
  Aulumic Converter tests - TestAlbumRows
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The rows of the list with its albums: which files are an album, which album
  is one stream, and that those are the parts the conversion itself makes -
  for every kind of source and every setting that decides it.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACConvert, ACWriters, ACAlbumRows, ACSourceInfo;

type
  TBoolArray = array of Boolean;

type

  { TTestAlbumRows }

  TTestAlbumRows = class(TTestCase)
  private
    FDir: string;
    FPaths: array of string;
    FFacts: array of TStreamFacts;
    procedure MakeWav(const AName: string; ARate, AChannels, ABits: Integer);
    procedure MakeDsf(const AName, AFromWav: string; AMultiple: Integer);
    procedure MakeSources;
    function Made(const AFolders, AKeys: array of string): TRowFiles;
    function RowsFor(const AOpt: TConvertOptions): TAlbumRows;
    function RunsOfTheConversion(const AOpt: TConvertOptions): TStreamRuns;
    function RunsText(const ARuns: TStreamRuns): string;
    function OptText(const AOpt: TConvertOptions): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure FilesOfOneFolderAreAnAlbum;
    procedure InAFolderWithStreamsEachStreamIsAnAlbum;
    procedure NothingIsSaidOfStreamsBeforeEveryFileWasLookedAt;
    procedure AnAlbumIsNamedByItsTagElseByItsFolder;
    procedure TheKeyFromTheFactsIsTheKeyOfTheChainBuilt;
    procedure TheAlbumsOfTheListAreThoseOfTheConversion;
    procedure AResampledFolderIsWhatIsExpected;
    procedure TheStoreOpensEveryFileForItsFacts;
    procedure AnAlbumRowTakesItsTracksAlong;
    procedure TheFilesOfTheRowsAndTheRowsOfTheFiles;
    procedure TheLineUnderTheListForAnAlbum;
    procedure AnAlbumWithoutAJobSaysNothing;
    procedure TheStateOfAnAlbumInAJob;
    procedure TheCoresAndTheLength;
  end;

implementation

uses
  ALCueSheet, ACJobs, uOSUtils;

const
  TARGETS: array[0..3] of TConvertTarget = (ctWav, ctFlac, ctDsf, ctApe);
  RATES: array[0..7] of Integer = (0, 44100, 48000, 88200, 96000, 176400, 352800, 705600);
  DSD_RATES: array[0..3] of Integer = (0, 64, 128, 512);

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

procedure TTestAlbumRows.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('AulumicConverterTests-%d', [GetProcessID]) + PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir + 'A');
  ForceDirectories(FDir + 'B');
  ForgetCueSheets;
  FPaths := nil;
  FFacts := nil;
end;

procedure TTestAlbumRows.TearDown;
begin
  DeleteTree(FDir);
end;

procedure TTestAlbumRows.MakeWav(const AName: string; ARate, AChannels, ABits: Integer);
var
  F: TFileStream;
  W: TWavWriter;
  Data: array of Byte;
  I, C, P, Step, V, Frames: Integer;
  Mask: Cardinal;
begin
  Frames := ARate div 10;
  Step := ABits div 8;
  Data := nil;
  SetLength(Data, Frames * AChannels * Step);
  P := 0;
  for I := 0 to Frames - 1 do
    for C := 0 to AChannels - 1 do
    begin
      V := Round(Sin(2 * Pi * (220 + 110 * C) * I / ARate) * 0.3 * 2147483647);
      V := SarLongint(V, 32 - ABits);
      Data[P] := Byte(V and $FF);
      Data[P + 1] := Byte((V shr 8) and $FF);
      if Step > 2 then Data[P + 2] := Byte((V shr 16) and $FF);
      Inc(P, Step);
    end;
  Mask := 0;
  if AChannels > 2 then Mask := UsualChannelMask(AChannels);
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TWavWriter.Create(F, ARate, AChannels, ABits, Mask, Length(Data));
    try
      W.Write(@Data[0], Length(Data));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestAlbumRows.MakeDsf(const AName, AFromWav: string; AMultiple: Integer);
var
  Opt: TConvertOptions;
  Res: TConvertResult;
begin
  Opt := DefaultConvertOptions;
  Opt.Target := ctDsf;
  Opt.DsdRate := AMultiple;
  Res := Default(TConvertResult);
  AssertTrue('made ' + AName + ': ' + Res.Message, ConvertFile(FDir + AFromWav, FDir + AName, Opt, nil, Res));
end;

{ Two folders with every kind of neighbour: the same format, another rate,
  another bit depth, more channels, one channel, DSD at three rates, and a
  file that is not there. In list order. }
procedure TTestAlbumRows.MakeSources;
const
  NAMES: array[0..15] of string = ('A\01.wav', 'A\02.wav', 'A\03.wav', 'A\04.wav', 'A\05.wav', 'A\06.wav',
    'A\07.wav', 'A\08.wav', 'B\01.dsf', 'B\02.dsf', 'B\03.dsf', 'B\04.dsf', 'B\05.dsf', 'B\06.dsf', 'B\07.wav',
    'B\08.wav');
var
  I: Integer;
begin
  MakeWav('A\01.wav', 44100, 2, 16);
  MakeWav('A\02.wav', 44100, 2, 16);
  MakeWav('A\03.wav', 44100, 2, 24);
  MakeWav('A\04.wav', 96000, 2, 24);
  MakeWav('A\05.wav', 96000, 2, 24);
  MakeWav('A\06.wav', 48000, 6, 24);
  MakeWav('A\07.wav', 48000, 6, 24);
  { A\08.wav is not made }
  MakeWav('B\07.wav', 44100, 1, 16);
  MakeWav('B\08.wav', 44100, 2, 16);
  MakeDsf('B\01.dsf', 'B\08.wav', 64);
  MakeDsf('B\02.dsf', 'B\08.wav', 64);
  MakeDsf('B\03.dsf', 'B\07.wav', 64);
  MakeDsf('B\04.dsf', 'B\08.wav', 128);
  MakeDsf('B\05.dsf', 'B\08.wav', 256);
  MakeDsf('B\06.dsf', 'B\08.wav', 512);
  SetLength(FPaths, Length(NAMES));
  SetLength(FFacts, Length(NAMES));
  for I := 0 to High(NAMES) do
  begin
    FPaths[I] := FDir + NAMES[I];
    FFacts[I] := ReadStreamFacts(FPaths[I]);
  end;
end;

function TTestAlbumRows.Made(const AFolders, AKeys: array of string): TRowFiles;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AFolders));
  for I := 0 to High(AFolders) do
  begin
    Result[I].Path := 'C:\Music\' + AFolders[I] + '\' + Format('%.2d.flac', [I + 1]);
    Result[I].Known := AKeys[I] <> '?';
    if Result[I].Known then Result[I].Key := AKeys[I];
  end;
end;

function TTestAlbumRows.RowsFor(const AOpt: TConvertOptions): TAlbumRows;
var
  Files: TRowFiles;
  I: Integer;
begin
  Files := nil;
  SetLength(Files, Length(FPaths));
  for I := 0 to High(FPaths) do
  begin
    Files[I].Path := FPaths[I];
    Files[I].Known := True;
    Files[I].Key := StreamKeyOf(FFacts[I], AOpt);
  end;
  Result := BuildAlbumRows(Files);
end;

function TTestAlbumRows.RunsOfTheConversion(const AOpt: TConvertOptions): TStreamRuns;
var
  I, L, N: Integer;
begin
  Result := nil;
  SetLength(Result, Length(FPaths));
  N := 0;
  I := 0;
  while I <= High(FPaths) do
  begin
    L := AlbumRunLength(FPaths, I, AOpt);
    if L > 1 then
    begin
      Result[N].First := I;
      Result[N].Count := L;
      Inc(N);
    end;
    Inc(I, L);
  end;
  SetLength(Result, N);
end;

function TTestAlbumRows.RunsText(const ARuns: TStreamRuns): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(ARuns) do Result := Result + Format('%d+%d ', [ARuns[I].First, ARuns[I].Count]);
end;

function TTestAlbumRows.OptText(const AOpt: TConvertOptions): string;
begin
  Result := Format('target %d, rate %d, stereo %d, DSD rate %d, filter %d', [Ord(AOpt.Target), AOpt.SampleRate,
    Ord(AOpt.Stereo), AOpt.DsdRate, Ord(AOpt.DsdLowPass)]);
end;

procedure TTestAlbumRows.FilesOfOneFolderAreAnAlbum;
var
  R: TAlbumRows;
begin
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'Two', 'Three', 'Three'], ['', '', '', '', 'k', 'k']));
  AssertEquals('two albums of three and two, a file on its own: rows', 8, Length(R));
  AssertTrue('the album comes first', R[0].IsAlbum);
  AssertEquals('its first file', 0, R[0].First);
  AssertEquals('its files', 3, R[0].Count);
  AssertFalse('files converted one by one are no stream', R[0].OneStream);
  AssertTrue('every file was looked at', R[0].Settled);
  AssertEquals('a file knows its album', 0, R[2].Parent);
  AssertFalse('one file in a folder is no album', R[4].IsAlbum);
  AssertEquals('and has none', -1, R[4].Parent);
  AssertEquals('it is the fourth file', 3, R[4].First);
  AssertTrue('the second album', R[5].IsAlbum);
  AssertTrue('is one stream', R[5].OneStream);
  AssertEquals('its files', 2, R[5].Count);
  AssertEquals('its last file', 5, R[7].First);
  AssertEquals('its album', 5, R[7].Parent);
  AssertEquals('the row of a file', 6, RowOfFile(R, 4));
  AssertEquals('no such file', -1, RowOfFile(R, 6));
  AssertEquals('one stream in the list', 1, Length(StreamRunsOf(R)));
  AssertEquals('no file, no row', 0, Length(BuildAlbumRows([])));
  { the same folder again further on is another album }
  R := BuildAlbumRows(Made(['One', 'One', 'Two', 'One', 'One'], ['k', 'k', 'k', 'k', 'k']));
  AssertEquals('two albums around a file', 7, Length(R));
  AssertEquals('two streams', '0+2 3+2 ', RunsText(StreamRunsOf(R)));
end;

procedure TTestAlbumRows.InAFolderWithStreamsEachStreamIsAnAlbum;
var
  R: TAlbumRows;
begin
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'One', 'One', 'One', 'One'], ['a', 'a', 'b', 'b', 'b', '', 'a']));
  AssertEquals('two albums and two files: rows', 9, Length(R));
  AssertEquals('the streams', '0+2 2+3 ', RunsText(StreamRunsOf(R)));
  AssertFalse('a file that goes alone', R[7].IsAlbum);
  AssertEquals('has no album', -1, R[7].Parent);
  AssertEquals('nor has the last, whose like is not beside it', -1, R[8].Parent);
  { files converted on their own beside a stream are rows of their own }
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'One'], ['', '', 'a', 'a']));
  AssertEquals('two files and an album', 5, Length(R));
  AssertFalse('the first file has no album', R[0].IsAlbum or (R[0].Parent >= 0));
  AssertFalse('nor the second', R[1].IsAlbum or (R[1].Parent >= 0));
  AssertTrue('the stream is', R[2].IsAlbum and R[2].OneStream);
  { a folder without a stream is one album, whatever its files are }
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'One'], ['', 'a', 'b', '']));
  AssertEquals('one album of four', 5, Length(R));
  AssertTrue('an album', R[0].IsAlbum and (R[0].Count = 4));
  AssertFalse('that is no stream', R[0].OneStream);
end;

procedure TTestAlbumRows.NothingIsSaidOfStreamsBeforeEveryFileWasLookedAt;
var
  R: TAlbumRows;
begin
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'Two', 'Two'], ['a', '?', 'b', 'a', 'a']));
  AssertEquals('the folder is one album meanwhile: rows', 7, Length(R));
  AssertEquals('of all its files', 3, R[0].Count);
  AssertFalse('no stream yet', R[0].OneStream);
  AssertFalse('and it says that it waits', R[0].Settled);
  AssertTrue('the other folder is known', R[4].OneStream and R[4].Settled);
  AssertEquals('only that one counts as a stream', '3+2 ', RunsText(StreamRunsOf(R)));
end;

procedure TTestAlbumRows.AnAlbumIsNamedByItsTagElseByItsFolder;
var
  F: TRowFiles;
  R: TAlbumRows;
begin
  F := Made(['Kind of Folder', 'Kind of Folder', 'Other', 'Other'], ['', '', '', '']);
  F[0].Album := 'Blue';
  F[1].Album := ' Blue ';
  F[2].Album := 'Green';
  R := BuildAlbumRows(F);
  AssertEquals('the tag the files share', 'Blue', R[0].Title);
  AssertEquals('the folder when they share none', 'Other', R[3].Title);
  F[0].Album := '';
  F[1].Album := '';
  AssertEquals('the folder when there is no tag', 'Kind of Folder', BuildAlbumRows(F)[0].Title);
  AssertEquals('a track of a cue sheet lies where its file lies', 'Live',
    FolderNameOf('C:\Music\Live\Concert|03.flac'));
end;

procedure TTestAlbumRows.TheKeyFromTheFactsIsTheKeyOfTheChainBuilt;
var
  Opt: TConvertOptions;
  T, R, S, D, L, I, Joined: Integer;
begin
  MakeSources;
  Joined := 0;
  for T := 0 to High(TARGETS) do
    for R := 0 to High(RATES) do
      for S := 0 to 1 do
        for D := 0 to High(DSD_RATES) do
          for L := 0 to 1 do
          begin
            if (TARGETS[T] <> ctDsf) and (D > 0) then Continue;
            Opt := DefaultConvertOptions;
            Opt.Target := TARGETS[T];
            Opt.SampleRate := RATES[R];
            Opt.Stereo := S = 1;
            Opt.DsdRate := DSD_RATES[D];
            Opt.DsdLowPass := L = 1;
            for I := 0 to High(FPaths) do
            begin
              AssertEquals(ExtractFileName(FPaths[I]) + ' with ' + OptText(Opt), OpenedStreamKey(FPaths[I], Opt),
                StreamKeyOf(FFacts[I], Opt));
              if StreamKeyOf(FFacts[I], Opt) <> '' then Inc(Joined);
            end;
          end;
  AssertTrue('the settings tried join files', Joined > 500);
  AssertFalse('a file that is not there opens', FFacts[7].Opens);
  AssertTrue('a DSD file is known as one', FFacts[8].Dsd and FFacts[8].Opens);
  AssertEquals('with its rate', 2822400, FFacts[8].DsdRate);
  AssertTrue('the DSD stage hands out a lower rate itself where it can', FFacts[13].Decim[True] <> 0);
end;

procedure TTestAlbumRows.TheAlbumsOfTheListAreThoseOfTheConversion;
var
  Opt: TConvertOptions;
  T, R, S, D, L, WithRuns: Integer;
  Mine, Theirs: string;
begin
  MakeSources;
  WithRuns := 0;
  for T := 0 to High(TARGETS) do
    for R := 0 to High(RATES) do
      for S := 0 to 1 do
        for D := 0 to High(DSD_RATES) do
          for L := 0 to 1 do
          begin
            if (TARGETS[T] <> ctDsf) and (D > 0) then Continue;
            Opt := DefaultConvertOptions;
            Opt.Target := TARGETS[T];
            Opt.SampleRate := RATES[R];
            Opt.Stereo := S = 1;
            Opt.DsdRate := DSD_RATES[D];
            Opt.DsdLowPass := L = 1;
            Theirs := RunsText(RunsOfTheConversion(Opt));
            Mine := RunsText(StreamRunsOf(RowsFor(Opt)));
            AssertEquals(OptText(Opt), Theirs, Mine);
            if Theirs <> '' then Inc(WithRuns);
          end;
  AssertTrue('most settings make streams', WithRuns > 60);
end;

procedure TTestAlbumRows.AResampledFolderIsWhatIsExpected;
var
  Opt: TConvertOptions;
begin
  MakeSources;
  Opt := DefaultConvertOptions;
  Opt.Target := ctFlac;
  { nothing is resampled: PCM files go one by one; DSD files of one rate together, and DSD512 beside DSD256,
    whose DSD stage hands out the same 352.8 kHz }
  AssertEquals('as the files are', '8+3 12+2 ', RunsText(StreamRunsOf(RowsFor(Opt))));
  Opt.SampleRate := 96000;
  { 16 bit at 44.1 kHz; 24 bit alone; 96 kHz stays; the two of six channels;
    DSD64 x 3; the other DSD rates alone; mono and stereo apart }
  AssertEquals('to 96 kHz', '0+2 5+2 8+3 ', RunsText(StreamRunsOf(RowsFor(Opt))));
  AssertEquals('and the conversion says the same', '0+2 5+2 8+3 ', RunsText(RunsOfTheConversion(Opt)));
end;

procedure TTestAlbumRows.TheStoreOpensEveryFileForItsFacts;
var
  Store: TSourceInfoStore;
  Opt: TConvertOptions;
  Facts: TStreamFacts;
  Info: TSourceInfo;
  I: Integer;
  Until_: QWord;
begin
  MakeSources;
  Opt := DefaultConvertOptions;
  Opt.SampleRate := 96000;
  Store := TSourceInfoStore.Create;
  try
    AssertFalse('nothing is known of a file nobody asked for', Store.GetFacts(FPaths[0], Facts));
    for I := 0 to High(FPaths) do Store.Want(FPaths[I]);
    Until_ := GetTickCount64 + 20000;
    while ((Store.Pending > 0) or (Store.FactsPending > 0)) and (GetTickCount64 < Until_) do Sleep(10);
    AssertEquals('every file was opened', 0, Store.FactsPending);
    for I := 0 to High(FPaths) do
    begin
      AssertTrue('read: ' + FPaths[I], Store.Get(FPaths[I], Info));
      AssertTrue('opened: ' + FPaths[I], Store.GetFacts(FPaths[I], Facts));
      AssertEquals('the same facts: ' + FPaths[I], StreamKeyOf(FFacts[I], Opt), StreamKeyOf(Facts, Opt));
      AssertEquals('opens: ' + FPaths[I], FFacts[I].Opens, Facts.Opens);
    end;
    AssertEquals('one answer a file', Length(FPaths), Store.FactsVersion);
    AssertEquals('and the list''s own count is not touched', Length(FPaths), Store.Version);
    Store.Want(FPaths[0]);
    Sleep(50);
    AssertEquals('a file is opened once', Length(FPaths), Store.FactsVersion);
  finally
    Store.Free;
  end;
end;

function Sel(const ARows: TAlbumRows; const AOn: array of Integer): TBoolArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ARows));
  for I := 0 to High(AOn) do Result[AOn[I]] := True;
end;

function SelText(const A: array of Boolean): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(A) do if A[I] then Result := Result + IntToStr(I) + ' ';
end;

procedure TTestAlbumRows.AnAlbumRowTakesItsTracksAlong;
var
  R: TAlbumRows;
  S, Was: TBoolArray;
begin
  { rows: 0 album (1, 2, 3), 4 a file, 5 album (6, 7) }
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'Two', 'Three', 'Three'], ['k', 'k', 'k', '', 'k', 'k']));
  AssertEquals('rows', 8, Length(R));
  Was := Sel(R, []);
  S := Sel(R, [0]);
  SyncAlbumSelection(R, S, Was);
  AssertEquals('a click on the album takes its tracks', '0 1 2 3 ', SelText(S));
  AssertTrue('and it is remembered', Was[0]);
  { a Ctrl+click on one of its tracks: the album is no longer all chosen }
  S[2] := False;
  SyncAlbumSelection(R, S, Was);
  AssertEquals('the album lets go, the other tracks stay', '1 3 ', SelText(S));
  { a Ctrl+click on the album again }
  S[0] := True;
  SyncAlbumSelection(R, S, Was);
  AssertEquals('all of it again', '0 1 2 3 ', SelText(S));
  { a Ctrl+click that takes the album away }
  S[0] := False;
  SyncAlbumSelection(R, S, Was);
  AssertEquals('its tracks go with it', '', SelText(S));
  { a click on one track }
  S := Sel(R, [6]);
  SyncAlbumSelection(R, S, Was);
  AssertEquals('one track is one track', '6 ', SelText(S));
  { Shift over every track of an album }
  S := Sel(R, [4, 6, 7]);
  SyncAlbumSelection(R, S, Was);
  AssertEquals('an album all of whose tracks are chosen is chosen', '4 5 6 7 ', SelText(S));
  { a click on a track of it after that }
  S := Sel(R, [7]);
  SyncAlbumSelection(R, S, Was);
  AssertEquals('only that track', '7 ', SelText(S));
end;

procedure TTestAlbumRows.TheFilesOfTheRowsAndTheRowsOfTheFiles;
var
  R: TAlbumRows;
  F, Rows: TIntArray;
begin
  R := BuildAlbumRows(Made(['One', 'One', 'One', 'Two', 'Three', 'Three'], ['k', 'k', 'k', '', 'k', 'k']));
  F := FilesOfRows(R, Sel(R, [0, 1, 2, 3, 7]));
  AssertEquals('files', 4, Length(F));
  AssertEquals('the album''s first', 0, F[0]);
  AssertEquals('the last file', 5, F[3]);
  Rows := RowsOfFiles(R, [0, 1, 2, 5]);
  AssertEquals('the album and its files and one more', 5, Length(Rows));
  AssertEquals('the album first', 0, Rows[0]);
  AssertEquals('the file of the other album', 7, Rows[4]);
  Rows := RowsOfFiles(R, [4, 5]);
  AssertEquals('both files of the second album with it', 3, Length(Rows));
  AssertEquals('its row', 5, Rows[0]);
  AssertEquals('no file, no row', 0, Length(RowsOfFiles(R, [])));
  AssertEquals('a file beyond the list', 0, Length(RowsOfFiles(R, [9])));
end;

procedure TTestAlbumRows.TheLineUnderTheListForAnAlbum;
var
  R: TAlbumRows;
  Infos: array of TSourceInfo;
  I: Integer;
begin
  R := BuildAlbumRows(Made(['One', 'One', 'One'], ['k', 'k', 'k']));
  Infos := nil;
  SetLength(Infos, 3);
  for I := 0 to 2 do
  begin
    Infos[I].Readable := True;
    Infos[I].Bits := 24;
    Infos[I].Rate := 96000;
    Infos[I].Seconds := 1200 + I;
  end;
  AssertEquals('one stream', '3 tracks, 1:00:03, FLAC, 24 bit, 96 kHz. Converted as one stream, on one core.',
    AlbumDetails(R[0], ['FLAC', 'FLAC', 'FLAC'], Infos, [True, True, True]));
  Infos[1].Rate := 48000;
  R := BuildAlbumRows(Made(['One', 'One', 'One'], ['', '', '']));
  AssertEquals('what they do not share is left out', '3 tracks, 1:00:03, FLAC, 24 bit. Each track is converted on its own.',
    AlbumDetails(R[0], ['FLAC', 'FLAC', 'FLAC'], Infos, [True, True, True]));
  AssertEquals('mixed formats', '3 tracks, 1:00:03, 24 bit. Each track is converted on its own.',
    AlbumDetails(R[0], ['FLAC', 'WAV', 'FLAC'], Infos, [True, True, True]));
  R := BuildAlbumRows(Made(['One', 'One', 'One'], ['k', '?', 'k']));
  AssertEquals('while a file is still read', '3 tracks, FLAC ...',
    AlbumDetails(R[0], ['FLAC', 'FLAC', 'FLAC'], Infos, [True, False, True]));
  AssertEquals('the count', '3 tracks', AlbumCountText(R[0]));
  R := BuildAlbumRows(Made(['One', 'One', 'One'], ['k', 'k', 'k']));
  AssertEquals('the count of a stream', '3 tracks, one stream', AlbumCountText(R[0]));
end;

procedure TTestAlbumRows.AnAlbumWithoutAJobSaysNothing;
var
  R: TAlbumRows;
  St: TAlbumJobState;
begin
  R := BuildAlbumRows(Made(['One', 'One'], ['k', 'k']));
  St := AlbumJobState(nil, R[0]);
  AssertEquals('no text', '', St.Text);
  AssertFalse('no bar', St.Bar);
end;

procedure TTestAlbumRows.TheStateOfAnAlbumInAJob;
var
  F: array of TJobFile;
  St: TAlbumJobState;
  I: Integer;
begin
  F := nil;
  SetLength(F, 4);
  St := AlbumStateOf(F);
  AssertEquals('all wait', 'Waiting', St.Text);
  AssertFalse('no bar yet', St.Bar);
  { the first track written, the second half written, two to come }
  F[0].State := jsRunning;
  F[0].Progress := CONVERT_SHARE;
  F[1].State := jsRunning;
  F[1].Progress := CONVERT_SHARE / 2;
  St := AlbumStateOf(F);
  AssertTrue('a bar while it runs', St.Bar);
  AssertEquals('one and a half of four', 0.375, St.Fraction, 1e-9);
  AssertEquals('as a percentage', '38 %', St.Text);
  for I := 0 to 3 do
  begin
    F[I].State := jsDone;
    F[I].Progress := 1;
  end;
  St := AlbumStateOf(F);
  AssertEquals('done', 'Done', St.Text);
  AssertFalse('no bar then', St.Bar);
  F[2].Res.LoweredDB := -0.5;
  AssertEquals('lowered', 'Done, lowered', AlbumStateOf(F).Text);
  F[1].State := jsFailed;
  AssertEquals('one failed', '1 failed', AlbumStateOf(F).Text);
  for I := 0 to 3 do F[I].State := jsFailed;
  AssertEquals('a stream fails as a whole', 'Failed', AlbumStateOf(F).Text);
  for I := 0 to 3 do F[I].State := jsLeft;
  AssertEquals('all there already', 'Left (were there)', AlbumStateOf(F).Text);
  F[3].State := jsCancelled;
  AssertEquals('cancelled', 'Cancelled', AlbumStateOf(F).Text);
  AssertEquals('no files', '', AlbumStateOf([]).Text);
  { made again: the first track is written again, the second waits again }
  for I := 0 to 3 do
  begin
    F[I].State := jsWaiting;
    F[I].Progress := 0;
    F[I].AgainDB := -0.37;
  end;
  F[0].State := jsRunning;
  St := AlbumStateOf(F);
  AssertEquals('made again while it runs', -0.37, St.AgainDB, 1e-9);
  AssertTrue('with its bar from the start', St.Bar);
  F[0].State := jsDone;
  F[0].Progress := 1;
  F[1].State := jsRunning;
  AssertEquals('still while a track waits', -0.37, AlbumStateOf(F).AgainDB, 1e-9);
  for I := 0 to 3 do F[I].State := jsDone;
  AssertEquals('not once it is done', 0.0, AlbumStateOf(F).AgainDB);
end;

procedure TTestAlbumRows.TheCoresAndTheLength;
begin
  AssertEquals('Converting on 3 of 8 cores', CoresText(3, 8));
  { (what is shown follows the PC's notation: 0,4 on a PC with a comma) }
  AssertEquals('0.4 dB', PointNotation(LowerText(-0.37)));
  AssertEquals('never nothing', '0.1 dB', PointNotation(LowerText(-0.01)));
  AssertEquals('pass 2 of 2', AgainText);
  AssertEquals('an album is in pass 2 of 2, 0.4 dB lower to avoid clipping', PointNotation(AgainStatusText(1, 0, -0.37)));
  AssertEquals('a file is in pass 2 of 2, 2.9 dB lower to avoid clipping', PointNotation(AgainStatusText(0, 1, -2.93)));
  AssertEquals('2 albums are in pass 2 of 2, lower, to avoid clipping', PointNotation(AgainStatusText(2, 0, -0.37)));
  AssertEquals('3 files are in pass 2 of 2, lower, to avoid clipping', PointNotation(AgainStatusText(0, 3, -0.37)));
  AssertEquals('2 albums and files are in pass 2 of 2, lower, to avoid clipping', PointNotation(AgainStatusText(1, 1, -0.37)));
  AssertEquals('nothing', '', AgainStatusText(0, 0, 0));
  AssertEquals('never more than there are', 'Converting on 8 of 8 cores', CoresText(9, 8));
  AssertEquals('one', 'Converting on 1 of 1 core', CoresText(1, 1));
  AssertEquals('4:32', 272, SecondsOf('4:32'));
  AssertEquals('1:02:10', 3730, SecondsOf('1:02:10'));
  AssertEquals('no length', 0, SecondsOf('--:--'));
  AssertEquals('nothing', 0, SecondsOf(''));
  AssertEquals('4:32', LengthText(272));
  AssertEquals('1:02:10', LengthText(3730));
  AssertEquals('', LengthText(0));
end;

initialization
  RegisterTest(TTestAlbumRows);

end.
