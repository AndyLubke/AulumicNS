{ =============================================================================
  AulumicNS tests - TestWmaTags
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of a Windows Media Audio file (file_wma): what is read, what a
  save keeps, changes and checks, and what is never saved. The files are a
  small file of Windows' own encoder whose header is taken apart and put
  together again with the objects a test asks for. Damaged files are in
  TestDamagedFiles.
  =============================================================================}
unit TestWmaTags;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TWmaParts = array of TBytes;

{ Text as UTF-16 with the zero that ends it }
function WmaU16(const S: string): TBytes;
function WmaDword(AValue: Cardinal): TBytes;
{ An object of a header: its name, its size, its body }
function WmaObj(const AGuid: string; const ABody: TBytes): TBytes;
{ The content description with its five texts ('' = none) }
function WmaCd(const ATitle, AAuthor, ACopyright, ADescription, ARating: string): TBytes;
{ An attribute of the extended content description, and one of the metadata
  library }
function WmaExtItem(const AName: string; AKind: Word; const AValue: TBytes): TBytes;
function WmaLibItem(AStream: Word; const AName: string; AKind: Word; const AValue: TBytes; ALang: Word = 0): TBytes;
{ The attributes as their object; ACount -1: as many as there are }
function WmaAttrs(const AGuid: string; const AItems: array of TBytes; ACount: Integer = -1): TBytes;
{ What a picture attribute holds }
function WmaPicture(AKind: Byte; const AMime, ADescription: string; const AData: TBytes): TBytes;
function WmaParts(const AItems: array of TBytes): TWmaParts;
{ AFile with a new header: the objects named in ADrop left out (in the
  header and in its extension), ATop added to the header and AKids to the
  extension, the sizes and the file size the header names set right }
function WmaRebuild(const AFile: TBytes; const ADrop: array of string; const ATop, AKids: TWmaParts): TBytes;
{ The small file with every kind of tag }
function WmaTaggedFile: TBytes;
function WmaTestPicture(ASeed, ASize: Integer): TBytes;

type
  TTestWmaTags = class(TTestCase)
  private
    FDir: string;
    function Put(const AName: string; const ABytes: TBytes): string;
    // Sets AField to AValue ('' removes it) and saves; '' when saved
    function SetField(const AFile, AField, AValue: string): string;
    function SetValues(const AFile, AField: string; const AValues: array of string): string;
    // The values of a field, divided by '|'
    function Field(const AFile, AField: string): string;
    function Complete(const AFile: string): Boolean;
    function Has(const AFile: string; const ABytes: TBytes): Boolean;
    function BehindHeader(const AFile: TBytes): TBytes;
    procedure CheckSound(const AFile: string);
    procedure CheckNeverSaved(const AName: string; const AFile: TBytes; const AShows, AValue: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheNamesOfTheFields;
    procedure AFileWithoutTagsGetsThem;
    procedure EveryKindOfTagIsRead;
    procedure ASaveWithoutAChangeLeavesTheFileAsItWas;
    procedure ASaveKeepsEveryAttributeThatWasNotEdited;
    procedure TakingTheTagsOutAgainGivesTheFileBack;
    procedure SeveralValuesAndFieldsRemoved;
    procedure TheCoverIsReadReplacedAndRemoved;
    procedure ALargePictureGoesIntoTheLibrary;
    procedure ALongTextGoesIntoTheLibrary;
    procedure TheTrackNumberCountedFromZero;
    procedure AnAttributeThatNamesATextOfTheContentDescription;
    procedure TheFileSizeInTheHeaderFollows;
    procedure AHeaderNotReadToItsEndIsNeverSaved;
    procedure AProtectedFileIsNeverSaved;
    procedure AReaderOfTheTextLeavesThePicturesInTheFile;
    procedure AFileThatIsNoAsfFileHasNoTags;
    procedure AnAttributeWithAValueOfItsOwnStaysWhenItsFieldIsEdited;
    procedure OnlyTheZeroBasedTrackNumberGoesWithAnEditedTrackNumber;
    procedure AnEditedValueKeepsItsLanguage;
    procedure AnImpossibleZeroBasedTrackNumberIsNotShown;
    procedure APictureChangedOnlyInItsKindIsSaved;
    procedure ALargePictureInFrontOfASmallOneKeepsItsPlace;
    procedure AHeaderWithManyAttributesIsSavedWithoutDelay;
  end;

implementation

uses
  AudioTag, baseTag, tag_vorbis, file_wma, ALAsf, ALReaderWma, TestHelpers, TestWma;

const
  KIND_TEXT = 0;
  KIND_BYTES = 1;
  KIND_BOOL = 2;
  KIND_DWORD = 3;
  KIND_QWORD = 4;

function LE64At(const B: TBytes; AAt: Integer): Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 7 downto 0 do
    Result := (Result shl 8) or B[AAt + I];
end;

procedure Put64(var B: TBytes; AAt: Integer; AValue: Int64);
var
  I: Integer;
begin
  for I := 0 to 7 do
    B[AAt + I] := Byte(AValue shr (8 * I));
end;

procedure Put32(var B: TBytes; AAt: Integer; AValue: Cardinal);
var
  I: Integer;
begin
  for I := 0 to 3 do
    B[AAt + I] := Byte(AValue shr (8 * I));
end;

procedure Put16(var B: TBytes; AAt: Integer; AValue: Word);
begin
  B[AAt] := Byte(AValue);
  B[AAt + 1] := Byte(AValue shr 8);
end;

procedure Add(var ADest: TBytes; const ASrc: TBytes);
var
  N: Integer;
begin
  if Length(ASrc) = 0 then
    Exit;
  N := Length(ADest);
  SetLength(ADest, N + Length(ASrc));
  Move(ASrc[0], ADest[N], Length(ASrc));
end;

function FindBytes(const AHay, ANeedle: TBytes): Integer;
var
  I: Integer;
begin
  Result := -1;
  if (Length(ANeedle) = 0) or (Length(ANeedle) > Length(AHay)) then
    Exit;
  for I := 0 to Length(AHay) - Length(ANeedle) do
    if (AHay[I] = ANeedle[0]) and CompareMem(@AHay[I], @ANeedle[0], Length(ANeedle)) then
      Exit(I);
end;

// Where the object of this name begins in a header
function FindGuid(const B: TBytes; const AGuid: string): Integer;
var
  G: TAsfGuid;
  I: Integer;
begin
  G := AsfGuid(AGuid);
  Result := -1;
  for I := 30 to Length(B) - 16 do
    if CompareMem(@B[I], @G[0], 16) then
      Exit(I);
end;

function CountFilesIn(const ADir: string): Integer;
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

function SameBytes(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

function WmaU16(const S: string): TBytes;
var
  W: UnicodeString;
  I: Integer;
begin
  W := UTF8Decode(S);
  Result := nil;
  SetLength(Result, 2 * Length(W) + 2);
  for I := 1 to Length(W) do
    Put16(Result, 2 * (I - 1), Ord(W[I]));
  Put16(Result, 2 * Length(W), 0);
end;

function WmaDword(AValue: Cardinal): TBytes;
begin
  Result := nil;
  SetLength(Result, 4);
  Put32(Result, 0, AValue);
end;

function WmaObj(const AGuid: string; const ABody: TBytes): TBytes;
var
  G: TAsfGuid;
begin
  Result := nil;
  SetLength(Result, 24);
  G := AsfGuid(AGuid);
  Move(G[0], Result[0], 16);
  Put64(Result, 16, 24 + Length(ABody));
  Add(Result, ABody);
end;

function WmaCd(const ATitle, AAuthor, ACopyright, ADescription, ARating: string): TBytes;
var
  Body, T: TBytes;
  Texts: array[0..4] of string;
  I: Integer;
begin
  Texts[0] := ATitle;
  Texts[1] := AAuthor;
  Texts[2] := ACopyright;
  Texts[3] := ADescription;
  Texts[4] := ARating;
  Body := nil;
  SetLength(Body, 10);
  for I := 0 to 4 do
    if Texts[I] <> '' then
    begin
      T := WmaU16(Texts[I]);
      Put16(Body, 2 * I, Length(T));
      Add(Body, T);
    end;
  Result := WmaObj(ASF_GUID_CONTENT_DESCRIPTION, Body);
end;

function WmaExtItem(const AName: string; AKind: Word; const AValue: TBytes): TBytes;
var
  N, T: TBytes;
begin
  N := WmaU16(AName);
  Result := nil;
  SetLength(Result, 2);
  Put16(Result, 0, Length(N));
  Add(Result, N);
  T := nil;
  SetLength(T, 4);
  Put16(T, 0, AKind);
  Put16(T, 2, Length(AValue));
  Add(Result, T);
  Add(Result, AValue);
end;

function WmaLibItem(AStream: Word; const AName: string; AKind: Word; const AValue: TBytes; ALang: Word): TBytes;
var
  N: TBytes;
begin
  N := WmaU16(AName);
  Result := nil;
  SetLength(Result, 12);
  Put16(Result, 0, ALang);
  Put16(Result, 2, AStream);
  Put16(Result, 4, Length(N));
  Put16(Result, 6, AKind);
  Put32(Result, 8, Length(AValue));
  Add(Result, N);
  Add(Result, AValue);
end;

function WmaAttrs(const AGuid: string; const AItems: array of TBytes; ACount: Integer): TBytes;
var
  Body: TBytes;
  I: Integer;
begin
  Body := nil;
  SetLength(Body, 2);
  if ACount < 0 then
    ACount := Length(AItems);
  Put16(Body, 0, ACount);
  for I := 0 to High(AItems) do
    Add(Body, AItems[I]);
  Result := WmaObj(AGuid, Body);
end;

function WmaPicture(AKind: Byte; const AMime, ADescription: string; const AData: TBytes): TBytes;
begin
  Result := nil;
  SetLength(Result, 5);
  Result[0] := AKind;
  Put32(Result, 1, Length(AData));
  Add(Result, WmaU16(AMime));
  Add(Result, WmaU16(ADescription));
  Add(Result, AData);
end;

function WmaParts(const AItems: array of TBytes): TWmaParts;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, Length(AItems));
  for I := 0 to High(AItems) do
    Result[I] := AItems[I];
end;

function WmaTestPicture(ASeed, ASize: Integer): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, ASize);
  for I := 0 to ASize - 1 do
    Result[I] := Byte((I * 7 + ASeed * 13 + (I shr 8)) and $FF);
  // as a JPEG file begins
  Result[0] := $FF;
  Result[1] := $D8;
  Result[2] := $FF;
  Result[3] := $E0;
end;

function WmaRebuild(const AFile: TBytes; const ADrop: array of string; const ATop, AKids: TWmaParts): TBytes;
var
  HeaderSize, At, Size, Stop, KAt, KSize: Int64;
  Top, Kids, One, Head, Ext: TBytes;
  Count, I, FpAt: Integer;
  HadExt: Boolean;

  function Dropped(AAt: Int64): Boolean;
  var
    D: Integer;
    G: TAsfGuid;
  begin
    Result := False;
    for D := 0 to High(ADrop) do
    begin
      G := AsfGuid(ADrop[D]);
      if CompareMem(@AFile[AAt], @G[0], 16) then
        Exit(True);
    end;
  end;

  function Is_(AAt: Int64; const AGuid: string): Boolean;
  var
    G: TAsfGuid;
  begin
    G := AsfGuid(AGuid);
    Result := CompareMem(@AFile[AAt], @G[0], 16);
  end;

begin
  HeaderSize := LE64At(AFile, 16);
  Top := nil;
  Count := 0;
  FpAt := -1;
  HadExt := False;
  At := 30;
  while At < HeaderSize do
  begin
    Size := LE64At(AFile, At + 16);
    if not Dropped(At) then
    begin
      if Is_(At, ASF_GUID_HEADER_EXTENSION) then
      begin
        // what lies inside it, less what is dropped, plus the new objects
        HadExt := True;
        Kids := nil;
        KAt := At + 46;
        Stop := At + Size;
        while KAt < Stop do
        begin
          KSize := LE64At(AFile, KAt + 16);
          if not Dropped(KAt) then
            Add(Kids, Copy(AFile, KAt, KSize));
          KAt := KAt + KSize;
        end;
        for I := 0 to High(AKids) do
          Add(Kids, AKids[I]);
        Ext := Copy(AFile, At, 46);
        Put64(Ext, 16, 46 + Length(Kids));
        Put32(Ext, 42, Length(Kids));
        Add(Ext, Kids);
        Add(Top, Ext);
      end
      else
      begin
        if Is_(At, ASF_GUID_FILE_PROPERTIES) then
          FpAt := Length(Top);
        Add(Top, Copy(AFile, At, Size));
      end;
      Inc(Count);
    end;
    At := At + Size;
  end;
  for I := 0 to High(ATop) do
  begin
    Add(Top, ATop[I]);
    Inc(Count);
  end;
  if (not HadExt) and (Length(AKids) > 0) then
    raise Exception.Create('WmaRebuild: no header extension to put objects into');
  Head := Copy(AFile, 0, 30);
  Put64(Head, 16, 30 + Length(Top));
  Put32(Head, 24, Count);
  Add(Head, Top);
  Result := Head;
  One := Copy(AFile, HeaderSize, Length(AFile) - HeaderSize);
  Add(Result, One);
  if FpAt >= 0 then
    Put64(Result, 30 + FpAt + 40, Length(Result));
end;

function WmaTaggedFile: TBytes;
var
  Q: TBytes;
begin
  Q := nil;
  SetLength(Q, 8);
  Put64(Q, 0, 1234567890123);
  Result := WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([
      WmaCd('A title', 'An artist', '(c) someone', 'A comment', 'A rating'),
      WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
        WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album')),
        WmaExtItem('WM/AlbumArtist', KIND_TEXT, WmaU16('The band')),
        WmaExtItem('WM/Genre', KIND_TEXT, WmaU16('Jazz')),
        WmaExtItem('IsVBR', KIND_BOOL, WmaDword(1)),
        WmaExtItem('WM/Genre', KIND_TEXT, WmaU16('Blues')),
        WmaExtItem('WM/TrackNumber', KIND_DWORD, WmaDword(3)),
        WmaExtItem('WM/Year', KIND_TEXT, WmaU16('1999')),
        WmaExtItem('WM/EncodingTime', KIND_QWORD, Q),
        WmaExtItem('WM/MCDI', KIND_BYTES, WmaTestPicture(5, 40)),
        WmaExtItem('replaygain_track_gain', KIND_TEXT, WmaU16('-6.50 dB')),
        WmaExtItem('WM/Picture', KIND_BYTES, WmaPicture(3, 'image/jpeg', 'Front', WmaTestPicture(1, 300))),
        WmaExtItem('Custom', KIND_TEXT, WmaU16('Its own value'))])]),
    WmaParts([
      WmaAttrs(ASF_GUID_METADATA_LIBRARY, [
        WmaLibItem(1, 'WM/Lyrics', KIND_TEXT, WmaU16('Words of the stream')),
        WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Words')),
        WmaLibItem(0, 'WM/Picture', KIND_BYTES, WmaPicture(4, 'image/jpeg', '', WmaTestPicture(2, 70000)))])]));
end;

{ TTestWmaTags }

procedure TTestWmaTags.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestWmaTags.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestWmaTags.Put(const AName: string; const ABytes: TBytes): string;
begin
  Result := FDir + AName;
  WriteFileBytes(Result, ABytes);
end;

function TTestWmaTags.SetValues(const AFile, AField: string; const AValues: array of string): string;
var
  R: TTagReader;
  I: Integer;
  Fr: TVorbisFrame;
begin
  R := GetFileTagsObject(AFile);
  try
    if R.LoadFailed then
      Exit('not loaded');
    for I := R.Tags.Count - 1 downto 0 do
      if SameText(R.Tags.Frames[I].ID, AField) then
        R.Tags.Remove(R.Tags.Frames[I]);
    for I := 0 to High(AValues) do
    begin
      Fr := TVorbisFrame.Create(AField);
      Fr.AsString := AValues[I];
      R.Tags.Add(Fr);
    end;
    if R.UpdateFile then
      Result := ''
    else
      Result := 'not saved: ' + R.LastUpdateError;
  finally
    R.Free;
  end;
end;

function TTestWmaTags.SetField(const AFile, AField, AValue: string): string;
begin
  if AValue = '' then
    Result := SetValues(AFile, AField, [])
  else
    Result := SetValues(AFile, AField, [AValue]);
end;

function TTestWmaTags.Field(const AFile, AField: string): string;
var
  R: TTagReader;
  I: Integer;
begin
  Result := '';
  R := GetFileTagsObject(AFile);
  try
    if R.LoadFailed then
      Exit('not loaded');
    for I := 0 to R.Tags.Count - 1 do
      if SameText(R.Tags.Frames[I].ID, AField) then
      begin
        if Result <> '' then
          Result := Result + '|';
        Result := Result + R.Tags.Frames[I].AsString;
      end;
  finally
    R.Free;
  end;
end;

function TTestWmaTags.Complete(const AFile: string): Boolean;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    Result := (not R.LoadFailed) and (R is TWmaTagReader) and TWmaTagReader(R).TagComplete;
  finally
    R.Free;
  end;
end;

function TTestWmaTags.Has(const AFile: string; const ABytes: TBytes): Boolean;
begin
  Result := FindBytes(ReadFileBytes(AFile), ABytes) >= 0;
end;

function TTestWmaTags.BehindHeader(const AFile: TBytes): TBytes;
var
  H: Int64;
begin
  H := LE64At(AFile, 16);
  Result := Copy(AFile, H, Length(AFile) - H);
end;

procedure TTestWmaTags.CheckSound(const AFile: string);
var
  R: TWmaReader;
  Buf, All: TBytes;
  Got: Integer;
begin
  All := nil;
  Buf := nil;
  SetLength(Buf, 8192);
  R := TWmaReader.Create(AFile);
  try
    AssertEquals('The length of the sound', Int64(WmaFixtureDFrames), R.TotalFrames);
    repeat
      Got := R.ReadData(@Buf[0], Length(Buf));
      if Got > 0 then
        Add(All, Copy(Buf, 0, Got));
    until Got <= 0;
    AssertEquals(WmaFixtureDFrames * 4, Length(All));
    AssertTrue('Every sample as before', WmaHashOf(All) = WmaFixtureDHash);
    AssertEquals(0, R.DamagedFrames);
  finally
    R.Free;
  end;
end;

procedure TTestWmaTags.TheNamesOfTheFields;
begin
  AssertEquals('ALBUM', WmaFieldName('WM/AlbumTitle'));
  AssertEquals('ALBUM', WmaFieldName('wm/albumtitle'));
  AssertEquals('ALBUMARTIST', WmaFieldName('WM/AlbumArtist'));
  AssertEquals('DATE', WmaFieldName('WM/Year'));
  AssertEquals('TRACKNUMBER', WmaFieldName('WM/TrackNumber'));
  AssertEquals('DISCNUMBER', WmaFieldName('WM/PartOfSet'));
  AssertEquals('GENRE', WmaFieldName('WM/Genre'));
  AssertEquals('COMPOSER', WmaFieldName('WM/Composer'));
  AssertEquals('LYRICS', WmaFieldName('WM/Lyrics'));
  AssertEquals('GROUPING', WmaFieldName('WM/ContentGroupDescription'));
  AssertEquals('An attribute without a field keeps its name', 'WM/PUBLISHER', WmaFieldName('WM/Publisher'));
  AssertEquals('REPLAYGAIN_TRACK_GAIN', WmaFieldName('replaygain_track_gain'));
  AssertEquals('WM/AlbumTitle', WmaAttributeName('ALBUM'));
  AssertEquals('WM/AlbumArtist', WmaAttributeName('AlbumArtist'));
  AssertEquals('WM/Year', WmaAttributeName('DATE'));
  AssertEquals('WM/TrackNumber', WmaAttributeName('TRACKNUMBER'));
  AssertEquals('WM/PartOfSet', WmaAttributeName('DISCNUMBER'));
  AssertEquals('In small letters, as other programs write them', 'replaygain_album_peak',
    WmaAttributeName('REPLAYGAIN_ALBUM_PEAK'));
  AssertEquals('WORK', WmaAttributeName('WORK'));
end;

procedure TTestWmaTags.AFileWithoutTagsGetsThem;
var
  F: string;
  Plain, After: TBytes;
  R: TTagReader;
begin
  // the file as Windows' encoder wrote it, without the two attributes it adds
  Plain := WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT], nil, nil);
  F := Put('a.wma', Plain);
  R := GetFileTagsObject(F);
  try
    AssertTrue('Its own reader', R is TWmaTagReader);
    AssertFalse(R.LoadFailed);
    AssertEquals('No field', 0, R.Tags.Count);
    AssertEquals(44100, R.MediaProperty.Sampling);
    AssertEquals(16, R.MediaProperty.BitDepth);
    AssertEquals(2, R.MediaProperty.Channels);
    AssertEquals('A tenth of a second', Int64(100), R.Duration);
  finally
    R.Free;
  end;

  AssertEquals('Saved', '', SetField(F, 'TITLE', 'A title for a file that had none: äöü €'));
  AssertEquals('', SetField(F, 'ARTIST', 'The artist'));
  AssertEquals('', SetField(F, 'ALBUM', 'The album'));
  AssertEquals('', SetField(F, 'ALBUMARTIST', 'The band'));
  AssertEquals('', SetField(F, 'TRACKNUMBER', '7'));
  AssertEquals('', SetField(F, 'REPLAYGAIN_TRACK_GAIN', '-1.00 dB'));
  AssertEquals('', SetField(F, 'WORK', 'Suite'));
  AssertEquals('', SetField(F, 'COMMENT', 'A comment'));
  AssertEquals('A title for a file that had none: äöü €', Field(F, 'TITLE'));
  AssertEquals('The artist', Field(F, 'ARTIST'));
  AssertEquals('The album', Field(F, 'ALBUM'));
  AssertEquals('The band', Field(F, 'ALBUMARTIST'));
  AssertEquals('7', Field(F, 'TRACKNUMBER'));
  AssertEquals('-1.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('Suite', Field(F, 'WORK'));
  AssertEquals('A comment', Field(F, 'COMMENT'));
  After := ReadFileBytes(F);
  AssertTrue('Everything behind the header is the file as it was',
    SameBytes(BehindHeader(Plain), BehindHeader(After)));
  { the names and places other programs know }
  AssertTrue('title and artist in the content description', FindBytes(After,
    WmaCd('A title for a file that had none: äöü €', 'The artist', '', 'A comment', '')) > 0);
  AssertTrue(Has(F, WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))));
  AssertTrue(Has(F, WmaExtItem('WM/AlbumArtist', KIND_TEXT, WmaU16('The band'))));
  AssertTrue(Has(F, WmaExtItem('WM/TrackNumber', KIND_TEXT, WmaU16('7'))));
  AssertTrue(Has(F, WmaExtItem('replaygain_track_gain', KIND_TEXT, WmaU16('-1.00 dB'))));
  AssertTrue(Has(F, WmaExtItem('WORK', KIND_TEXT, WmaU16('Suite'))));
  AssertEquals('The header says how long it is', Int64(Length(After) - Length(BehindHeader(Plain))),
    LE64At(After, 16));
  AssertEquals('No file of the save is left', 1, CountFilesIn(FDir));
  CheckSound(F);
end;

procedure TTestWmaTags.EveryKindOfTagIsRead;
var
  F: string;
  R: TTagReader;
  Pic: TBytes;
begin
  F := Put('a.wma', WmaTaggedFile);
  AssertTrue('Read to its end', Complete(F));
  AssertEquals('A title', Field(F, 'TITLE'));
  AssertEquals('An artist', Field(F, 'ARTIST'));
  AssertEquals('(c) someone', Field(F, 'COPYRIGHT'));
  AssertEquals('A comment', Field(F, 'COMMENT'));
  AssertEquals('The album', Field(F, 'ALBUM'));
  AssertEquals('The band', Field(F, 'ALBUMARTIST'));
  AssertEquals('Two attributes of one name are two values', 'Jazz|Blues', Field(F, 'GENRE'));
  AssertEquals('A number under a known name is a field', '3', Field(F, 'TRACKNUMBER'));
  AssertEquals('1999', Field(F, 'DATE'));
  AssertEquals('-6.50 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('Its own value', Field(F, 'CUSTOM'));
  AssertEquals('The text of the file, not that of one stream', 'Words', Field(F, 'LYRICS'));
  AssertEquals('A switch is no field', '', Field(F, 'ISVBR'));
  AssertEquals('A number under another name is no field', '', Field(F, 'WM/ENCODINGTIME'));
  AssertEquals('Bytes are no field', '', Field(F, 'WM/MCDI'));
  R := GetFileTagsObject(F);
  try
    AssertEquals('Both pictures', 2, R.Tags.ImageCount);
    AssertEquals(3, R.Tags.Images[0].PictureType);
    AssertEquals('image/jpeg', R.Tags.Images[0].MIMEType);
    AssertEquals('Front', R.Tags.Images[0].Description);
    AssertEquals(Int64(300), R.Tags.Images[0].Image.Size);
    AssertEquals(4, R.Tags.Images[1].PictureType);
    AssertEquals(Int64(70000), R.Tags.Images[1].Image.Size);
    Pic := nil;
    SetLength(Pic, 70000);
    R.Tags.Images[1].Image.Position := 0;
    R.Tags.Images[1].Image.ReadBuffer(Pic[0], 70000);
    AssertTrue('The picture byte for byte', SameBytes(Pic, WmaTestPicture(2, 70000)));
  finally
    R.Free;
  end;
  CheckSound(F);
end;

procedure TTestWmaTags.ASaveWithoutAChangeLeavesTheFileAsItWas;
var
  F: string;
  Before: TBytes;
  R: TTagReader;
begin
  Before := WmaTaggedFile;
  F := Put('a.wma', Before);
  R := GetFileTagsObject(F);
  try
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('Nothing edited: the file byte for byte', SameBytes(Before, ReadFileBytes(F)));
  // a field set to the value it has is no change either
  AssertEquals('', SetField(F, 'ALBUM', 'The album'));
  AssertTrue(SameBytes(Before, ReadFileBytes(F)));
  // and the file of Windows' encoder as it came
  Before := WmaFixtureD;
  F := Put('b.wma', Before);
  R := GetFileTagsObject(F);
  try
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(SameBytes(Before, ReadFileBytes(F)));
end;

procedure TTestWmaTags.ASaveKeepsEveryAttributeThatWasNotEdited;
var
  F: string;
  Before, After, Q: TBytes;
begin
  Before := WmaTaggedFile;
  F := Put('a.wma', Before);
  AssertEquals('Saved', '', SetField(F, 'ALBUM', 'Another album'));
  After := ReadFileBytes(F);
  AssertEquals('Another album', Field(F, 'ALBUM'));
  AssertTrue('The sound and what follows it', SameBytes(BehindHeader(Before), BehindHeader(After)));
  // the edited attribute under its name, the others as their bytes
  AssertTrue(Has(F, WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('Another album'))));
  AssertFalse(Has(F, WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))));
  AssertTrue('The content description with its rating', Has(F,
    WmaCd('A title', 'An artist', '(c) someone', 'A comment', 'A rating')));
  AssertTrue(Has(F, WmaExtItem('WM/AlbumArtist', KIND_TEXT, WmaU16('The band'))));
  AssertTrue('A switch', Has(F, WmaExtItem('IsVBR', KIND_BOOL, WmaDword(1))));
  AssertTrue('A number stays a number', Has(F, WmaExtItem('WM/TrackNumber', KIND_DWORD, WmaDword(3))));
  Q := nil;
  SetLength(Q, 8);
  Put64(Q, 0, 1234567890123);
  AssertTrue(Has(F, WmaExtItem('WM/EncodingTime', KIND_QWORD, Q)));
  AssertTrue('Bytes', Has(F, WmaExtItem('WM/MCDI', KIND_BYTES, WmaTestPicture(5, 40))));
  AssertTrue(Has(F, WmaExtItem('replaygain_track_gain', KIND_TEXT, WmaU16('-6.50 dB'))));
  AssertTrue(Has(F, WmaExtItem('WM/Picture', KIND_BYTES, WmaPicture(3, 'image/jpeg', 'Front',
    WmaTestPicture(1, 300)))));
  AssertTrue('The attribute of one stream', Has(F, WmaLibItem(1, 'WM/Lyrics', KIND_TEXT,
    WmaU16('Words of the stream'))));
  AssertTrue(Has(F, WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Words'))));
  AssertTrue('The large picture', Has(F, WmaLibItem(0, 'WM/Picture', KIND_BYTES,
    WmaPicture(4, 'image/jpeg', '', WmaTestPicture(2, 70000)))));
  // only the one attribute changed its length
  AssertEquals(Length(Before) + 2 * (Length('Another album') - Length('The album')), Length(After));
  AssertEquals('Jazz|Blues', Field(F, 'GENRE'));
  AssertEquals('3', Field(F, 'TRACKNUMBER'));
  // a text of the content description: the other four as their bytes
  AssertEquals('', SetField(F, 'TITLE', 'Another title'));
  AssertTrue(Has(F, WmaCd('Another title', 'An artist', '(c) someone', 'A comment', 'A rating')));
  AssertTrue(Has(F, WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('Another album'))));
  // a number that is edited becomes text
  AssertEquals('', SetField(F, 'TRACKNUMBER', '4/12'));
  AssertEquals('4/12', Field(F, 'TRACKNUMBER'));
  AssertTrue(Has(F, WmaExtItem('WM/TrackNumber', KIND_TEXT, WmaU16('4/12'))));
  AssertTrue(Complete(F));
  CheckSound(F);
end;

procedure TTestWmaTags.TakingTheTagsOutAgainGivesTheFileBack;
var
  F: string;
  Plain: TBytes;
  R: TTagReader;
  Pic: TImageElement;
  P: TBytes;
begin
  Plain := WmaFixtureD;
  F := Put('a.wma', Plain);
  R := GetFileTagsObject(F);
  try
    R.Tags.SetFrameValue('TITLE', 'A title', TVorbisFrame);
    R.Tags.SetFrameValue('ALBUM', 'An album', TVorbisFrame);
    Pic := TImageElement.Create;
    Pic.MIMEType := 'image/jpeg';
    Pic.PictureType := 3;
    P := WmaTestPicture(3, 90000);
    Pic.Image.WriteBuffer(P[0], Length(P));
    Pic.Image.Position := 0;
    R.Tags.AddImage(Pic);
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(Length(ReadFileBytes(F)) > Length(Plain) + 90000);
  R := GetFileTagsObject(F);
  try
    AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals(1, R.Tags.ImageCount);
    R.Tags.ClearImages;
    R.Tags.Remove(R.Tags.FramesByID['TITLE']);
    R.Tags.Remove(R.Tags.FramesByID['ALBUM']);
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('No object of the tags is left behind: the file as it came', SameBytes(Plain, ReadFileBytes(F)));
end;

procedure TTestWmaTags.SeveralValuesAndFieldsRemoved;
var
  F: string;
begin
  F := Put('a.wma', WmaTaggedFile);
  // several values: an attribute each
  AssertEquals('', SetValues(F, 'COMPOSER', ['One', 'Two', 'Three']));
  AssertEquals('One|Two|Three', Field(F, 'COMPOSER'));
  AssertTrue(Has(F, WmaExtItem('WM/Composer', KIND_TEXT, WmaU16('Two'))));
  // ... but the content description holds one text a field
  AssertEquals('', SetValues(F, 'ARTIST', ['First', 'Second']));
  AssertEquals('First; Second', Field(F, 'ARTIST'));
  // one of two values taken away
  AssertEquals('', SetValues(F, 'GENRE', ['Blues']));
  AssertEquals('Blues', Field(F, 'GENRE'));
  AssertFalse(Has(F, WmaExtItem('WM/Genre', KIND_TEXT, WmaU16('Jazz'))));
  // fields removed
  AssertEquals('', SetField(F, 'GENRE', ''));
  AssertEquals('', SetField(F, 'COMMENT', ''));
  AssertEquals('', SetField(F, 'LYRICS', ''));
  AssertEquals('', SetField(F, 'REPLAYGAIN_TRACK_GAIN', ''));
  AssertEquals('', Field(F, 'GENRE'));
  AssertEquals('', Field(F, 'COMMENT'));
  AssertEquals('', Field(F, 'LYRICS'));
  AssertEquals('', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertTrue('The other texts of the content description stay', Has(F,
    WmaCd('A title', 'First; Second', '(c) someone', '', 'A rating')));
  AssertTrue('The text of the one stream stays', Has(F, WmaLibItem(1, 'WM/Lyrics', KIND_TEXT,
    WmaU16('Words of the stream'))));
  AssertFalse(Has(F, WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Words'))));
  AssertEquals('The album', Field(F, 'ALBUM'));
  AssertTrue(Complete(F));
  CheckSound(F);
end;

procedure TTestWmaTags.TheCoverIsReadReplacedAndRemoved;
var
  F: string;
  R: TTagReader;
  Pic: TImageElement;
  P, Got: TBytes;
begin
  F := Put('a.wma', WmaTaggedFile);
  // replaced: the new picture where the first one stood, both old ones gone
  R := GetFileTagsObject(F);
  try
    AssertEquals(2, R.Tags.ImageCount);
    R.Tags.ClearImages;
    Pic := TImageElement.Create;
    Pic.MIMEType := 'image/png';
    Pic.PictureType := 3;
    Pic.Description := 'New';
    P := WmaTestPicture(9, 500);
    Pic.Image.WriteBuffer(P[0], Length(P));
    Pic.Image.Position := 0;
    R.Tags.AddImage(Pic);
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(Has(F, WmaExtItem('WM/Picture', KIND_BYTES, WmaPicture(3, 'image/png', 'New', P))));
  AssertFalse('The old pictures are gone', FindBytes(ReadFileBytes(F), WmaTestPicture(2, 70000)) >= 0);
  AssertFalse(FindBytes(ReadFileBytes(F), WmaTestPicture(1, 300)) >= 0);
  R := GetFileTagsObject(F);
  try
    AssertEquals(1, R.Tags.ImageCount);
    AssertEquals('image/png', R.Tags.Images[0].MIMEType);
    AssertEquals('New', R.Tags.Images[0].Description);
    Got := nil;
    SetLength(Got, R.Tags.Images[0].Image.Size);
    R.Tags.Images[0].Image.Position := 0;
    R.Tags.Images[0].Image.ReadBuffer(Got[0], Length(Got));
    AssertTrue(SameBytes(P, Got));
    AssertEquals('The fields stay', 'The album', R.Tags.GetFrameValue('ALBUM'));
    // removed
    R.Tags.ClearImages;
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  R := GetFileTagsObject(F);
  try
    AssertEquals(0, R.Tags.ImageCount);
    AssertEquals('The album', R.Tags.GetFrameValue('ALBUM'));
  finally
    R.Free;
  end;
  AssertFalse(FindBytes(ReadFileBytes(F), WmaU16('WM/Picture')) >= 0);
  AssertTrue('The text of the one stream stays', Has(F, WmaLibItem(1, 'WM/Lyrics', KIND_TEXT,
    WmaU16('Words of the stream'))));
  // a picture that is no picture attribute as it must be is kept, not shown
  F := Put('b.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/Picture', KIND_BYTES, WmaTestPicture(4, 30)),
      WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))])]), nil));
  R := GetFileTagsObject(F);
  try
    AssertEquals(0, R.Tags.ImageCount);
  finally
    R.Free;
  end;
  AssertEquals('', SetField(F, 'ALBUM', 'Another'));
  AssertTrue(Has(F, WmaExtItem('WM/Picture', KIND_BYTES, WmaTestPicture(4, 30))));
  CheckSound(F);
end;

procedure TTestWmaTags.ALargePictureGoesIntoTheLibrary;
var
  F: string;
  R: TTagReader;
  Pic: TImageElement;
  P: TBytes;
  K: Integer;
begin
  // into a file with a header extension, and into one without
  for K := 0 to 1 do
  begin
    if K = 0 then
      F := Put('a.wma', WmaFixtureD)
    else
      F := Put('b.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_HEADER_EXTENSION], nil, nil));
    R := GetFileTagsObject(F);
    try
      AssertFalse(R.LoadFailed);
      Pic := TImageElement.Create;
      Pic.MIMEType := 'image/jpeg';
      Pic.PictureType := 3;
      P := WmaTestPicture(6, 200000);
      Pic.Image.WriteBuffer(P[0], Length(P));
      Pic.Image.Position := 0;
      R.Tags.AddImage(Pic);
      AssertTrue(Format('case %d: saved', [K]), R.UpdateFile);
    finally
      R.Free;
    end;
    AssertTrue('Larger than an attribute of the extended content description may be: in the library',
      Has(F, WmaAttrs(ASF_GUID_METADATA_LIBRARY, [WmaLibItem(0, 'WM/Picture', KIND_BYTES,
        WmaPicture(3, 'image/jpeg', '', P))])));
    R := GetFileTagsObject(F);
    try
      AssertEquals(1, R.Tags.ImageCount);
      AssertEquals(Int64(200000), R.Tags.Images[0].Image.Size);
    finally
      R.Free;
    end;
    AssertTrue(Complete(F));
    CheckSound(F);
  end;
end;

procedure TTestWmaTags.ALongTextGoesIntoTheLibrary;
var
  F, Long: string;
  Before: TBytes;
begin
  Long := StringOfChar('w', 40000);
  F := Put('a.wma', WmaTaggedFile);
  AssertEquals('', SetField(F, 'LYRICS', Long));
  AssertEquals(Long, Field(F, 'LYRICS'));
  AssertTrue(Has(F, WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16(Long))));
  // a new field of that length
  AssertEquals('', SetField(F, 'NOTES', Long + 'x'));
  AssertEquals(Long + 'x', Field(F, 'NOTES'));
  AssertTrue(Has(F, WmaLibItem(0, 'NOTES', KIND_TEXT, WmaU16(Long + 'x'))));
  // the content description has no room for it: nothing is saved
  Before := ReadFileBytes(F);
  AssertTrue('Not saved', SetField(F, 'COMMENT', Long) <> '');
  AssertTrue('The file as it was', SameBytes(Before, ReadFileBytes(F)));
  AssertEquals('A comment', Field(F, 'COMMENT'));
  CheckSound(F);
end;

procedure TTestWmaTags.TheTrackNumberCountedFromZero;
var
  F: string;
begin
  // alone, it is the track number
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/Track', KIND_DWORD, WmaDword(4))])]), nil));
  AssertEquals('Counted from zero', '5', Field(F, 'TRACKNUMBER'));
  // an edit of another field leaves it
  AssertEquals('', SetField(F, 'ALBUM', 'An album'));
  AssertTrue(Has(F, WmaExtItem('WM/Track', KIND_DWORD, WmaDword(4))));
  AssertEquals('5', Field(F, 'TRACKNUMBER'));
  // edited: the usual attribute, the other one gone
  AssertEquals('', SetField(F, 'TRACKNUMBER', '6'));
  AssertEquals('6', Field(F, 'TRACKNUMBER'));
  AssertTrue(Has(F, WmaExtItem('WM/TrackNumber', KIND_TEXT, WmaU16('6'))));
  AssertFalse(FindBytes(ReadFileBytes(F), WmaU16('WM/Track')) >= 0);

  // beside the usual one it is not shown, and goes when the number is edited
  F := Put('b.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/Track', KIND_TEXT, WmaU16('2')),
      WmaExtItem('WM/TrackNumber', KIND_TEXT, WmaU16('3'))])]), nil));
  AssertEquals('3', Field(F, 'TRACKNUMBER'));
  AssertEquals('', SetField(F, 'ALBUM', 'An album'));
  AssertTrue(Has(F, WmaExtItem('WM/Track', KIND_TEXT, WmaU16('2'))));
  AssertEquals('', SetField(F, 'TRACKNUMBER', '9'));
  AssertEquals('9', Field(F, 'TRACKNUMBER'));
  AssertFalse('No second number that says something else', Has(F, WmaExtItem('WM/Track', KIND_TEXT, WmaU16('2'))));
  CheckSound(F);
end;

procedure TTestWmaTags.AnAttributeThatNamesATextOfTheContentDescription;
var
  F: string;
begin
  // beside the content description: not shown, kept, and gone when the field is edited
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaCd('A title', 'An artist', '', '', ''),
      WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
        WmaExtItem('title', KIND_TEXT, WmaU16('A title')),
        WmaExtItem('Author', KIND_TEXT, WmaU16('An artist')),
        WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))])]), nil));
  AssertEquals('Once', 'A title', Field(F, 'TITLE'));
  AssertEquals('An artist', Field(F, 'ARTIST'));
  AssertEquals('No field of its own', '', Field(F, 'AUTHOR'));
  AssertEquals('', SetField(F, 'ALBUM', 'Another album'));
  AssertTrue(Has(F, WmaExtItem('title', KIND_TEXT, WmaU16('A title'))));
  AssertEquals('', SetField(F, 'TITLE', 'Another title'));
  AssertEquals('Another title', Field(F, 'TITLE'));
  AssertFalse('Nothing left that still says the old title', FindBytes(ReadFileBytes(F), WmaU16('A title')) >= 0);
  AssertTrue('The author was not edited', Has(F, WmaExtItem('Author', KIND_TEXT, WmaU16('An artist'))));

  // without a content description it is the field
  F := Put('b.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('Title', KIND_TEXT, WmaU16('Only here'))])]), nil));
  AssertEquals('Only here', Field(F, 'TITLE'));
  AssertEquals('', SetField(F, 'ALBUM', 'An album'));
  AssertEquals('Only here', Field(F, 'TITLE'));
  AssertTrue(Has(F, WmaExtItem('Title', KIND_TEXT, WmaU16('Only here'))));
  AssertEquals('', SetField(F, 'TITLE', 'Now there'));
  AssertEquals('Now there', Field(F, 'TITLE'));
  AssertTrue('In the content description', Has(F, WmaCd('Now there', '', '', '', '')));
  AssertFalse(FindBytes(ReadFileBytes(F), WmaU16('Only here')) >= 0);
  AssertEquals('', SetField(F, 'TITLE', ''));
  AssertEquals('', Field(F, 'TITLE'));
  CheckSound(F);
end;

procedure TTestWmaTags.TheFileSizeInTheHeaderFollows;
var
  F: string;
  B: TBytes;
  At: Integer;
begin
  B := WmaFixtureD;
  F := Put('a.wma', B);
  At := FindGuid(B, ASF_GUID_FILE_PROPERTIES);
  AssertTrue(At > 0);
  AssertEquals('The file names its own size', Int64(Length(B)), LE64At(B, At + 40));
  AssertEquals('', SetField(F, 'ALBUM', 'An album of some length'));
  B := ReadFileBytes(F);
  AssertEquals('... and the new one after a save', Int64(Length(B)), LE64At(B, At + 40));

  // a file that names another size keeps what it says
  B := WmaFixtureD;
  Put64(B, At + 40, 0);
  F := Put('b.wma', B);
  AssertEquals('', SetField(F, 'ALBUM', 'An album'));
  B := ReadFileBytes(F);
  AssertEquals(Int64(0), LE64At(B, At + 40));
  CheckSound(F);
end;

procedure TTestWmaTags.CheckNeverSaved(const AName: string; const AFile: TBytes; const AShows, AValue: string);
var
  F, Said: string;
  R: TTagReader;
begin
  F := Put('n.wma', AFile);
  R := GetFileTagsObject(F);
  try
    AssertFalse(AName + ': the file is read', R.LoadFailed);
    AssertFalse(AName + ': not read to its end', TWmaTagReader(R).TagComplete);
    AssertEquals(AName + ': what could be read is shown', AValue, R.Tags.GetFrameValue(AShows));
  finally
    R.Free;
  end;
  Said := SetField(F, 'ALBUM', 'Something else');
  AssertTrue(AName + ': not saved', Pos('not saved', Said) = 1);
  AssertTrue(AName + ': the file as it was', SameBytes(AFile, ReadFileBytes(F)));
  AssertEquals(AName + ': no file of the save is left', 1, CountFilesIn(FDir));
end;

procedure TTestWmaTags.AHeaderNotReadToItsEndIsNeverSaved;
var
  Good, B, Ecd, Lib: TBytes;
  At: Integer;
  F: string;
  R: TTagReader;
begin
  Ecd := WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
    WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album')),
    WmaExtItem('WM/Genre', KIND_TEXT, WmaU16('Jazz'))]);
  Good := WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaCd('A title', '', '', '', ''), Ecd]), nil);
  AssertTrue('The file in order is read to its end', Complete(Put('good.wma', Good)));
  AssertEquals('', SetField(FDir + 'good.wma', 'ALBUM', 'Something else'));
  DeleteFile(FDir + 'good.wma');

  // more attributes said than there are
  CheckNeverSaved('too few attributes', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))], 2)]), nil), 'ALBUM', 'The album');
  // fewer said: bytes behind the last one
  CheckNeverSaved('bytes behind the last attribute', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album')),
      WmaExtItem('WM/Genre', KIND_TEXT, WmaU16('Jazz'))], 1)]), nil), 'ALBUM', 'The album');
  // a value that says it is longer than its object
  B := Copy(Good);
  At := FindBytes(B, WmaExtItem('WM/Genre', KIND_TEXT, WmaU16('Jazz')));
  AssertTrue(At > 0);
  Put16(B, At + 2 + Length(WmaU16('WM/Genre')) + 2, 4000);
  CheckNeverSaved('a value beyond its object', B, 'ALBUM', 'The album');
  // two objects of one kind
  CheckNeverSaved('two extended content descriptions', WmaRebuild(Good, [], WmaParts([Ecd]), nil),
    'TITLE', 'A title');
  CheckNeverSaved('two content descriptions', WmaRebuild(Good, [],
    WmaParts([WmaCd('Another', '', '', '', '')]), nil), 'ALBUM', 'The album');
  // the texts of the content description do not fill their object
  B := Copy(Good);
  At := FindBytes(B, WmaCd('A title', '', '', '', ''));
  AssertTrue(At > 0);
  Put16(B, At + 24, 4);
  CheckNeverSaved('a content description that does not add up', B, 'ALBUM', 'The album');
  // the library in the header itself, and a description inside the extension
  Lib := WmaAttrs(ASF_GUID_METADATA_LIBRARY, [WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Words'))]);
  CheckNeverSaved('a library outside the extension', WmaRebuild(Good, [], WmaParts([Lib]), nil),
    'ALBUM', 'The album');
  CheckNeverSaved('a description inside the extension', WmaRebuild(Good, [], nil, WmaParts([Ecd])),
    'TITLE', 'A title');
  CheckNeverSaved('two libraries', WmaRebuild(Good, [], nil, WmaParts([Lib, Lib])), 'ALBUM', 'The album');
  // the header says one object more than it has
  B := Copy(Good);
  Put32(B, 24, Cardinal(LE64At(B, 24) and $FFFF) + 1);
  CheckNeverSaved('an object count that is wrong', B, 'ALBUM', 'The album');
  // the extension says another size for what lies inside it
  B := Copy(Good);
  At := FindGuid(B, ASF_GUID_HEADER_EXTENSION);
  AssertTrue(At > 0);
  Put32(B, At + 42, Cardinal(LE64At(B, At + 16) - 46 - 2));
  F := Put('n.wma', B);
  R := GetFileTagsObject(F);
  try
    AssertTrue('An extension that does not add up: no file that is read at all', R.LoadFailed);
    AssertFalse(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(SameBytes(B, ReadFileBytes(F)));
  // a header above the limit is read and never saved
  WmaTagMaxBytes := 100;
  try
    CheckNeverSaved('a header above the limit', Good, 'ALBUM', 'The album');
  finally
    WmaTagMaxBytes := 64 * 1024 * 1024;
  end;
end;

procedure TTestWmaTags.AProtectedFileIsNeverSaved;
var
  F: string;
  B: TBytes;
  R: TTagReader;
begin
  B := WmaRebuild(WmaTaggedFile, [], WmaParts([WmaObj(ASF_GUID_ENCRYPTION, WmaTestPicture(1, 40))]), nil);
  F := Put('a.wma', B);
  R := GetFileTagsObject(F);
  try
    AssertFalse('Its tags are read', R.LoadFailed);
    AssertEquals('The album', R.Tags.GetFrameValue('ALBUM'));
  finally
    R.Free;
  end;
  AssertTrue('Not saved', Pos('not saved', SetField(F, 'ALBUM', 'Another')) = 1);
  AssertTrue(SameBytes(B, ReadFileBytes(F)));
end;

procedure TTestWmaTags.AReaderOfTheTextLeavesThePicturesInTheFile;
var
  F: string;
  B: TBytes;
  R: TTagReader;
begin
  B := WmaTaggedFile;
  F := Put('a.wma', B);
  R := GetFileTagsObject(F, True);
  try
    AssertFalse(R.LoadFailed);
    AssertEquals('The album', R.Tags.GetFrameValue('ALBUM'));
    AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals('Words', R.Tags.GetFrameValue('LYRICS'));
    AssertEquals('-6.50 dB', R.Tags.GetFrameValue('REPLAYGAIN_TRACK_GAIN'));
    AssertEquals('No picture is loaded', 0, R.Tags.ImageCount);
    R.Tags.SetFrameValue('ALBUM', 'Another', TVorbisFrame);
    AssertFalse('Such a reader does not save', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(SameBytes(B, ReadFileBytes(F)));
end;

procedure TTestWmaTags.AFileThatIsNoAsfFileHasNoTags;
var
  F: string;
  B: TBytes;
  R: TTagReader;
begin
  B := WmaTestPicture(1, 5000);
  F := Put('a.wma', B);
  R := GetFileTagsObject(F);
  try
    AssertTrue('Not read', R.LoadFailed);
    AssertFalse('And not saved', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(SameBytes(B, ReadFileBytes(F)));
  // a file cut off inside its header
  B := Copy(WmaTaggedFile, 0, 900);
  F := Put('b.wma', B);
  R := GetFileTagsObject(F);
  try
    AssertTrue(R.LoadFailed);
    AssertFalse(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(SameBytes(B, ReadFileBytes(F)));
end;

{ An attribute "Author" beside the content description's author: a copy of
  its text goes when the artist is edited, one with a value of its own
  stays (it was never shown, so nothing said it should go) }
procedure TTestWmaTags.AnAttributeWithAValueOfItsOwnStaysWhenItsFieldIsEdited;
var
  F: string;
begin
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaCd('A title', 'The artist', '', 'A comment', ''),
      WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
        WmaExtItem('Author', KIND_TEXT, WmaU16('Somebody else')),
        WmaExtItem('Description', KIND_DWORD, WmaDword(7)),
        WmaExtItem('Title', KIND_TEXT, WmaU16('A title'))])]), nil));
  AssertEquals('The artist', Field(F, 'ARTIST'));
  AssertEquals('', SetField(F, 'ARTIST', 'Another artist'));
  AssertEquals('', SetField(F, 'COMMENT', 'Another comment'));
  AssertEquals('', SetField(F, 'TITLE', 'Another title'));
  AssertEquals('Another artist', Field(F, 'ARTIST'));
  AssertTrue('a value of its own stays', Has(F, WmaExtItem('Author', KIND_TEXT, WmaU16('Somebody else'))));
  AssertTrue('a number stays', Has(F, WmaExtItem('Description', KIND_DWORD, WmaDword(7))));
  AssertFalse('a copy of the old title goes', FindBytes(ReadFileBytes(F), WmaU16('A title')) >= 0);
  CheckSound(F);
end;

{ "WM/Track" goes with an edited track number only where it was read as the
  file's track number counted from zero }
procedure TTestWmaTags.OnlyTheZeroBasedTrackNumberGoesWithAnEditedTrackNumber;
var
  F: string;
begin
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/TrackNumber', KIND_TEXT, WmaU16('3')),
      WmaExtItem('WM/Track', KIND_DWORD, WmaDword(2)),
      WmaExtItem('WM/Track', KIND_BYTES, WmaTestPicture(8, 12)),
      WmaExtItem('WM/Track', KIND_TEXT, WmaU16('side A'))])]),
    WmaParts([WmaAttrs(ASF_GUID_METADATA_LIBRARY, [
      WmaLibItem(1, 'WM/Track', KIND_DWORD, WmaDword(5))])])));
  AssertEquals('3', Field(F, 'TRACKNUMBER'));
  AssertEquals('', SetField(F, 'TRACKNUMBER', '4'));
  AssertEquals('4', Field(F, 'TRACKNUMBER'));
  AssertFalse('the old number goes', Has(F, WmaExtItem('WM/Track', KIND_DWORD, WmaDword(2))));
  AssertTrue('bytes stay', Has(F, WmaExtItem('WM/Track', KIND_BYTES, WmaTestPicture(8, 12))));
  AssertTrue('a text that is no number stays', Has(F, WmaExtItem('WM/Track', KIND_TEXT, WmaU16('side A'))));
  AssertTrue('one of a stream stays', Has(F, WmaLibItem(1, 'WM/Track', KIND_DWORD, WmaDword(5))));
  CheckSound(F);
end;

{ Two texts of one field in two languages: an edit keeps each value in its
  language }
procedure TTestWmaTags.AnEditedValueKeepsItsLanguage;
var
  F: string;
begin
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [], nil,
    WmaParts([WmaAttrs(ASF_GUID_METADATA_LIBRARY, [
      WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Words'), 1),
      WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Worte'), 2)])])));
  AssertEquals('Words|Worte', Field(F, 'LYRICS'));
  AssertEquals('', SetValues(F, 'LYRICS', ['New words', 'Neue Worte']));
  AssertEquals('New words|Neue Worte', Field(F, 'LYRICS'));
  AssertTrue(Has(F, WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('New words'), 1)));
  AssertTrue(Has(F, WmaLibItem(0, 'WM/Lyrics', KIND_TEXT, WmaU16('Neue Worte'), 2)));
  CheckSound(F);
end;

{ A track number counted from zero that has no next number is not shown,
  and the rest of the tags is read }
procedure TTestWmaTags.AnImpossibleZeroBasedTrackNumberIsNotShown;
var
  F: string;
  Q: TBytes;
begin
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/Track', KIND_TEXT, WmaU16('2147483647')),
      WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))])]), nil));
  AssertEquals('The album', Field(F, 'ALBUM'));
  AssertEquals('', Field(F, 'TRACKNUMBER'));
  Q := nil;
  SetLength(Q, 8);
  FillChar(Q[0], 8, $FF);
  F := Put('b.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, [
      WmaExtItem('WM/Track', KIND_QWORD, Q),
      WmaExtItem('WM/AlbumTitle', KIND_TEXT, WmaU16('The album'))])]), nil));
  AssertEquals('The album', Field(F, 'ALBUM'));
  AssertEquals('', Field(F, 'TRACKNUMBER'));
  // kept as it is by a save
  AssertEquals('', SetField(F, 'ALBUM', 'Another'));
  AssertTrue(Has(F, WmaExtItem('WM/Track', KIND_QWORD, Q)));
end;

{ A picture whose kind or description changes, with the same bytes, is
  written anew }
procedure TTestWmaTags.APictureChangedOnlyInItsKindIsSaved;
var
  F: string;
  R: TTagReader;
begin
  F := Put('a.wma', WmaTaggedFile);
  R := GetFileTagsObject(F);
  try
    AssertEquals(3, R.Tags.Images[0].PictureType);
    R.Tags.Images[0].PictureType := 4;
    R.Tags.Images[0].Description := 'Back';
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  R := GetFileTagsObject(F);
  try
    AssertEquals(2, R.Tags.ImageCount);
    AssertEquals('the new kind', 4, R.Tags.Images[0].PictureType);
    AssertEquals('Back', R.Tags.Images[0].Description);
    AssertEquals(Int64(300), R.Tags.Images[0].Image.Size);
  finally
    R.Free;
  end;
  CheckSound(F);
end;

{ A picture too large for the extended content description added in front of
  a small one: both are saved, in their order }
procedure TTestWmaTags.ALargePictureInFrontOfASmallOneKeepsItsPlace;
var
  F: string;
  R: TTagReader;
  Pic: TImageElement;
  Large, Small: TBytes;

  procedure AddPicture(const AData: TBytes; AKind: Integer);
  begin
    Pic := TImageElement.Create;
    Pic.MIMEType := 'image/jpeg';
    Pic.PictureType := AKind;
    Pic.Image.WriteBuffer(AData[0], Length(AData));
    Pic.Image.Position := 0;
    R.Tags.AddImage(Pic);
  end;

begin
  Large := WmaTestPicture(11, 100000);
  Small := WmaTestPicture(12, 500);
  F := Put('a.wma', WmaFixtureD);
  R := GetFileTagsObject(F);
  try
    AddPicture(Large, 3);
    AddPicture(Small, 4);
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  R := GetFileTagsObject(F);
  try
    AssertEquals(2, R.Tags.ImageCount);
    AssertEquals('the large one first', Int64(100000), R.Tags.Images[0].Image.Size);
    AssertEquals(3, R.Tags.Images[0].PictureType);
    AssertEquals(Int64(500), R.Tags.Images[1].Image.Size);
  finally
    R.Free;
  end;
  CheckSound(F);
end;

{ Thousands of attributes of different names: a save is not slowed down by
  their number (each name was looked for in lists that grew with them) }
procedure TTestWmaTags.AHeaderWithManyAttributesIsSavedWithoutDelay;
const
  COUNT = 20000;
var
  F: string;
  Items: array of TBytes;
  I: Integer;
  T0: QWord;
begin
  Items := nil;
  SetLength(Items, COUNT);
  for I := 0 to COUNT - 1 do
    Items[I] := WmaExtItem(Format('Field%.5d', [I]), KIND_TEXT, WmaU16(IntToStr(I)));
  F := Put('a.wma', WmaRebuild(WmaFixtureD, [ASF_GUID_EXTENDED_CONTENT],
    WmaParts([WmaAttrs(ASF_GUID_EXTENDED_CONTENT, Items)]), nil));
  T0 := GetTickCount64;
  AssertEquals('', SetField(F, 'ALBUM', 'An album'));
  AssertTrue('read and saved within five seconds: ' + IntToStr(GetTickCount64 - T0) + ' ms',
    GetTickCount64 - T0 < 5000);
  AssertEquals('An album', Field(F, 'ALBUM'));
  AssertEquals('19999', Field(F, 'FIELD19999'));
  CheckSound(F);
end;

initialization
  RegisterTest(TTestWmaTags);
end.
