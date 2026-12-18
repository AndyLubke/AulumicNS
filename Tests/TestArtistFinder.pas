unit TestArtistFinder;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestArtistFinder
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The finder of an artist's Wikipedia article without the network: the
  addresses it asks, what it reads from the answers of MusicBrainz and
  Wikidata, which artist it takes among several, and the whole path with
  answers built here - what is asked, in which order, and what is not asked
  again once the artist is known.
  =============================================================================}

interface

uses
  Classes, SysUtils, Process, fpcunit, testregistry, uArtistFinder, uLastFmScraper, uAppConsts,
  AuArtistInfo, TestHelpers, uAppStrings;

type
  TTestArtistFinder = class(TTestCase)
  private
    FAsked: TStringList;      // the addresses asked, in order
    FParts, FAnswers: TStringList;   // a part of an address and its answer
    FDir: string;
    FWorkerAnswers: Integer;
    FWorkerBio, FWorkerImage: string;
    function Fetch(const AUrl: string): string;
    procedure Answer(const AUrlPart, AJson: string);
    function AskedCount(const AUrlPart: string): Integer;
    function LiveFetch(const AUrl: string): string;
    procedure WorkerAnswer(const AArtistName, ABioText, AImagePath: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure IdsAreToldFromOtherText;
    procedure TheAddressesCarryTheNameAsAPhrase;
    procedure TheSearchAnswerGivesTheArtistsAndTheirFit;
    procedure OnlyAnArtistOfThatNameIsTaken;
    procedure TheAlbumsTellArtistsOfOneNameApart;
    procedure WikidataKnowsTheArtistByItsId;
    procedure TheEntryNamesItsWikidataItem;
    procedure TheItemNamesItsArticle;
    procedure TheWholePathFindsTheArticle;
    procedure AKnownArtistIsNotSearchedAgain;
    procedure ArtistsOfOneNameWithoutAlbumsFindNothing;
    procedure ArtistsOfOneNameAreToldApartOnThePath;
    procedure NoAnswerOnTheWayFindsNothing;
    procedure TheIdsSurviveTheirFile;
    procedure TheProgramSaysWhoItIs;
    procedure BrokenAnswersGiveNothing;
    procedure TheItemNamesItsPicture;
    procedure TheWikiSaysWhoMadeThePicture;
    procedure APictureAddressNamesItsFile;
    procedure ACreditIsOneShortLine;
    procedure ThePictureOfAnItemIsFoundWithItsCredit;
    procedure APictureThatMayNotBeShownIsNotTaken;
    procedure TheCreditSurvivesItsFile;
    procedure TheCreditLineNamesAuthorAndLicence;
    procedure WithoutAnEnglishArticleTheOtherLanguageIsTaken;
    procedure TheOtherLanguageIsThePcsUnlessEnglish;
    procedure AnArticleAddressNamesItsLanguage;
    procedure TheSourceLineNamesTheLanguage;
    procedure TheFirstLanguageThatIsNotEnglishIsTaken;
    procedure WindowsNamesItsLanguages;
    procedure AnArtistWithoutAnArticleHasOneLine;
    procedure APictureIsAskedOfTheWikiThatHasIt;
    procedure AFileOutsideCommonsNeedsItsLicenceNamed;
    procedure TextFromAnAnswerIsShownAsText;
    procedure AHugeAnswerNamesAFewArtists;
    procedure AWindowsLanguageIsNamedAsItsWiki;
    procedure ASourceThatIsNoPageGivesNoLine;
    procedure TheDescriptionStandsInOnlyWithoutAnArticle;
    procedure ARequestWithoutAnAnswerIsToldFromNotFound;
    procedure AnEmptyLookupIsRememberedPerLanguage;
    procedure TheRealServicesWhenAsked;
    procedure TheRealWorkerWhenAsked;
  end;

implementation

const
  ID_A = '11111111-aaaa-4bbb-8ccc-000000000001';
  ID_B = '22222222-aaaa-4bbb-8ccc-000000000002';
  ID_C = '33333333-aaaa-4bbb-8ccc-000000000003';

  // one artist of the name, one with it as another name, one similar
  SEARCH_ONE =
    '{"created":"2026-12-18T10:00:00.000Z","count":3,"offset":0,"artists":[' +
    '{"id":"' + ID_A + '","score":100,"name":"The Example Quartet","sort-name":"Example Quartet, The"},' +
    '{"id":"' + ID_B + '","score":71,"name":"Example Four","aliases":[{"name":"The Example Quartet"}]},' +
    '{"id":"' + ID_C + '","score":60,"name":"The Example Quartet Orchestra"}]}';
  // two artists of the name
  SEARCH_TWO =
    '{"count":2,"artists":[' +
    '{"id":"' + ID_A + '","score":100,"name":"Nova","disambiguation":"Dutch band"},' +
    '{"id":"' + ID_B + '","score":100,"name":"NOVA","disambiguation":"Italian singer"},' +
    '{"id":"' + ID_C + '","score":80,"name":"Nova Trio"}]}';
  ALBUMS_OF_B =
    '{"count":1,"release-groups":[{"id":"x","title":"Second Light","artist-credit":[' +
    '{"name":"NOVA","artist":{"id":"' + ID_B + '","name":"NOVA"}}]}]}';
  ENTRY_A =
    '{"id":"' + ID_A + '","name":"The Example Quartet","relations":[' +
    '{"type":"official homepage","url":{"resource":"https://example.org/"}},' +
    '{"type":"wikidata","ended":true,"url":{"resource":"https://www.wikidata.org/wiki/Q999"}},' +
    '{"type":"wikidata","ended":false,"url":{"resource":"https://www.wikidata.org/wiki/Q12345"}}]}';
  ENTRY_B =
    '{"id":"' + ID_B + '","name":"NOVA","relations":[' +
    '{"type":"wikidata","url":{"resource":"https://www.wikidata.org/wiki/Q777"}}]}';
  ITEM_12345 =
    '{"entities":{"Q12345":{"type":"item","id":"Q12345","sitelinks":{"enwiki":' +
    '{"site":"enwiki","title":"The Example Quartet (band)","badges":[]}}}},"success":1}';
  WD_OF_A = '{"batchcomplete":"","query":{"searchinfo":{"totalhits":1},"search":[' +
    '{"ns":0,"title":"Q12345","pageid":1,"snippet":""}]}}';
  WD_OF_B = '{"query":{"search":[{"ns":0,"title":"Q777"}]}}';
  WD_NONE = '{"batchcomplete":"","query":{"searchinfo":{"totalhits":0},"search":[]}}';
  ITEM_777 =
    '{"entities":{"Q777":{"type":"item","id":"Q777","sitelinks":{"enwiki":' +
    '{"site":"enwiki","title":"Nova (Italian singer)"}}}},"success":1}';

procedure TTestArtistFinder.SetUp;
begin
  FAsked := TStringList.Create;
  FAnswers := TStringList.Create;
  FParts := TStringList.Create;
  WikiLanguageOverride := '';
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('AulumicNSTest_finder_%d', [GetProcessID]) + DirectorySeparator;
  ForceDirectories(FDir);
end;

procedure TTestArtistFinder.TearDown;
begin
  WikiLanguageOverride := '';
  SysUtils.DeleteFile(FDir + FILE_ARTIST_IDS);
  if DirectoryExists(FDir + 'MusicInfo') then RemoveTestTree(FDir + 'MusicInfo');
  RemoveDir(FDir);
  FAsked.Free;
  FAnswers.Free;
  FParts.Free;
end;

function TTestArtistFinder.Fetch(const AUrl: string): string;
var
  I: Integer;
begin
  Result := '';
  FAsked.Add(AUrl);
  for I := 0 to FParts.Count - 1 do
    if Pos(FParts[I], AUrl) > 0 then Exit(FAnswers[I]);
end;

procedure TTestArtistFinder.Answer(const AUrlPart, AJson: string);
begin
  FParts.Add(AUrlPart);
  FAnswers.Add(AJson);
end;

function TTestArtistFinder.AskedCount(const AUrlPart: string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to FAsked.Count - 1 do
    if Pos(AUrlPart, FAsked[I]) > 0 then Inc(Result);
end;

procedure TTestArtistFinder.IdsAreToldFromOtherText;
begin
  AssertTrue(IsMbId(ID_A));
  AssertTrue(IsMbId('ABCDEF12-3456-7890-abcd-ef1234567890'));
  AssertFalse('Too short', IsMbId(Copy(ID_A, 1, 35)));
  AssertFalse('No dashes', IsMbId(StringReplace(ID_A, '-', '0', [rfReplaceAll])));
  AssertFalse('A letter that is no digit', IsMbId('g1111111-aaaa-4bbb-8ccc-000000000001'));
  AssertFalse('Part of an address', IsMbId('../../etc/passwd-aaaa-4bbb-8ccc-0001'));
  AssertTrue(IsWikidataItem('Q1'));
  AssertTrue(IsWikidataItem('Q123456789012'));
  AssertFalse(IsWikidataItem('Q'));
  AssertFalse(IsWikidataItem('q12'));
  AssertFalse(IsWikidataItem('Q12a'));
  AssertFalse(IsWikidataItem('Q1234567890123'));
  AssertFalse(IsWikidataItem('Q12&action=edit'));
end;

{ the name is one phrase of the search, whatever it holds }
procedure TTestArtistFinder.TheAddressesCarryTheNameAsAPhrase;
var
  U: string;
begin
  U := MbArtistSearchUrl(' AC/DC ');
  AssertEquals('https://musicbrainz.org/ws/2/artist?query=artist%3A%22AC%2FDC%22&limit=25&fmt=json', U);
  { a quote or a backslash in the name cannot end the phrase }
  U := MbArtistSearchUrl('Say "Hi" \ OR id:x');
  AssertTrue(U, Pos('artist%3A%22Say%20%5C%22Hi%5C%22%20%5C%5C%20OR%20id%3Ax%22&', U) > 0);
  { no album: nothing to ask }
  AssertEquals('', MbAlbumSearchUrl('Nova', []));
  AssertEquals('', MbAlbumSearchUrl('Nova', ['', '  ']));
  { at most three albums }
  U := MbAlbumSearchUrl('Nova', ['One', '', 'Two', 'Three', 'Four']);
  AssertTrue(U, Pos('release-group?query=artist%3A%22Nova%22%20AND%20%28releasegroup%3A%22One%22%20OR%20' +
    'releasegroup%3A%22Two%22%20OR%20releasegroup%3A%22Three%22%29&', U) > 0);
  AssertEquals(0, Pos('Four', U));
  AssertEquals('https://musicbrainz.org/ws/2/artist/' + ID_A + '?inc=url-rels&fmt=json', MbArtistUrl(UpperCase(ID_A)));
  AssertEquals('https://www.wikidata.org/w/api.php?action=wbgetentities&ids=Q12345&props=sitelinks%7Cdescriptions' +
    '&languages=en&sitefilter=enwiki&format=json', WikidataSiteUrl('Q12345', 'enwiki'));
end;

procedure TTestArtistFinder.TheSearchAnswerGivesTheArtistsAndTheirFit;
var
  C: TMbCandidates;
begin
  AssertTrue(ParseMbArtistSearch(SEARCH_ONE, 'the example QUARTET ', C));
  AssertEquals(3, Length(C));
  AssertEquals(ID_A, C[0].Id);
  AssertEquals('The name itself', MB_FIT_NAME, C[0].Fit);
  AssertEquals('Another name of the artist', MB_FIT_ALIAS, C[1].Fit);
  AssertEquals('A longer name is another artist', MB_FIT_NONE, C[2].Fit);
  { accents and capitals do not count }
  AssertTrue(ParseMbArtistSearch('{"artists":[{"id":"' + ID_A + '","name":"Bj' + #$C3#$B6 + 'rk"}]}', 'BJORK', C));
  AssertEquals(MB_FIT_NAME, C[0].Fit);
  { an entry without a usable id is passed over }
  AssertTrue(ParseMbArtistSearch('{"artists":[{"id":"nonsense","name":"X"},{"name":"X"},' +
    '{"id":"' + ID_B + '","name":"X"}]}', 'X', C));
  AssertEquals(1, Length(C));
  AssertEquals(ID_B, C[0].Id);
  { nobody found is an answer too }
  AssertTrue(ParseMbArtistSearch('{"count":0,"artists":[]}', 'X', C));
  AssertEquals(0, Length(C));
end;

procedure TTestArtistFinder.OnlyAnArtistOfThatNameIsTaken;
var
  C: TMbCandidates;
  Amb: Boolean;
begin
  AssertTrue(ParseMbArtistSearch(SEARCH_ONE, 'The Example Quartet', C));
  AssertEquals('The one whose name it is', 0, ChooseMbArtist(C, Amb));
  AssertFalse(Amb);
  { known under that name only as another name: taken while nobody has it as name }
  AssertTrue(ParseMbArtistSearch(SEARCH_ONE, 'Example Four', C));
  AssertEquals(1, ChooseMbArtist(C, Amb));
  { a name nobody has: nobody, however high the search rates the first }
  AssertTrue(ParseMbArtistSearch(SEARCH_ONE, 'The Example', C));
  AssertEquals(-1, ChooseMbArtist(C, Amb));
  AssertFalse(Amb);
  { two of the name }
  AssertTrue(ParseMbArtistSearch(SEARCH_TWO, 'Nova', C));
  AssertEquals(-1, ChooseMbArtist(C, Amb));
  AssertTrue('Two artists of the name', Amb);
  SetLength(C, 0);
  AssertEquals(-1, ChooseMbArtist(C, Amb));
  AssertFalse(Amb);
end;

procedure TTestArtistFinder.TheAlbumsTellArtistsOfOneNameApart;
var
  C: TMbCandidates;
  Ids: TStringArray;
begin
  AssertTrue(ParseMbArtistSearch(SEARCH_TWO, 'Nova', C));
  Ids := ParseMbAlbumArtists(ALBUMS_OF_B);
  AssertEquals(1, Length(Ids));
  AssertEquals(ID_B, Ids[0]);
  AssertEquals(1, ChooseByAlbums(C, Ids));
  { nobody credited }
  AssertEquals(-1, ChooseByAlbums(C, nil));
  { both credited: still not told apart }
  SetLength(Ids, 2);
  Ids[1] := ID_A;
  AssertEquals(-1, ChooseByAlbums(C, Ids));
  { an album of an artist with a similar name decides nothing }
  SetLength(Ids, 1);
  Ids[0] := ID_C;
  AssertEquals(-1, ChooseByAlbums(C, Ids));
  AssertEquals(0, Length(ParseMbAlbumArtists('{"release-groups":[{"title":"x"}]}')));
end;

procedure TTestArtistFinder.WikidataKnowsTheArtistByItsId;
begin
  AssertEquals('https://www.wikidata.org/w/api.php?action=query&list=search&srsearch=haswbstatement%3AP434%3D' +
    ID_A + '&srlimit=2&format=json', WikidataByMbIdUrl(UpperCase(ID_A)));
  AssertEquals('Q12345', ParseWikidataSearchItem(WD_OF_A));
  AssertEquals('', ParseWikidataSearchItem(WD_NONE));
  { two items with the id: neither is taken }
  AssertEquals('', ParseWikidataSearchItem('{"query":{"search":[{"title":"Q1"},{"title":"Q2"}]}}'));
  { a page that is no item }
  AssertEquals('', ParseWikidataSearchItem('{"query":{"search":[{"title":"Property:P434"}]}}'));
  AssertEquals('', ParseWikidataSearchItem('{"error":{"code":"x"}}'));
end;

procedure TTestArtistFinder.TheEntryNamesItsWikidataItem;
begin
  AssertEquals('The link that still holds', 'Q12345', ParseMbWikidataItem(ENTRY_A));
  AssertEquals('', ParseMbWikidataItem('{"id":"' + ID_A + '","relations":[]}'));
  AssertEquals('', ParseMbWikidataItem('{"id":"' + ID_A + '"}'));
  { only an item number counts }
  AssertEquals('', ParseMbWikidataItem('{"relations":[{"type":"wikidata","url":' +
    '{"resource":"https://www.wikidata.org/wiki/Special:Search?x=Q1"}}]}'));
  AssertEquals('', ParseMbWikidataItem('{"relations":[{"type":"wikidata","url":' +
    '{"resource":"https://elsewhere.example/Q5"}}]}'));
  AssertEquals('', ParseMbWikidataItem('{"relations":[{"type":"wikipedia","url":' +
    '{"resource":"https://www.wikidata.org/wiki/Q5"}}]}'));
end;

procedure TTestArtistFinder.TheItemNamesItsArticle;
begin
  AssertEquals('The Example Quartet (band)', ParseWikidataSiteTitle(ITEM_12345, 'enwiki'));
  AssertEquals('No article in that language', '', ParseWikidataSiteTitle(ITEM_12345, 'nlwiki'));
  { an item merged into another answers under the other's number }
  AssertEquals('Merged', ParseWikidataSiteTitle('{"entities":{"Q2":{"id":"Q2","sitelinks":{"enwiki":' +
    '{"title":"Merged"}}}}}', 'enwiki'));
  AssertEquals('', ParseWikidataSiteTitle('{"entities":{"Q12345":{"id":"Q12345","missing":""}}}', 'enwiki'));
  AssertEquals('', ParseWikidataSiteTitle('{"error":{"code":"no-such-entity"}}', 'enwiki'));
end;

procedure TTestArtistFinder.TheWholePathFindsTheArticle;
var
  Ids: TArtistIds;
begin
  Answer('artist?query=', SEARCH_ONE);
  Answer('P434%3D' + ID_A, WD_OF_A);
  Answer('artist/' + ID_A, ENTRY_B);
  Answer('ids=Q12345', ITEM_12345);
  Ids.MbId := '';
  Ids.Item := '';
  AssertEquals('The Example Quartet (band)',
    FindArtistArticle('The Example Quartet', ['Any Album'], Ids, @Fetch, 'enwiki'));
  AssertEquals(ID_A, Ids.MbId);
  AssertEquals('Q12345', Ids.Item);
  AssertEquals('Search, Wikidata by the id, item', 3, FAsked.Count);
  AssertTrue(FAsked[0], Pos('artist?query=', FAsked[0]) > 0);
  AssertTrue(FAsked[1], Pos('haswbstatement%3AP434%3D' + ID_A, FAsked[1]) > 0);
  AssertTrue(FAsked[2], Pos('wbgetentities&ids=Q12345', FAsked[2]) > 0);
  AssertEquals('One artist of the name: the albums are not asked', 0, AskedCount('release-group'));
  AssertEquals('One request to MusicBrainz', 1, AskedCount('musicbrainz.org'));

  { Wikidata does not know the id (or does not answer): the entry names the item }
  FAsked.Clear;
  FParts.Clear;
  FAnswers.Clear;
  Answer('artist?query=', SEARCH_ONE);
  Answer('P434%3D' + ID_A, WD_NONE);
  Answer('artist/' + ID_A, ENTRY_A);
  Answer('ids=Q12345', ITEM_12345);
  Ids.MbId := '';
  Ids.Item := '';
  AssertEquals('The Example Quartet (band)',
    FindArtistArticle('The Example Quartet', [], Ids, @Fetch, 'enwiki'));
  AssertEquals(4, FAsked.Count);
  AssertTrue(FAsked[2], Pos('artist/' + ID_A + '?inc=url-rels', FAsked[2]) > 0);
  AssertEquals('Q12345', Ids.Item);
end;

procedure TTestArtistFinder.AKnownArtistIsNotSearchedAgain;
var
  Ids: TArtistIds;
begin
  Answer('artist?query=', SEARCH_ONE);
  Answer('artist/' + ID_A, ENTRY_A);
  Answer('ids=Q12345', ITEM_12345);
  { both known: the article alone is asked }
  Ids.MbId := ID_A;
  Ids.Item := 'Q12345';
  AssertEquals('The Example Quartet (band)', FindArtistArticle('Whatever Name', [], Ids, @Fetch, 'enwiki'));
  AssertEquals(1, FAsked.Count);
  AssertEquals('Nothing asked of MusicBrainz', 0, AskedCount('musicbrainz.org'));
  { the artist known, its item not: Wikidata and the entry, not the search }
  FAsked.Clear;
  Ids.MbId := ID_A;
  Ids.Item := '';
  AssertEquals('The Example Quartet (band)', FindArtistArticle('Whatever Name', [], Ids, @Fetch, 'enwiki'));
  AssertEquals(3, FAsked.Count);
  AssertEquals(0, AskedCount('artist?query='));
  AssertEquals('Q12345', Ids.Item);
  { what is no id is not believed }
  FAsked.Clear;
  Ids.MbId := 'x/../y';
  Ids.Item := 'Q1&x=y';
  AssertEquals('The Example Quartet (band)', FindArtistArticle('The Example Quartet', [], Ids, @Fetch, 'enwiki'));
  AssertEquals('Searched anew', 1, AskedCount('artist?query='));
  AssertEquals(ID_A, Ids.MbId);
end;

procedure TTestArtistFinder.ArtistsOfOneNameWithoutAlbumsFindNothing;
var
  Ids: TArtistIds;
begin
  Answer('artist?query=', SEARCH_TWO);
  Answer('artist/' + ID_A, ENTRY_A);
  Answer('artist/' + ID_B, ENTRY_B);
  Ids.MbId := '';
  Ids.Item := '';
  AssertEquals('', FindArtistArticle('Nova', [], Ids, @Fetch, 'enwiki'));
  AssertEquals('The search alone', 1, FAsked.Count);
  AssertEquals('Nobody is taken by chance', '', Ids.MbId);
  { albums that MusicBrainz does not know under that name }
  FAsked.Clear;
  Answer('release-group?query=', '{"count":0,"release-groups":[]}');
  AssertEquals('', FindArtistArticle('Nova', ['Unknown Album'], Ids, @Fetch, 'enwiki'));
  AssertEquals(2, FAsked.Count);
  AssertEquals('', Ids.MbId);
end;

procedure TTestArtistFinder.ArtistsOfOneNameAreToldApartOnThePath;
var
  Ids: TArtistIds;
begin
  Answer('artist?query=', SEARCH_TWO);
  Answer('release-group?query=', ALBUMS_OF_B);
  Answer('P434%3D' + ID_B, WD_OF_B);
  Answer('artist/' + ID_A, ENTRY_A);
  Answer('artist/' + ID_B, ENTRY_B);
  Answer('ids=Q777', ITEM_777);
  Answer('ids=Q12345', ITEM_12345);
  Ids.MbId := '';
  Ids.Item := '';
  AssertEquals('Nova (Italian singer)', FindArtistArticle('Nova', ['Second Light'], Ids, @Fetch, 'enwiki'));
  AssertEquals(ID_B, Ids.MbId);
  AssertEquals('Q777', Ids.Item);
  AssertEquals(4, FAsked.Count);
  AssertTrue(FAsked[1], Pos('releasegroup%3A%22Second%20Light%22', FAsked[1]) > 0);
end;

procedure TTestArtistFinder.NoAnswerOnTheWayFindsNothing;
var
  Ids: TArtistIds;
begin
  Ids.MbId := '';
  Ids.Item := '';
  { no answer to the search }
  AssertEquals('', FindArtistArticle('The Example Quartet', [], Ids, @Fetch, 'enwiki'));
  AssertEquals(1, FAsked.Count);
  { the search answers, the entry does not: the artist is known for next time }
  FAsked.Clear;
  Answer('artist?query=', SEARCH_ONE);
  AssertEquals('', FindArtistArticle('The Example Quartet', [], Ids, @Fetch, 'enwiki'));
  AssertEquals(ID_A, Ids.MbId);
  AssertEquals('', Ids.Item);
  { an entry without an item }
  FAsked.Clear;
  Answer('artist/' + ID_A, '{"id":"' + ID_A + '","relations":[]}');
  AssertEquals('', FindArtistArticle('The Example Quartet', [], Ids, @Fetch, 'enwiki'));
  AssertEquals('Wikidata and the entry', 2, FAsked.Count);
  { no routine to ask with, no name }
  AssertEquals('', FindArtistArticle('The Example Quartet', [], Ids, nil, 'enwiki'));
  Ids.MbId := '';
  FAsked.Clear;
  AssertEquals('', FindArtistArticle('   ', [], Ids, @Fetch, 'enwiki'));
  AssertEquals(0, FAsked.Count);
end;

procedure TTestArtistFinder.TheIdsSurviveTheirFile;
var
  Ids, Back: TArtistIds;
begin
  Ids.MbId := UpperCase(ID_A);
  Ids.Item := 'Q12345';
  AssertEquals('musicbrainz=' + ID_A + LineEnding + 'wikidata=Q12345' + LineEnding, ArtistIdsToText(Ids));
  Back := ArtistIdsFromText('some other line' + #10 + '  wikidata=Q12345 ' + #13#10 + 'musicbrainz= ' + ID_A + #10 +
    'wikidata=nonsense' + #10);
  AssertEquals(ID_A, Back.MbId);
  AssertEquals('A line that is no item changes nothing', 'Q12345', Back.Item);
  { through the artist's folder }
  SaveArtistIds(FDir, Ids);
  AssertTrue(FileExists(FDir + FILE_ARTIST_IDS));
  Back := LoadArtistIds(FDir);
  AssertEquals(ID_A, Back.MbId);
  AssertEquals('Q12345', Back.Item);
  { nothing known: no file is made }
  SysUtils.DeleteFile(FDir + FILE_ARTIST_IDS);
  Ids.MbId := '';
  Ids.Item := 'not an item';
  SaveArtistIds(FDir, Ids);
  AssertFalse(FileExists(FDir + FILE_ARTIST_IDS));
  Back := LoadArtistIds(FDir);
  AssertEquals('', Back.MbId);
  AssertEquals('', Back.Item);
end;

{ name, version when the program file has one, and where its maker is found }
procedure TTestArtistFinder.TheProgramSaysWhoItIs;
var
  A: string;
begin
  A := HttpUserAgent;
  AssertEquals('Aulumic', Copy(A, 1, 7));
  { a version only when the program file has one: digits, never a word }
  AssertTrue(A, (Length(A) = 7 + Length(' ( https://aulumic.nl )')) or
    ((A[8] = '/') and (A[9] in ['0'..'9'])));
  AssertEquals(A, ' ( https://aulumic.nl )', Copy(A, Length(A) - 22, 23));
  AssertEquals('One line', 0, Pos(#10, A) + Pos(#13, A));
  AssertTrue(IsMusicBrainzUrl(MbArtistSearchUrl('x')));
  AssertTrue(IsMusicBrainzUrl(MbArtistUrl(ID_A)));
  AssertFalse(IsMusicBrainzUrl(WikidataSiteUrl('Q1', 'enwiki')));
  AssertFalse(IsMusicBrainzUrl('https://musicbrainz.org.example.com/ws/2/artist'));
end;

procedure TTestArtistFinder.BrokenAnswersGiveNothing;
const
  BROKEN: array[0..6] of string = ('', 'not json', '[]', '{"artists":7}', '{"artists":[7,"x",null,{"id":5}]}',
    '{"entities":[]}', '{"relations":[null,7,{"type":"wikidata"},{"type":"wikidata","url":7}]}');
var
  I: Integer;
  C: TMbCandidates;
  Deep: string;
begin
  for I := 0 to High(BROKEN) do
  begin
    if ParseMbArtistSearch(BROKEN[I], 'x', C) then
      AssertEquals(BROKEN[I], 0, Length(C));
    AssertEquals(BROKEN[I], 0, Length(ParseMbAlbumArtists(BROKEN[I])));
    AssertEquals(BROKEN[I], '', ParseMbWikidataItem(BROKEN[I]));
    AssertEquals(BROKEN[I], '', ParseWikidataSiteTitle(BROKEN[I], 'enwiki'));
  end;
  AssertFalse(ParseMbArtistSearch('not json', 'x', C));
  AssertFalse(ParseMbArtistSearch('{"error":"x"}', 'x', C));
  { nested too deep to be read }
  Deep := StringOfChar('[', 5000) + StringOfChar(']', 5000);
  AssertFalse(ParseMbArtistSearch('{"artists":' + Deep + '}', 'x', C));
  AssertEquals('', ParseMbWikidataItem('{"relations":' + Deep + '}'));
end;

const
  P18_TWO = '{"claims":{"P18":[' +
    '{"mainsnak":{"snaktype":"value","property":"P18","datavalue":{"value":"Old picture.jpg","type":"string"}},"rank":"deprecated"},' +
    '{"mainsnak":{"snaktype":"value","property":"P18","datavalue":{"value":"The Example Quartet 2019.jpg","type":"string"}},"rank":"normal"},' +
    '{"mainsnak":{"snaktype":"value","property":"P18","datavalue":{"value":"The Example Quartet live (2).jpg","type":"string"}},"rank":"preferred"}]}}';
  P18_ONE = '{"claims":{"P18":[{"mainsnak":{"datavalue":{"value":"The Example Quartet 2019.jpg"}},"rank":"normal"}]}}';
  INFO_FREE = '{"batchcomplete":true,"query":{"pages":[{"title":"File:The Example Quartet 2019.jpg","imageinfo":[{' +
    '"thumburl":"https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/The_Example_Quartet_2019.jpg/960px-The_Example_Quartet_2019.jpg",' +
    '"thumbwidth":960,"url":"https://upload.wikimedia.org/wikipedia/commons/a/ab/The_Example_Quartet_2019.jpg",' +
    '"descriptionurl":"https://commons.wikimedia.org/wiki/File:The_Example_Quartet_2019.jpg",' +
    '"extmetadata":{"Artist":{"value":"<a href=\"//commons.wikimedia.org/wiki/User:Ann\" title=\"User:Ann\">Ann  Example</a>\n &amp; friends","source":"commons-desc-page"},' +
    '"LicenseShortName":{"value":"CC BY-SA 4.0","source":"commons-desc-page"}}}]}]}}';
  INFO_NONFREE = '{"query":{"pages":[{"title":"File:Logo.png","imageinfo":[{' +
    '"url":"https://upload.wikimedia.org/wikipedia/en/a/ab/Logo.png",' +
    '"descriptionurl":"https://en.wikipedia.org/wiki/File:Logo.png",' +
    '"extmetadata":{"NonFree":{"value":"true"},"LicenseShortName":{"value":"Fair use"}}}]}]}}';

procedure TTestArtistFinder.TheItemNamesItsPicture;
begin
  AssertEquals('https://www.wikidata.org/w/api.php?action=wbgetclaims&entity=Q12345&property=P18&format=json',
    WikidataImageUrl('Q12345'));
  AssertEquals('The preferred one, never the deprecated one',
    'The Example Quartet live (2).jpg', ParseWikidataImage(P18_TWO));
  AssertEquals('The Example Quartet 2019.jpg', ParseWikidataImage(P18_ONE));
  AssertEquals('', ParseWikidataImage('{"claims":{}}'));
  AssertEquals('', ParseWikidataImage('{"claims":{"P18":[{"mainsnak":{"snaktype":"novalue"},"rank":"normal"}]}}'));
  AssertEquals('', ParseWikidataImage('{"claims":{"P18":[{"mainsnak":{"datavalue":{"value":"x.jpg"}},"rank":"deprecated"}]}}'));
  AssertEquals('', ParseWikidataImage('{"error":{"code":"no-such-entity"}}'));
end;

procedure TTestArtistFinder.TheWikiSaysWhoMadeThePicture;
var
  Info: TPictureInfo;
begin
  AssertEquals('https://commons.wikimedia.org/w/api.php?action=query&titles=File%3AA%20%26%20B%2F1.jpg&prop=imageinfo' +
    '&iiprop=url%7Cextmetadata&iiurlwidth=960&iiextmetadatafilter=Artist%7CLicenseShortName%7CNonFree' +
    '&format=json&formatversion=2', PictureInfoUrl(WIKI_COMMONS, 'A & B/1.jpg', 960));
  AssertTrue(ParsePictureInfo(INFO_FREE, Info));
  AssertEquals('The version at the width asked for',
    'https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/The_Example_Quartet_2019.jpg/960px-The_Example_Quartet_2019.jpg', Info.Url);
  AssertEquals('https://commons.wikimedia.org/wiki/File:The_Example_Quartet_2019.jpg', Info.PageUrl);
  AssertEquals('Plain text', 'Ann Example & friends', Info.Author);
  AssertEquals('CC BY-SA 4.0', Info.Licence);
  AssertFalse(Info.NonFree);
  AssertTrue('The server of the smaller versions', ParsePictureInfo(StringReplace(INFO_FREE,
    'https://upload.wikimedia.org/wikipedia/commons/thumb/', 'https://thumb.wikimedia.org/wikipedia/commons/thumb/', []), Info));
  AssertEquals('https://thumb.wikimedia.org/', Copy(Info.Url, 1, 28));
  AssertTrue(ParsePictureInfo(INFO_NONFREE, Info));
  AssertTrue('Shown on the wiki as an exception', Info.NonFree);
  AssertEquals('', Info.Author);
  { a picture is fetched from the wikis' own server over https only }
  AssertFalse(ParsePictureInfo(StringReplace(INFO_NONFREE, 'https://upload.wikimedia.org/', 'http://upload.wikimedia.org/', []), Info));
  AssertFalse(ParsePictureInfo(StringReplace(INFO_NONFREE, 'https://upload.wikimedia.org/', 'https://elsewhere.example/', []), Info));
  AssertEquals('', Info.Url);
  { a page elsewhere is not kept as the page to open }
  AssertTrue(ParsePictureInfo(StringReplace(INFO_NONFREE, 'https://en.wikipedia.org/wiki/File:Logo.png',
    'https://elsewhere.example/File:Logo.png', []), Info));
  AssertEquals('', Info.PageUrl);
  { a file the wiki does not have }
  AssertFalse(ParsePictureInfo('{"query":{"pages":[{"title":"File:X.jpg","missing":true}]}}', Info));
  AssertFalse(ParsePictureInfo('{"query":{"pages":[]}}', Info));
  AssertFalse(ParsePictureInfo('not json', Info));
  AssertTrue(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:Bj%C3%B6rk_(2).jpg'));
  AssertFalse(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:'));
  AssertFalse(IsPicturePageUrl('https://commons.wikimedia.org/wiki/User:X'));
  AssertFalse(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:x.jpg?action=delete'));
  AssertFalse(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:x.jpg" calc'));
  AssertFalse(IsPicturePageUrl('file:///C:/Windows/x.exe'));
end;

procedure TTestArtistFinder.APictureAddressNamesItsFile;
begin
  AssertEquals('Bj' + #$C3#$B6 + 'rk 2019 (2).jpg',
    UploadUrlFileName('https://upload.wikimedia.org/wikipedia/commons/a/ab/Bj%C3%B6rk_2019_%282%29.jpg'));
  AssertEquals('The smaller version names the same file', 'Some Band.jpg',
    UploadUrlFileName('https://upload.wikimedia.org/wikipedia/commons/thumb/1/1f/Some_Band.jpg/330px-Some_Band.jpg'));
  AssertEquals('Logo.png', UploadUrlFileName('https://upload.wikimedia.org/wikipedia/en/c/c4/Logo.png?x=1'));
  { the smaller versions have a server of their own }
  AssertEquals('Anouar Brahem (01).JPG', UploadUrlFileName('https://thumb.wikimedia.org/wikipedia/commons/thumb/0/05/' +
    'Anouar_Brahem_%2801%29.JPG/960px-Anouar_Brahem_%2801%29.JPG?utm_source=commons.wikimedia.org'));
  AssertEquals('', UploadUrlFileName('https://thumb.wikimedia.org.example.com/wikipedia/commons/a/ab/X.jpg'));
  AssertEquals('', UploadUrlFileName('https://elsewhere.example/wikipedia/commons/a/ab/X.jpg'));
  AssertEquals('', UploadUrlFileName('http://upload.wikimedia.org/wikipedia/commons/a/ab/X.jpg'));
  AssertEquals('', UploadUrlFileName('https://upload.wikimedia.org/wikipedia/commons/X.jpg'));
  AssertEquals('', UploadUrlFileName('https://upload.wikimedia.org/math/a/ab/X.svg'));
  AssertEquals('', UploadUrlFileName(''));
end;

procedure TTestArtistFinder.ACreditIsOneShortLine;
var
  S: string;
begin
  AssertEquals('Ann Example', CleanCreditText('  <span class="x">Ann' + #10 + #9 + ' Example</span> '));
  AssertEquals('A < B & "C"', CleanCreditText('A &lt; B &amp; &quot;C&quot;'));
  AssertEquals('', CleanCreditText('<br/>'));
  AssertEquals('', CleanCreditText(''));
  S := CleanCreditText(StringOfChar('a', 200));
  AssertEquals(CREDIT_MAX_CHARS + 3, Length(S));
  AssertEquals('...', Copy(S, Length(S) - 2, 3));
  { never cut inside a character of several bytes }
  S := CleanCreditText(StringOfChar('a', CREDIT_MAX_CHARS - 1) + #$C3#$B6 + 'zzzz');
  AssertEquals(StringOfChar('a', CREDIT_MAX_CHARS - 1) + '...', S);
end;

procedure TTestArtistFinder.ThePictureOfAnItemIsFoundWithItsCredit;
var
  Info: TPictureInfo;
begin
  Answer('wbgetclaims&entity=Q12345', P18_ONE);
  Answer('commons.wikimedia.org/w/api.php', INFO_FREE);
  AssertTrue(FindItemPicture('Q12345', 960, @Fetch, Info));
  AssertEquals(2, FAsked.Count);
  AssertTrue(FAsked[1], Pos('titles=File%3AThe%20Example%20Quartet%202019.jpg', FAsked[1]) > 0);
  AssertTrue(FAsked[1], Pos('iiurlwidth=960', FAsked[1]) > 0);
  AssertEquals('Ann Example & friends', Info.Author);
  { what is no item is not asked about }
  FAsked.Clear;
  AssertFalse(FindItemPicture('Q1&x', 960, @Fetch, Info));
  AssertEquals(0, FAsked.Count);
  { an item without a picture }
  FParts.Clear;
  FAnswers.Clear;
  Answer('wbgetclaims', '{"claims":{}}');
  AssertFalse(FindItemPicture('Q12345', 960, @Fetch, Info));
  AssertEquals('The wiki is not asked without a file', 1, FAsked.Count);
  { the picture of an article, by its address: the wiki that has the file is asked }
  FAsked.Clear;
  FParts.Clear;
  FAnswers.Clear;
  Answer('commons.wikimedia.org/w/api.php', INFO_FREE);
  AssertTrue(FindUrlPicture('https://upload.wikimedia.org/wikipedia/commons/thumb/a/ab/The_Example_Quartet_2019.jpg/' +
    '330px-The_Example_Quartet_2019.jpg', 960, @Fetch, Info));
  AssertEquals(1, FAsked.Count);
  AssertTrue(FAsked[0], Pos('titles=File%3AThe%20Example%20Quartet%202019.jpg', FAsked[0]) > 0);
  FAsked.Clear;
  AssertFalse(FindUrlPicture('https://elsewhere.example/x.jpg', 960, @Fetch, Info));
  AssertEquals(0, FAsked.Count);
end;

{ not taken: a picture the wiki shows as an exception to copyright, and one
  without a page to point to }
procedure TTestArtistFinder.APictureThatMayNotBeShownIsNotTaken;
var
  Info: TPictureInfo;
begin
  Answer('en.wikipedia.org/w/api.php', INFO_NONFREE);
  AssertFalse(FindUrlPicture('https://upload.wikimedia.org/wikipedia/en/a/ab/Logo.png', 960, @Fetch, Info));
  AssertEquals(1, FAsked.Count);
  FParts.Clear;
  FAnswers.Clear;
  Answer('commons.wikimedia.org/w/api.php', StringReplace(INFO_FREE,
    'https://commons.wikimedia.org/wiki/File:The_Example_Quartet_2019.jpg', 'https://elsewhere.example/x', []));
  AssertFalse('No page to point to',
    FindUrlPicture('https://upload.wikimedia.org/wikipedia/commons/a/ab/The_Example_Quartet_2019.jpg', 960, @Fetch, Info));
  { no answer }
  FParts.Clear;
  FAnswers.Clear;
  AssertFalse(FindUrlPicture('https://upload.wikimedia.org/wikipedia/commons/a/ab/X.jpg', 960, @Fetch, Info));
end;

procedure TTestArtistFinder.TheCreditSurvivesItsFile;
var
  Info: TPictureInfo;
  Url, Author, Licence: string;
  FS: TFileStream;

  procedure Touch(const AName: string);
  begin
    FS := TFileStream.Create(FDir + AName, fmCreate);
    FS.Free;
  end;

begin
  AssertTrue(ParsePictureInfo(INFO_FREE, Info));
  { no picture: no credit, whatever the file says }
  SaveArtistPictureCredit(FDir, Info);
  AssertFalse(ArtistPictureCredit(FDir, Url, Author, Licence));
  Touch(FILE_ARTIST_IMAGE);
  try
    AssertTrue(ArtistPictureCredit(FDir, Url, Author, Licence));
    AssertEquals('https://commons.wikimedia.org/wiki/File:The_Example_Quartet_2019.jpg', Url);
    AssertEquals('Ann Example & friends', Author);
    AssertEquals('CC BY-SA 4.0', Licence);
    { the user's own picture has none }
    Touch(FILE_ARTIST_IMAGE_USER);
    AssertFalse(ArtistPictureCredit(FDir, Url, Author, Licence));
    SysUtils.DeleteFile(FDir + FILE_ARTIST_IMAGE_USER);
    { an address that is no file page of the wikis is never handed out }
    Info.PageUrl := 'https://elsewhere.example/x';
    SaveArtistPictureCredit(FDir, Info);
    AssertTrue(ArtistPictureCredit(FDir, Url, Author, Licence));
    AssertEquals('', Url);
    AssertEquals('Ann Example & friends', Author);
    { a picture saved without a credit }
    SysUtils.DeleteFile(FDir + FILE_ARTIST_IMAGE_SOURCE);
    AssertFalse(ArtistPictureCredit(FDir, Url, Author, Licence));
  finally
    SysUtils.DeleteFile(FDir + FILE_ARTIST_IMAGE);
    SysUtils.DeleteFile(FDir + FILE_ARTIST_IMAGE_USER);
    SysUtils.DeleteFile(FDir + FILE_ARTIST_IMAGE_SOURCE);
  end;
end;

procedure TTestArtistFinder.TheCreditLineNamesAuthorAndLicence;
begin
  AssertEquals('Picture: Ann Example (CC BY-SA 4.0)', PictureCreditLine('Ann Example', 'CC BY-SA 4.0'));
  AssertEquals('Picture: Ann Example', PictureCreditLine('Ann Example', ''));
  AssertEquals('Picture: Wikimedia Commons (Public domain)', PictureCreditLine('', 'Public domain'));
  AssertEquals('', PictureCreditLine('', ''));
end;

const
  ITEM_BOTH = '{"entities":{"Q12345":{"id":"Q12345","sitelinks":{' +
    '"enwiki":{"site":"enwiki","title":"The Example Quartet (band)"},' +
    '"nlwiki":{"site":"nlwiki","title":"The Example Quartet (kwartet)"}}}}}';
  ITEM_DUTCH = '{"entities":{"Q12345":{"id":"Q12345","sitelinks":{' +
    '"nlwiki":{"site":"nlwiki","title":"The Example Quartet (kwartet)"}}}}}';

procedure TTestArtistFinder.WithoutAnEnglishArticleTheOtherLanguageIsTaken;
var
  Ids: TArtistIds;
  Site: string;
begin
  Ids.MbId := ID_A;
  Ids.Item := 'Q12345';
  { both: the English one }
  Answer('ids=Q12345', ITEM_BOTH);
  AssertEquals('The Example Quartet (band)',
    FindArtistArticleIn('x', [], Ids, @Fetch, ['enwiki', 'nlwiki'], Site));
  AssertEquals('enwiki', Site);
  AssertEquals('One request for both wikis', 1, FAsked.Count);
  AssertTrue(FAsked[0], Pos('sitefilter=enwiki%7Cnlwiki&', FAsked[0]) > 0);
  { the order wanted decides, not the order of the answer }
  AssertEquals('The Example Quartet (kwartet)',
    FindArtistArticleIn('x', [], Ids, @Fetch, ['nlwiki', 'enwiki'], Site));
  AssertEquals('nlwiki', Site);
  { no English article }
  FAsked.Clear;
  FParts.Clear;
  FAnswers.Clear;
  Answer('ids=Q12345', ITEM_DUTCH);
  AssertEquals('The Example Quartet (kwartet)',
    FindArtistArticleIn('x', [], Ids, @Fetch, ['enwiki', 'nlwiki'], Site));
  AssertEquals('nlwiki', Site);
  { no second language on this PC: asked for English alone, nothing found }
  FAsked.Clear;
  AssertEquals('', FindArtistArticleIn('x', [], Ids, @Fetch, ['enwiki', ''], Site));
  AssertEquals('', Site);
  AssertTrue(FAsked[0], Pos('sitefilter=enwiki&', FAsked[0]) > 0);
  { no wiki at all: nothing is asked }
  FAsked.Clear;
  AssertEquals('', FindArtistArticleIn('x', [], Ids, @Fetch, ['', ''], Site));
  AssertEquals(0, FAsked.Count);
end;

procedure TTestArtistFinder.TheOtherLanguageIsThePcsUnlessEnglish;
var
  I, K: Integer;
begin
  WikiLanguageOverride := 'nl';
  AssertEquals('nl', OtherWikiLanguage);
  AssertEquals('nlwiki', WikiSiteOfLanguage(OtherWikiLanguage));
  WikiLanguageOverride := 'en';
  AssertEquals('English is asked anyway', '', OtherWikiLanguage);
  AssertEquals('', WikiSiteOfLanguage(OtherWikiLanguage));
  WikiLanguageOverride := 'nb';
  AssertEquals('no', OtherWikiLanguage);
  WikiLanguageOverride := '-';
  AssertEquals('', OtherWikiLanguage);
  WikiLanguageOverride := 'x/../y';
  AssertEquals('What is no language is none', '', OtherWikiLanguage);
  { the setting: a chosen language, none, or the automatic one }
  WikiLanguageOverride := 'nl';
  AssertEquals('de', OtherWikiLanguage('de'));
  AssertEquals('', OtherWikiLanguage('none'));
  AssertEquals('nl', OtherWikiLanguage('auto'));
  AssertEquals('nl', OtherWikiLanguage(''));
  AssertEquals('', OtherWikiLanguage('en'));
  AssertEquals('', OtherWikiLanguage('x/../y'));
  { every choice of the list is a language Wikipedia has a wiki for, each once }
  for I := 2 to High(ARTIST_LANG_OPTIONS) do
  begin
    AssertTrue(ARTIST_LANG_OPTIONS[I].DataStr, IsWikiLanguage(ARTIST_LANG_OPTIONS[I].DataStr));
    AssertEquals(ARTIST_LANG_OPTIONS[I].DataStr, ARTIST_LANG_OPTIONS[I].DataStr, OtherWikiLanguage(ARTIST_LANG_OPTIONS[I].DataStr));
    for K := 0 to I - 1 do
      AssertTrue(ARTIST_LANG_OPTIONS[I].DataStr, ARTIST_LANG_OPTIONS[I].DataStr <> ARTIST_LANG_OPTIONS[K].DataStr);
  end;
  AssertEquals('auto', ARTIST_LANG_OPTIONS[0].DataStr);
  AssertEquals('none', ARTIST_LANG_OPTIONS[1].DataStr);
  AssertTrue(IsWikiLanguage('nl'));
  AssertTrue(IsWikiLanguage('fil'));
  AssertFalse(IsWikiLanguage('n'));
  AssertFalse(IsWikiLanguage('NL'));
  AssertFalse(IsWikiLanguage('nl.x'));
  AssertFalse(IsWikiLanguage('abcd'));
  AssertEquals('nl', LanguageOfWikiSite('nlwiki'));
  AssertEquals('', LanguageOfWikiSite('commonswiki'));
  AssertEquals('', LanguageOfWikiSite('wiki'));
  AssertEquals('', LanguageOfWikiSite('nlwikiquote'));
end;

procedure TTestArtistFinder.AnArticleAddressNamesItsLanguage;
begin
  AssertEquals('https://nl.wikipedia.org/wiki/Yes_%28band%29', WikipediaPageUrl('Yes (band)', 'nl'));
  AssertEquals('https://en.wikipedia.org/wiki/Yes_%28band%29', WikipediaPageUrl('Yes (band)'));
  AssertEquals('', WikipediaPageUrl('Yes', 'evil.example/x'));
  AssertEquals('nl', WikipediaLanguageOfUrl('https://nl.wikipedia.org/wiki/Yes_%28band%29'));
  AssertEquals('en', WikipediaLanguageOfUrl('https://en.wikipedia.org/wiki/AC%2FDC'));
  AssertEquals('', WikipediaLanguageOfUrl('http://nl.wikipedia.org/wiki/Yes'));
  AssertEquals('', WikipediaLanguageOfUrl('https://nl.wikipedia.org/wiki/'));
  AssertEquals('', WikipediaLanguageOfUrl('https://nl.wikipedia.org.example.com/wiki/Yes'));
  AssertEquals('', WikipediaLanguageOfUrl('https://evil.example/x.wikipedia.org/wiki/Yes'));
  AssertEquals('', WikipediaLanguageOfUrl('https://nl.wikipedia.org/wiki/Yes" & calc'));
  AssertEquals('', WikipediaLanguageOfUrl('https://commons.wikipedia.org/wiki/Yes'));
end;

{ the line under the text: plain for the English article, with the language's
  name for another }
procedure TTestArtistFinder.TheSourceLineNamesTheLanguage;
var
  Url: string;
  FS: TFileStream;
  L: TStringList;
begin
  AssertEquals('Source: Wikipedia (CC BY-SA 4.0)', BioSourceLine('https://en.wikipedia.org/wiki/Yes'));
  AssertEquals('Source: Wikipedia in Dutch (CC BY-SA 4.0)', BioSourceLine('https://nl.wikipedia.org/wiki/Yes'));
  AssertEquals('Source: Wikipedia in German (CC BY-SA 4.0)', BioSourceLine('https://de.wikipedia.org/wiki/Yes'));
  AssertEquals('Dutch', LanguageEnglishName('nl'));
  AssertEquals('Norwegian', LanguageEnglishName('no'));
  AssertEquals('A language Windows does not know: its code', 'QQQ', LanguageEnglishName('qqq'));
  { a saved text from a Dutch article is credited to Wikipedia, with its address }
  FS := TFileStream.Create(FDir + FILE_ARTIST_BIO, fmCreate);
  FS.Free;
  L := TStringList.Create;
  try
    L.Text := 'https://nl.wikipedia.org/wiki/Maya_Fridman';
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsWikipedia), Ord(ArtistBioSource(FDir, Url)));
    AssertEquals('https://nl.wikipedia.org/wiki/Maya_Fridman', Url);
    { an address elsewhere is never handed out }
    L.Text := 'https://nl.wikipedia.org.example.com/wiki/Maya_Fridman';
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsNone), Ord(ArtistBioSource(FDir, Url)));
    AssertEquals('', Url);
  finally
    L.Free;
    SysUtils.DeleteFile(FDir + FILE_ARTIST_BIO);
    SysUtils.DeleteFile(FDir + FILE_ARTIST_BIO_SOURCE);
  end;
end;

{ the address of a picture says which wiki keeps the file: Commons and the
  English Wikipedia are asked for their own, a file another wiki keeps for
  itself is not taken - under the same name another wiki may hold another
  picture }
procedure TTestArtistFinder.APictureIsAskedOfTheWikiThatHasIt;
var
  Info: TPictureInfo;
begin
  Answer('commons.wikimedia.org/w/api.php', INFO_FREE);
  Answer('en.wikipedia.org/w/api.php', INFO_FREE);
  AssertTrue(FindUrlPicture('https://upload.wikimedia.org/wikipedia/commons/a/ab/The_Example_Quartet_2019.jpg',
    960, @Fetch, Info));
  AssertEquals(1, FAsked.Count);
  AssertTrue(FAsked[0], Pos('https://commons.wikimedia.org/w/api.php', FAsked[0]) = 1);
  FAsked.Clear;
  AssertTrue(FindUrlPicture('https://thumb.wikimedia.org/wikipedia/en/thumb/a/ab/The_Example_Quartet_2019.jpg/' +
    '330px-The_Example_Quartet_2019.jpg', 960, @Fetch, Info));
  AssertTrue(FAsked[0], Pos('https://en.wikipedia.org/w/api.php', FAsked[0]) = 1);
  FAsked.Clear;
  AssertFalse('A file the German Wikipedia keeps for itself',
    FindUrlPicture('https://upload.wikimedia.org/wikipedia/de/a/ab/The_Example_Quartet_2019.jpg', 960, @Fetch, Info));
  AssertEquals('Nothing is asked for it', 0, FAsked.Count);
  AssertFalse(FindUrlPicture('https://upload.wikimedia.org/wikipedia/nl/thumb/a/ab/X.jpg/330px-X.jpg', 960, @Fetch, Info));
  AssertEquals(0, FAsked.Count);
end;

{ Commons holds free pictures only; a file a Wikipedia keeps for itself is
  often shown there as an exception, so it is taken only when the wiki names
  its licence }
procedure TTestArtistFinder.AFileOutsideCommonsNeedsItsLicenceNamed;
const
  LOCAL_BARE = '{"query":{"pages":[{"title":"File:Cover.jpg","imageinfo":[{' +
    '"url":"https://upload.wikimedia.org/wikipedia/en/a/ab/Cover.jpg",' +
    '"descriptionurl":"https://en.wikipedia.org/wiki/File:Cover.jpg"}]}]}}';
  LOCAL_FREE = '{"query":{"pages":[{"title":"File:Band.jpg","imageinfo":[{' +
    '"url":"https://upload.wikimedia.org/wikipedia/en/a/ab/Band.jpg",' +
    '"descriptionurl":"https://en.wikipedia.org/wiki/File:Band.jpg",' +
    '"extmetadata":{"LicenseShortName":{"value":"CC BY 2.0"}}}]}]}}';
var
  Info: TPictureInfo;
begin
  Answer('titles=File%3ACover.jpg', LOCAL_BARE);
  Answer('titles=File%3ABand.jpg', LOCAL_FREE);
  AssertFalse('No licence named', FindUrlPicture('https://upload.wikimedia.org/wikipedia/en/a/ab/Cover.jpg', 960, @Fetch, Info));
  AssertTrue('Its licence named', FindUrlPicture('https://upload.wikimedia.org/wikipedia/en/a/ab/Band.jpg', 960, @Fetch, Info));
  AssertEquals('CC BY 2.0', Info.Licence);
end;

procedure TTestArtistFinder.TextFromAnAnswerIsShownAsText;
begin
  { a "<" that opens no tag is a character }
  AssertEquals('Me < You', CleanCreditText('Me < You'));
  AssertEquals('1 < 2 and Ann', CleanCreditText('1 < 2 and <b>Ann</b>'));
  AssertEquals('a > b', CleanCreditText('a > b'));
  { a description is text: nothing is taken for markup }
  AssertEquals('band formed in 1990 <with members of X', ParseWikidataDescription(
    '{"entities":{"Q1":{"descriptions":{"en":{"value":"band formed in 1990 <with members of X"}}}}}'));
  AssertEquals('rock &amp; roll band', ParseWikidataDescription(
    '{"entities":{"Q1":{"descriptions":{"en":{"value":"rock &amp; roll\tband"}}}}}'));
  { characters that show nothing, or turn the text round, are left out }
  AssertEquals('singerregnis', ParseWikidataDescription(
    '{"entities":{"Q1":{"descriptions":{"en":{"value":"singer' + #$E2#$80#$AE + 'regnis"}}}}}'));
  AssertEquals('ab', CleanCreditText('a' + #$C2#$85 + #127 + #$E2#$81#$A6 + 'b'));
  { other characters of several bytes stay }
  AssertEquals('Bj' + #$C3#$B6 + 'rk ' + #$E2#$80#$93 + ' x', CleanCreditText('Bj' + #$C3#$B6 + 'rk ' + #$E2#$80#$93 + ' x'));
  { a file page as the wiki writes it: these three are not encoded }
  AssertTrue(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:Singer_@_Festival;_2019_$.jpg'));
  AssertFalse(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:x.jpg#top'));
  AssertFalse(IsPicturePageUrl('https://commons.wikimedia.org/wiki/File:x.jpg&y'));
end;

procedure TTestArtistFinder.AHugeAnswerNamesAFewArtists;
var
  S: string;
  I: Integer;
  Ids: TStringArray;
begin
  S := '{"release-groups":[{"title":"x","artist-credit":[';
  for I := 1 to 3000 do
  begin
    if I > 1 then S := S + ',';
    S := S + '{"artist":{"id":"' + ID_A + '"}}';
  end;
  S := S + ']}]}';
  Ids := ParseMbAlbumArtists(S);
  AssertTrue('Some', Length(Ids) >= 25);
  AssertTrue(Format('Not all %d', [Length(Ids)]), Length(Ids) <= 500);
end;

{ three languages Windows names otherwise than Wikipedia names their wiki }
procedure TTestArtistFinder.AWindowsLanguageIsNamedAsItsWiki;
begin
  AssertEquals('tl', PickOtherLanguage(['fil-PH', 'es-ES']));
  AssertEquals('als', PickOtherLanguage(['gsw-CH']));
  AssertEquals('No wiki of that name: the next language', 'fr', PickOtherLanguage(['yue-HK', 'fr-FR']));
end;

{ a source file that is there and names no page of the wikis gives no line -
  never the name of another source; an article address may be long }
procedure TTestArtistFinder.ASourceThatIsNoPageGivesNoLine;
var
  Url, Long: string;
  FS: TFileStream;
  L: TStringList;
begin
  FS := TFileStream.Create(FDir + FILE_ARTIST_BIO, fmCreate);
  FS.Free;
  L := TStringList.Create;
  try
    AssertEquals('No source file: Last.fm', Ord(bsLastFm), Ord(ArtistBioSource(FDir, Url)));
    L.Text := 'https://example.com/wiki/Yes';
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsNone), Ord(ArtistBioSource(FDir, Url)));
    AssertEquals('', Url);
    L.Text := '';
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsNone), Ord(ArtistBioSource(FDir, Url)));
    { a title of 80 Cyrillic letters is 160 bytes and 960 characters once encoded }
    Long := 'https://ru.wikipedia.org/wiki/';
    while Length(Long) < 990 do Long := Long + '%D0%91';
    L.Text := Long;
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsWikipedia), Ord(ArtistBioSource(FDir, Url)));
    AssertEquals(Long, Url);
    AssertEquals('ru', WikipediaLanguageOfUrl(Long));
    AssertEquals('But not without end', '', WikipediaLanguageOfUrl(Long + StringOfChar('a', 2000)));
  finally
    L.Free;
    SysUtils.DeleteFile(FDir + FILE_ARTIST_BIO);
    SysUtils.DeleteFile(FDir + FILE_ARTIST_BIO_SOURCE);
  end;
end;

{ an article that was found and only could not be fetched this time is not
  replaced by the one line }
procedure TTestArtistFinder.TheDescriptionStandsInOnlyWithoutAnArticle;
begin
  AssertTrue('No article anywhere', DescriptionStandsIn('', 'Russian cellist', 'Q114787893'));
  AssertFalse('An article is known', DescriptionStandsIn('Maya Fridman', 'Russian cellist', 'Q114787893'));
  AssertFalse('No description', DescriptionStandsIn('', '  ', 'Q1'));
  AssertFalse('No item to name as the source', DescriptionStandsIn('', 'Russian cellist', ''));
  AssertFalse(DescriptionStandsIn('', 'Russian cellist', 'Q1&x'));
end;

{ "not found" is an answer; no answer at all, or the server's word that it
  cannot answer now, is none - such a lookup is not remembered as empty }
procedure TTestArtistFinder.ARequestWithoutAnAnswerIsToldFromNotFound;
begin
  AssertFalse('Answered', RequestWentUnanswered(True, 200));
  AssertFalse('Not found is an answer', RequestWentUnanswered(True, 404));
  AssertFalse(RequestWentUnanswered(True, 400));
  AssertTrue('No connection', RequestWentUnanswered(False, 0));
  AssertTrue(RequestWentUnanswered(False, 200));
  AssertTrue('Nothing came', RequestWentUnanswered(True, 0));
  AssertTrue('Busy', RequestWentUnanswered(True, 503));
  AssertTrue('Asked too often', RequestWentUnanswered(True, 429));
  AssertTrue(RequestWentUnanswered(True, 500));
end;

procedure TTestArtistFinder.AnEmptyLookupIsRememberedPerLanguage;
var
  T: string;
begin
  ForgetEmptyArtistLookups;
  try
    NoteArtistLookupEmpty('Some Band', '', ERR_BIO_NOT_FOUND, '');
    AssertTrue('Without a second language', ArtistLookupWasEmpty('Some Band', '', T, ''));
    AssertFalse('In Dutch there may be an article', ArtistLookupWasEmpty('Some Band', '', T, 'nl'));
    NoteArtistLookupEmpty('Some Band', '', ERR_BIO_NOT_FOUND, 'nl');
    AssertTrue(ArtistLookupWasEmpty('Some Band', '', T, 'nl'));
    AssertFalse(ArtistLookupWasEmpty('Some Band', '', T, 'de'));
    AssertTrue('The first one is still known', ArtistLookupWasEmpty('Some Band', '', T));
  finally
    ForgetEmptyArtistLookups;
  end;
end;

procedure TTestArtistFinder.TheFirstLanguageThatIsNotEnglishIsTaken;
begin
  { an English Windows in the Netherlands: display, list, format, country }
  AssertEquals('nl', PickOtherLanguage(['en', 'en-US', 'en-US', 'nl']));
  { the display language first }
  AssertEquals('de', PickOtherLanguage(['de', 'en-US', 'nl-NL', 'fr']));
  { a second preferred language before the regional format }
  AssertEquals('fr', PickOtherLanguage(['en', 'en-GB', 'fr-BE', 'nl-BE', 'nl']));
  AssertEquals('Region and script are left out', 'zh', PickOtherLanguage(['zh-Hans-CN']));
  AssertEquals('pt', PickOtherLanguage(['en_US', 'pt_BR']));
  AssertEquals('Both written forms of Norwegian', 'no', PickOtherLanguage(['nn-NO']));
  AssertEquals('no', PickOtherLanguage(['NB']));
  AssertEquals('English everywhere: none', '', PickOtherLanguage(['en', 'en-US', 'EN-gb', '']));
  AssertEquals('', PickOtherLanguage([]));
  AssertEquals('What is no language is passed over', 'sv', PickOtherLanguage(['x/../y', '12', 'abcd-EF', 'sv-SE']));
  AssertEquals('nl', LanguageOfCountry('NL'));
  AssertEquals('nl', LanguageOfCountry(' be '));
  AssertEquals('pt', LanguageOfCountry('BR'));
  AssertEquals('An English-speaking country', '', LanguageOfCountry('US'));
  AssertEquals('', LanguageOfCountry('GB'));
  AssertEquals('', LanguageOfCountry('NLD'));
  AssertEquals('', LanguageOfCountry(''));
end;

{ whatever this PC is set to: a short list of language names, and a choice
  that is a language or none }
procedure TTestArtistFinder.WindowsNamesItsLanguages;
var
  L: TStringArray;
  I: Integer;
  Picked: string;
begin
  L := WindowsLanguages;
  AssertTrue('At least the display language', Length(L) >= 1);
  AssertTrue(Length(L) <= 20);
  for I := 0 to High(L) do
  begin
    AssertTrue(L[I], (Length(L[I]) >= 2) and (Length(L[I]) <= 40));
    AssertEquals(L[I], 0, Pos(#0, L[I]));
  end;
  WikiLanguageOverride := '';
  Picked := OtherWikiLanguage('auto');
  AssertTrue(Picked, (Picked = '') or IsWikiLanguage(Picked));
  AssertTrue('Never English', Picked <> 'en');
  AssertEquals('The same as picking from the list', PickOtherLanguage(L), Picked);
end;

const
  ITEM_DESC = '{"entities":{"Q12345":{"id":"Q12345","descriptions":{"en":{"language":"en",' +
    '"value":"made-up <b>chamber</b> jazz  quartet"}},"sitelinks":{}}},"success":1}';

procedure TTestArtistFinder.AnArtistWithoutAnArticleHasOneLine;
var
  Ids: TArtistIds;
  Site, Desc, Url: string;
  FS: TFileStream;
  L: TStringList;
begin
  AssertEquals('One plain line; it is text, so what looks like markup stays', 'made-up <b>chamber</b> jazz quartet',
    ParseWikidataDescription(ITEM_DESC));
  AssertEquals('', ParseWikidataDescription(ITEM_12345));
  AssertEquals('', ParseWikidataDescription('{"entities":{"Q1":{"descriptions":{"nl":{"value":"x"}}}}}'));
  AssertEquals('', ParseWikidataDescription('not json'));
  AssertEquals('A text too long to be a description is none', '',
    ParseWikidataDescription('{"entities":{"Q1":{"descriptions":{"en":{"value":"' + StringOfChar('a', 400) + '"}}}}}'));
  { the path hands it out, with or without an article }
  Ids.MbId := ID_A;
  Ids.Item := 'Q12345';
  Answer('ids=Q12345', ITEM_DESC);
  AssertEquals('', FindArtistArticleEx('x', [], Ids, @Fetch, ['enwiki', 'nlwiki'], Site, Desc));
  AssertEquals('made-up <b>chamber</b> jazz quartet', Desc);
  AssertEquals(1, FAsked.Count);
  AssertTrue('Asked in the same request', Pos('props=sitelinks%7Cdescriptions&languages=en&', FAsked[0]) > 0);
  { as the text shown }
  AssertEquals('Made-up chamber jazz quartet.', ArtistDescriptionText('made-up chamber jazz quartet'));
  AssertEquals('Already a sentence.', ArtistDescriptionText(' Already a sentence. '));
  AssertEquals('', ArtistDescriptionText('  '));
  { its source is the item's page, and nothing else is taken for one }
  AssertEquals('https://www.wikidata.org/wiki/Q12345', WikidataItemUrl('Q12345'));
  AssertEquals('', WikidataItemUrl('Q1&x'));
  AssertEquals('Q12345', WikidataItemOfUrl('https://www.wikidata.org/wiki/Q12345'));
  AssertEquals('', WikidataItemOfUrl('https://www.wikidata.org/wiki/Q12345?action=edit'));
  AssertEquals('', WikidataItemOfUrl('https://www.wikidata.org.example.com/wiki/Q12345'));
  AssertEquals('', WikidataItemOfUrl('http://www.wikidata.org/wiki/Q12345'));
  FS := TFileStream.Create(FDir + FILE_ARTIST_BIO, fmCreate);
  FS.Free;
  L := TStringList.Create;
  try
    L.Text := 'https://www.wikidata.org/wiki/Q12345';
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsWikidata), Ord(ArtistBioSource(FDir, Url)));
    AssertEquals('https://www.wikidata.org/wiki/Q12345', Url);
    L.Text := 'https://www.wikidata.org/wiki/Special:Search';
    L.SaveToFile(FDir + FILE_ARTIST_BIO_SOURCE);
    AssertEquals(Ord(bsNone), Ord(ArtistBioSource(FDir, Url)));
  finally
    L.Free;
    SysUtils.DeleteFile(FDir + FILE_ARTIST_BIO);
    SysUtils.DeleteFile(FDir + FILE_ARTIST_BIO_SOURCE);
  end;
end;

{ asks the real services through curl, a request to MusicBrainz at most
  every 1.2 s }
function TTestArtistFinder.LiveFetch(const AUrl: string): string;
var
  Tries: Integer;
begin
  Result := '';
  FAsked.Add(AUrl);
  if IsMusicBrainzUrl(AUrl) then Sleep(1200);
  RunCommand('curl.exe', ['-s', '-m', '20', '-A', HttpUserAgent, AUrl], Result, [poNoConsole]);
  Tries := 0;
  while IsMusicBrainzUrl(AUrl) and (Pos('currently busy', Result) > 0) and (Tries < 4) do
  begin
    Inc(Tries);
    Sleep(3000);
    RunCommand('curl.exe', ['-s', '-m', '20', '-A', HttpUserAgent, AUrl], Result, [poNoConsole]);
  end;
  if Tries > 0 then WriteLn('LIVE   (MusicBrainz was busy, asked ', Tries + 1, ' times)');
end;

{ Only with AULUMIC_FINDER_LIVE set to lines "name|album|expected title"
  separated by ";": the path against the real services. Without it the test
  does nothing, so a test run never needs the internet. }
procedure TTestArtistFinder.TheRealServicesWhenAsked;
var
  Cases, Parts: TStringList;
  I: Integer;
  Ids: TArtistIds;
  Title: string;
  Pic: TPictureInfo;
begin
  if GetEnvironmentVariable('AULUMIC_FINDER_LIVE') = '' then Exit;
  Cases := TStringList.Create;
  Parts := TStringList.Create;
  try
    Cases.Delimiter := ';';
    Cases.StrictDelimiter := True;
    Cases.DelimitedText := UTF8Encode(GetEnvironmentVariable(UnicodeString('AULUMIC_FINDER_LIVE')));
    Parts.Delimiter := '|';
    Parts.StrictDelimiter := True;
    for I := 0 to Cases.Count - 1 do
    begin
      Parts.DelimitedText := Cases[I];
      while Parts.Count < 3 do Parts.Add('');
      Ids.MbId := '';
      Ids.Item := '';
      FAsked.Clear;
      Title := FindArtistArticle(Parts[0], [Parts[1]], Ids, @LiveFetch, 'enwiki');
      WriteLn(Format('LIVE %s | %s -> "%s" (%s, %s; %d requests)',
        [Parts[0], Parts[1], Title, Ids.MbId, Ids.Item, FAsked.Count]));
      if FindItemPicture(Ids.Item, 960, @LiveFetch, Pic) then
        WriteLn('LIVE   picture: ', PictureCreditLine(Pic.Author, Pic.Licence), '  ', Pic.PageUrl, '  ', Copy(Pic.Url, 1, 90))
      else
        WriteLn('LIVE   no picture of the item');
      AssertEquals(Parts[0], Parts[2], Title);
    end;
  finally
    Parts.Free;
    Cases.Free;
  end;
end;

procedure TTestArtistFinder.WorkerAnswer(const AArtistName, ABioText, AImagePath: string);
begin
  Inc(FWorkerAnswers);
  FWorkerBio := ABioText;
  FWorkerImage := AImagePath;
end;

{ Only with AULUMIC_WORKER_LIVE set to "name|album": the program's own worker
  against the real services, into a scratch folder - the requests, the
  picture's download and what is kept beside it. }
procedure TTestArtistFinder.TheRealWorkerWhenAsked;
var
  W: TLastFmWorker;
  Parts: TStringList;
  Was, Dir, Url, Author, Licence: string;
  T0: QWord;
  Ids: TArtistIds;
  Albums: TStringArray;
begin
  if GetEnvironmentVariable('AULUMIC_WORKER_LIVE') = '' then Exit;
  Parts := TStringList.Create;
  Was := AppMusicInfoDir;
  AppMusicInfoDir := FDir + 'MusicInfo' + DirectorySeparator;
  W := TLastFmWorker.Create(@WorkerAnswer);
  try
    Parts.Delimiter := '|';
    Parts.StrictDelimiter := True;
    Parts.DelimitedText := UTF8Encode(GetEnvironmentVariable(UnicodeString('AULUMIC_WORKER_LIVE')));
    while Parts.Count < 3 do Parts.Add('');
    Albums := nil;
    if Parts[1] <> '' then
    begin
      SetLength(Albums, 1);
      Albums[0] := Parts[1];
    end;
    { a third part: the PC's language for this run }
    if Parts[2] <> '' then WikiLanguageOverride := Parts[2];
    FWorkerAnswers := 0;
    T0 := GetTickCount64;
    W.RequestArtist(Parts[0], True, Albums);
    { the text comes first, then the answer with the picture }
    while (GetTickCount64 - T0 < 90000) and ((FWorkerAnswers < 2) and not ((FWorkerAnswers = 1) and (GetTickCount64 - T0 > 60000))) do
    begin
      CheckSynchronize(100);
      if (FWorkerAnswers = 1) and (FWorkerImage <> '') then Break;
    end;
    Dir := ResolveArtistCacheDir(Parts[0]);
    Ids := LoadArtistIds(Dir);
    WriteLn(Format('WORKER %s: %d answers in %d ms; text %d characters ("%s..."); picture "%s"',
      [Parts[0], FWorkerAnswers, Integer(GetTickCount64 - T0), Length(FWorkerBio), Copy(FWorkerBio, 1, 60),
       ExtractFileName(FWorkerImage)]));
    WriteLn('WORKER   ids: ', Ids.MbId, ' ', Ids.Item);
    if ArtistPictureCredit(Dir, Url, Author, Licence) then
      WriteLn('WORKER   credit: ', PictureCreditLine(Author, Licence), '  ', Url)
    else
      WriteLn('WORKER   no credit kept');
    case ArtistBioSource(Dir, Url) of
      bsWikipedia: WriteLn('WORKER   ', BioSourceLine(Url), '  ', Url);
      bsWikidata: WriteLn('WORKER   Source: Wikidata  ', Url);
    end;
    WriteLn('WORKER   second language used: "', OtherWikiLanguage(Parts[2]), '"; this PC by itself: "', PickOtherLanguage(WindowsLanguages), '"');
  finally
    W.Free;
    AppMusicInfoDir := Was;
    Parts.Free;
  end;
end;

initialization
  RegisterTest(TTestArtistFinder);

end.
