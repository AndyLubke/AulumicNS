unit TestCueCodePage;

{ ==============================================================================
  AulumicNS tests - TestCueCodePage
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The code page of a cue sheet that is neither UTF-8 nor UTF-16
  (ALCueCodePage): sheets with Russian, Japanese, Chinese, Korean, French,
  German, Polish and Greek names, written in their code pages, are told
  apart on PCs with different system code pages; the test with the file
  names of the folder settles what the text alone cannot; and a cue file in
  a folder is read that way by ALCueSheet, or in the code page that is set.
  =============================================================================}

{$mode objfpc}{$H+}
{$codepage utf8}

interface

uses
  Classes, SysUtils, Windows, fpcunit, testregistry, ALCueCodePage, ALCueSheet;

type
  TTestCueCodePage = class(TTestCase)
  private
    FDir: string;
    FWanted: UnicodeString;     // NameTest: the name the right code page shows
    function Sheet(const AArtist, AAlbum, AFile, ATrack1, ATrack2, ATrack3: UnicodeString;
      ACodePage: Integer): TBytes;
    function Guess(const AData: TBytes; ASystemPage: Integer): Integer;
    function NameTest(const AText: string): Boolean;
    procedure CheckOnEverySystem(const AName: string; const AData: TBytes; AWanted: Integer;
      const ASystems: array of Integer);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure PlainAsciiIsTheSystemsCodePage;
    procedure RussianIsToldOnAnyPc;
    procedure JapaneseIsToldOnAnyPc;
    procedure SimplifiedChineseIsToldOnAnyPc;
    procedure TraditionalChineseIsToldOnAnyPc;
    procedure KoreanIsToldOnAnyPc;
    procedure FrenchAndGermanStayWesternOnAWesternPc;
    procedure WesternIsToldOnANonLatinPc;
    procedure TwoLatinCodePagesAreNotToldApart;
    procedure GreekOnAGreekPcStaysGreek;
    procedure AFewLettersAreEnoughForRussian;
    procedure TheFileNameSettlesWhatTheTextCannot;
    procedure AnInvalidTextIsNotThatCodePage;
    procedure ACueFileIsReadInItsCodePage;
    procedure TheFileNameInTheFolderDecides;
    procedure ASetCodePageIsUsed;
    procedure ASheetReadInAnotherCodePageIsNotedOnce;
    procedure NoWesternTitleFlipsOnAWesternPc;
    procedure OneTitleIsEnoughForTheOtherScripts;
  end;

implementation

uses
  TestHelpers;

const
  WESTERN = 1252;
  ALL_SYSTEMS: array[0..7] of Integer = (1252, 1250, 1251, 932, 936, 950, 949, 1253);

function Bytes(const W: UnicodeString; ACodePage: Integer): TBytes;
var
  N: Integer;
begin
  Result := nil;
  if W = '' then
    Exit;
  N := WideCharToMultiByte(ACodePage, 0, PWideChar(W), Length(W), nil, 0, nil, nil);
  SetLength(Result, N);
  WideCharToMultiByte(ACodePage, 0, PWideChar(W), Length(W), PAnsiChar(@Result[0]), N, nil, nil);
end;

function TTestCueCodePage.Sheet(const AArtist, AAlbum, AFile, ATrack1, ATrack2, ATrack3: UnicodeString;
  ACodePage: Integer): TBytes;
var
  W: UnicodeString;
begin
  W := 'REM GENRE Rock'#13#10 +
       'REM DATE 1988'#13#10 +
       'PERFORMER "' + AArtist + '"'#13#10 +
       'TITLE "' + AAlbum + '"'#13#10 +
       'FILE "' + AFile + '.wav" WAVE'#13#10 +
       '  TRACK 01 AUDIO'#13#10 +
       '    TITLE "' + ATrack1 + '"'#13#10 +
       '    PERFORMER "' + AArtist + '"'#13#10 +
       '    INDEX 01 00:00:00'#13#10 +
       '  TRACK 02 AUDIO'#13#10 +
       '    TITLE "' + ATrack2 + '"'#13#10 +
       '    PERFORMER "' + AArtist + '"'#13#10 +
       '    INDEX 01 03:10:00'#13#10 +
       '  TRACK 03 AUDIO'#13#10 +
       '    TITLE "' + ATrack3 + '"'#13#10 +
       '    PERFORMER "' + AArtist + '"'#13#10 +
       '    INDEX 01 07:25:40'#13#10;
  Result := Bytes(W, ACodePage);
end;

function TTestCueCodePage.Guess(const AData: TBytes; ASystemPage: Integer): Integer;
begin
  Result := GuessTextCodePage(AData, ASystemPage, nil);
end;

function TTestCueCodePage.NameTest(const AText: string): Boolean;
begin
  Result := Pos(UTF8Encode(FWanted), AText) > 0;
end;

procedure TTestCueCodePage.CheckOnEverySystem(const AName: string; const AData: TBytes; AWanted: Integer;
  const ASystems: array of Integer);
var
  I: Integer;
begin
  for I := 0 to High(ASystems) do
    if IsValidCodePage(ASystems[I]) then
      AssertEquals(Format('%s on a PC with code page %d', [AName, ASystems[I]]), AWanted,
        Guess(AData, ASystems[I]));
end;

procedure TTestCueCodePage.SetUp;
begin
  FDir := CreateTestDir;
  CueCodePage := 0;
  ForgetCueSheets;
end;

procedure TTestCueCodePage.TearDown;
begin
  CueCodePage := 0;
  ForgetCueSheets;
  RemoveTestTree(FDir);
end;

procedure TTestCueCodePage.PlainAsciiIsTheSystemsCodePage;
var
  D: TBytes;
begin
  D := Sheet('The Band', 'Music', 'Music', 'One', 'Two', 'Three', WESTERN);
  AssertEquals(1251, Guess(D, 1251));
  AssertEquals(932, Guess(D, 932));
end;

procedure TTestCueCodePage.RussianIsToldOnAnyPc;
var
  D: TBytes;
begin
  D := Sheet('Кино', 'Группа крови', 'Kino - Gruppa krovi', 'Звезда по имени Солнце',
    'Спокойная ночь', 'Война', 1251);
  CheckOnEverySystem('Russian', D, 1251, ALL_SYSTEMS);
end;

procedure TTestCueCodePage.JapaneseIsToldOnAnyPc;
var
  D: TBytes;
begin
  D := Sheet('椎名林檎', '無罪モラトリアム', 'Muzai Moratorium', 'ここでキスして。',
    '丸の内サディスティック', '幸福論', 932);
  CheckOnEverySystem('Japanese', D, 932, ALL_SYSTEMS);
  // kanji only
  D := Sheet('東京事変', '教育', 'Kyoiku', '群青日和', '遭難', '夢のあと', 932);
  CheckOnEverySystem('Japanese, kanji only', D, 932, ALL_SYSTEMS);
end;

procedure TTestCueCodePage.SimplifiedChineseIsToldOnAnyPc;
var
  D: TBytes;
begin
  D := Sheet('王菲', '只爱陌生人', 'Faye Wong', '红豆', '开到荼蘼', '当时的月亮', 936);
  CheckOnEverySystem('Chinese, simplified', D, 936, ALL_SYSTEMS);
end;

procedure TTestCueCodePage.TraditionalChineseIsToldOnAnyPc;
var
  D: TBytes;
begin
  D := Sheet('鄧麗君', '淡淡幽情', 'Teresa Teng', '獨上西樓', '但願人長久', '幾多愁', 950);
  CheckOnEverySystem('Chinese, traditional', D, 950, ALL_SYSTEMS);
end;

procedure TTestCueCodePage.KoreanIsToldOnAnyPc;
var
  D: TBytes;
begin
  D := Sheet('김광석', '다시 부르기', 'Kim Kwang-seok', '서른 즈음에', '사랑했지만', '이등병의 편지', 949);
  CheckOnEverySystem('Korean', D, 949, [1252, 1250, 1251, 932, 950, 949, 1253]);
end;

procedure TTestCueCodePage.FrenchAndGermanStayWesternOnAWesternPc;
var
  D: TBytes;
begin
  D := Sheet('Françoise Hardy', 'La question', 'La question', 'Même sous la pluie', 'Rêve', 'Où va la chance ?', 1252);
  AssertEquals('French', 1252, Guess(D, 1252));
  D := Sheet('Die Ärzte', 'Für immer', 'Aerzte', 'Männer sind Schweine', 'Schrei nach Liebe', 'Westerland', 1252);
  AssertEquals('German', 1252, Guess(D, 1252));
  D := Sheet('Mecano', 'Aidalai', 'Aidalai', '¿Dónde está el país de las hadas?', 'El 7 de septiembre', 'Dalí', 1252);
  AssertEquals('Spanish', 1252, Guess(D, 1252));
  D := Sheet('Björk', 'Début', 'Debut', 'Venus as a Boy', 'Þú ert sæt', 'Ísland', 1252);
  AssertEquals('Icelandic', 1252, Guess(D, 1252));
end;

procedure TTestCueCodePage.WesternIsToldOnANonLatinPc;
var
  D: TBytes;
  P: Integer;
begin
  D := Sheet('Françoise Hardy', 'La question', 'La question', 'Même sous la pluie', 'Rêve', 'Où va la chance ?', 1252);
  P := Guess(D, 1251);
  AssertTrue(Format('French on a Russian PC is a Latin code page (%d)', [P]), (P = 1252) or (P = 1250));
  D := Sheet('Die Ärzte', 'Für immer', 'Aerzte', 'Männer sind Schweine', 'Schrei nach Liebe', 'Westerland', 1252);
  AssertEquals('German on a Russian PC', 1252, Guess(D, 1251));
  AssertEquals('German on a Japanese PC', 1252, Guess(D, 932));
  AssertEquals('German on a Chinese PC', 1252, Guess(D, 936));
end;

{ the letters of Polish and of French lie on much the same bytes: what the PC
  reads them as stays }
procedure TTestCueCodePage.TwoLatinCodePagesAreNotToldApart;
var
  D: TBytes;
begin
  D := Sheet('Czesław Niemen', 'Dziwny jest ten świat', 'Niemen', 'Jeżeli', 'Chciałbym cofnąć czas', 'Nie wstawaj lewą nogą', 1250);
  AssertEquals('Polish on a Polish PC', 1250, Guess(D, 1250));
  AssertEquals('Polish on a western PC stays as the PC reads it', 1252, Guess(D, 1252));
  AssertEquals('Polish on a Russian PC is Polish', 1250, Guess(D, 1251));
end;

procedure TTestCueCodePage.GreekOnAGreekPcStaysGreek;
var
  D: TBytes;
begin
  if not IsValidCodePage(1253) then
    Exit;
  D := Sheet('Μίκης Θεοδωράκης', 'Το Άξιον Εστί', 'Axion Esti', 'Η Γένεσις', 'Τα Πάθη', 'Το Δοξαστικόν', 1253);
  AssertEquals(1253, Guess(D, 1253));
end;

procedure TTestCueCodePage.AFewLettersAreEnoughForRussian;
var
  D: TBytes;
begin
  D := Sheet('Kino', 'Gruppa krovi', 'Kino', 'One', 'Two', 'Война', 1251);
  AssertEquals(1251, Guess(D, 1252));
end;

procedure TTestCueCodePage.TheFileNameSettlesWhatTheTextCannot;
var
  D: TBytes;
begin
  // one Polish word, all of its letters beyond ASCII: read as Russian by the text alone
  D := Sheet('Band', 'Album', 'Żółć', 'One', 'Two', 'Three', 1250);
  FWanted := 'Żółć';
  AssertEquals('The name that is there decides', 1250, GuessTextCodePage(D, 1252, @NameTest));
  // and a name no code page shows changes nothing
  FWanted := 'Nothing like it';
  D := Sheet('Françoise Hardy', 'La question', 'La question', 'Même sous la pluie', 'Rêve', 'Doigts', 1252);
  AssertEquals(1252, GuessTextCodePage(D, 1252, @NameTest));
end;

procedure TTestCueCodePage.AnInvalidTextIsNotThatCodePage;
var
  D: TBytes;
  T: string;
begin
  D := Sheet('Кино', 'Группа крови', 'Kino', 'Звезда по имени Солнце', 'Спокойная ночь', 'Война', 1251);
  AssertFalse('Russian text is no valid GBK', DecodeInCodePage(D, 936, T));
  AssertTrue('... and valid in its own code page', DecodeInCodePage(D, 1251, T));
  AssertTrue(Pos(UTF8Encode(UnicodeString('Спокойная ночь')), T) > 0);
end;

procedure TTestCueCodePage.ACueFileIsReadInItsCodePage;
var
  S: TCueSheet;
begin
  if GetACP = 1251 then
    Exit;
  WriteFileBytes(FDir + 'Kino.cue', Sheet('Кино', 'Группа крови', 'Kino', 'Звезда по имени Солнце',
    'Спокойная ночь', 'Война', 1251));
  AssertTrue(LoadCueFile(FDir + 'Kino.cue', S));
  AssertEquals(1251, S.CodePage);
  AssertEquals(UTF8Encode(UnicodeString('Кино')), S.Performer);
  AssertEquals(UTF8Encode(UnicodeString('Спокойная ночь')), S.Files[0].Tracks[1].Title);
end;

{ the sheet names "Żółć.wav"; the folder has "Żółć.flac": only the right code
  page finds it, and the sheet then splits that file }
procedure TTestCueCodePage.TheFileNameInTheFolderDecides;
var
  S: TCueSheet;
  Name, Music: string;
  Folder: TCueFolder;
  Idx: Integer;
  T: Int64;
begin
  if GetACP = 1250 then
    Exit;
  Name := UTF8Encode(UnicodeString('Żółć'));
  Music := FDir + Name + '.flac';
  WritePatternFlac(Music, 4410, 44100, 0, 16);
  WriteFileBytes(FDir + 'Album.cue', Sheet('Band', 'Album', 'Żółć', 'One', 'Two', 'Three', 1250));
  AssertTrue(LoadCueFile(FDir + 'Album.cue', S));
  AssertEquals(1250, S.CodePage);
  AssertEquals(Name + '.wav', S.Files[0].Name);
  Folder := TCueFolder.Create(FDir);
  try
    AssertTrue('The sheet splits the file', Folder.SheetFor(Music, S, Idx, T));
    AssertEquals(3, Length(S.Files[Idx].Tracks));
  finally
    Folder.Free;
  end;
end;

procedure TTestCueCodePage.ASetCodePageIsUsed;
var
  S: TCueSheet;
begin
  // Polish, which a western PC reads as western by itself
  WriteFileBytes(FDir + 'Niemen.cue', Sheet('Czesław Niemen', 'Dziwny jest ten świat', 'Niemen', 'Jeżeli',
    'Chciałbym cofnąć czas', 'Nie wstawaj lewą nogą', 1250));
  CueCodePage := 1250;
  AssertTrue(LoadCueFile(FDir + 'Niemen.cue', S));
  AssertEquals(1250, S.CodePage);
  AssertEquals(UTF8Encode(UnicodeString('Czesław Niemen')), S.Performer);
  // a sheet in UTF-8 is never touched by the setting
  WriteFileBytes(FDir + 'Utf8.cue', Sheet('Czesław Niemen', 'Dziwny jest ten świat', 'Niemen', 'Jeżeli',
    'Chciałbym cofnąć czas', 'Nie wstawaj lewą nogą', 65001));
  AssertTrue(LoadCueFile(FDir + 'Utf8.cue', S));
  AssertEquals(0, S.CodePage);
  AssertEquals(UTF8Encode(UnicodeString('Czesław Niemen')), S.Performer);
end;

procedure TTestCueCodePage.ASheetReadInAnotherCodePageIsNotedOnce;
var
  S: TCueSheet;
  Notes: TStringList;
begin
  if GetACP = 1251 then
    Exit;
  Notes := TStringList.Create;
  try
    CueTakeCodePageNotes(Notes);
    Notes.Clear;
    WriteFileBytes(FDir + 'Noted.cue', Sheet('Кино', 'Группа крови', 'Kino', 'Звезда по имени Солнце',
      'Спокойная ночь', 'Война', 1251));
    AssertTrue(LoadCueFile(FDir + 'Noted.cue', S));
    AssertTrue(LoadCueFile(FDir + 'Noted.cue', S));
    AssertTrue('A note waits', CueNotesWaiting > 0);
    AssertEquals(1, CueTakeCodePageNotes(Notes));
    AssertEquals(FDir + 'Noted.cue'#9'1251', Notes[0]);
    AssertEquals('Taken', 0, CueNotesWaiting);
  finally
    Notes.Free;
  end;
end;

{ what works today must keep working: a sheet whose only letters beyond ASCII
  are those of one western title stays western, whatever the title }
procedure TTestCueCodePage.NoWesternTitleFlipsOnAWesternPc;
const
  TITLES: array[0..41] of UnicodeString = (
    'Für Elise', 'Über den Wolken', 'Mädchen', 'Größenwahn', 'Die Ärzte', 'Öl', 'Straße',
    'Déjà vu', 'Ça ira', 'Noël', 'L''été indien', 'À la claire fontaine', 'Où', 'Cœur de pirate',
    'Señor', '¿Qué pasa?', '¡Olé!', 'Corazón', 'Años', 'Güiro', 'Niño',
    'São Paulo', 'Coração', 'Não', 'Açúcar', 'Você',
    'Blåbærsyltetøy', 'Smørrebrød', 'Ærø', 'Åh', 'Sjösala vals', 'Ö', 'Þú', 'Ísland', 'Ævintýr',
    'Città', 'Perché', 'Più', 'Café del Mar', 'Señorita ©', '½ Full', 'Beyoncé – Déjà Vu');
var
  I: Integer;
  D: TBytes;
begin
  for I := 0 to High(TITLES) do
  begin
    D := Sheet('Artist', 'Album', 'Album', TITLES[I], 'Two', 'Three', 1252);
    AssertEquals('Title ' + IntToStr(I), 1252, Guess(D, 1252));
    D := Sheet(TITLES[I], TITLES[I], 'Album', 'One', 'Two', 'Three', 1252);
    AssertEquals('Artist and album ' + IntToStr(I), 1252, Guess(D, 1252));
  end;
end;

procedure TTestCueCodePage.OneTitleIsEnoughForTheOtherScripts;
var
  D: TBytes;
begin
  D := Sheet('Artist', 'Album', 'Album', 'One', 'Спокойная ночь', 'Three', 1251);
  AssertEquals('Russian', 1251, Guess(D, 1252));
  D := Sheet('Artist', 'Album', 'Album', 'One', '丸の内サディスティック', 'Three', 932);
  AssertEquals('Japanese', 932, Guess(D, 1252));
  D := Sheet('Artist', 'Album', 'Album', 'One', '当时的月亮', 'Three', 936);
  AssertEquals('Chinese, simplified', 936, Guess(D, 1252));
  D := Sheet('Artist', 'Album', 'Album', 'One', '但願人長久', 'Three', 950);
  AssertEquals('Chinese, traditional', 950, Guess(D, 1252));
  D := Sheet('Artist', 'Album', 'Album', 'One', '서른 즈음에', 'Three', 949);
  AssertEquals('Korean', 949, Guess(D, 1252));
end;

initialization
  RegisterTest(TTestCueCodePage);

end.
