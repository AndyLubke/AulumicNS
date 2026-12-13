unit TestArtistSource;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestArtistSource
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The biography of Artist Info from Wikipedia without the network: what the
  answer of the page query gives (the introduction as paragraphs, the title,
  the Wikidata item; a missing page, a disambiguation page, a stub), the
  address of an article, and which source a saved biography is credited to.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uLastFmScraper, uAppConsts, uAppStrings;

type
  TTestArtistSource = class(TTestCase)
  private
    FDir: string;
    procedure WriteText(const AName, AText: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheIntroductionComesAsParagraphs;
    procedure AMissingPageGivesNothing;
    procedure ADisambiguationPageIsToldApart;
    procedure AStubOrBrokenAnswerGivesNothing;
    procedure LastFmAnswersAreToldApart;
    procedure AnArticleAddressIsEncoded;
    procedure ADownloadedTextWithoutASourceFileIsLastFm;
    procedure ATextWithAnArticleAddressIsWikipedia;
    procedure TheOwnTextHasNoSource;
    procedure OnlyAnArticleAddressIsOpened;
    procedure APictureIsOnlyFetchedOverHttps;
    procedure AnEmptyLookupIsRememberedForAWhile;
    procedure ADeeplyNestedAnswerGivesNothing;
    procedure NestingBehindASingleQuotedTextIsRefused;
  end;

implementation

const
  PAGE = '{"batchcomplete":true,"query":{"pages":[{"pageid":7,"ns":0,"title":"The Example Quartet",' +
         '"extract":"The Example Quartet is a made-up band of four players.\nIt has recorded ' +
         'three albums.\n\n","pageprops":{"wikibase_item":"Q12345"}}]}}';

procedure TTestArtistSource.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) +
    Format('AulumicNSTest_source_%d', [GetProcessID]) + DirectorySeparator;
  ForceDirectories(FDir);
end;

procedure TTestArtistSource.TearDown;
begin
  DeleteFile(FDir + FILE_ARTIST_BIO);
  DeleteFile(FDir + FILE_ARTIST_BIO_USER);
  DeleteFile(FDir + FILE_ARTIST_BIO_SOURCE);
  RemoveDir(ExcludeTrailingPathDelimiter(FDir));
end;

procedure TTestArtistSource.WriteText(const AName, AText: string);
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.Text := AText;
    SL.SaveToFile(FDir + AName);
  finally
    SL.Free;
  end;
end;

procedure TTestArtistSource.TheIntroductionComesAsParagraphs;
var
  Text, Title, Item: string;
  Dis: Boolean;
begin
  AssertTrue('A page with a text', ParseWikipediaIntro(PAGE, Text, Title, Item, Dis));
  AssertEquals('The Example Quartet', Title);
  AssertEquals('Q12345', Item);
  AssertFalse(Dis);
  AssertEquals('The Example Quartet is a made-up band of four players.' + LineEnding + LineEnding +
    'It has recorded three albums.', Text);
end;

procedure TTestArtistSource.AMissingPageGivesNothing;
var
  Text, Title, Item: string;
  Dis: Boolean;
begin
  AssertFalse(ParseWikipediaIntro(
    '{"batchcomplete":true,"query":{"pages":[{"ns":0,"title":"Nobody At All","missing":true}]}}',
    Text, Title, Item, Dis));
  AssertEquals('', Text);
  AssertFalse('A missing page is no disambiguation page', Dis);
end;

procedure TTestArtistSource.ADisambiguationPageIsToldApart;
var
  Text, Title, Item: string;
  Dis: Boolean;
begin
  AssertFalse(ParseWikipediaIntro(
    '{"query":{"pages":[{"pageid":9,"title":"Example","extract":"Example may refer to several ' +
    'things, people and places with this name.","pageprops":{"disambiguation":"","wikibase_item":"Q9"}}]}}',
    Text, Title, Item, Dis));
  AssertTrue(Dis);
  AssertEquals('', Text);
end;

procedure TTestArtistSource.AStubOrBrokenAnswerGivesNothing;
var
  Text, Title, Item: string;
  Dis: Boolean;
begin
  AssertFalse('A line too short for a biography', ParseWikipediaIntro(
    '{"query":{"pages":[{"pageid":3,"title":"Short","extract":"A band."}]}}', Text, Title, Item, Dis));
  AssertFalse('No extract', ParseWikipediaIntro(
    '{"query":{"pages":[{"pageid":3,"title":"Short"}]}}', Text, Title, Item, Dis));
  AssertFalse('Not JSON', ParseWikipediaIntro('<html>error</html>', Text, Title, Item, Dis));
  AssertFalse('Cut off', ParseWikipediaIntro('{"query":{"pages":[{"pageid":3,"tit', Text, Title, Item, Dis));
  AssertFalse('Empty', ParseWikipediaIntro('', Text, Title, Item, Dis));
  AssertFalse('No pages', ParseWikipediaIntro('{"query":{"pages":[]}}', Text, Title, Item, Dis));
end;

procedure TTestArtistSource.LastFmAnswersAreToldApart;
var
  Err: string;
begin
  AssertEquals('A biography', 'A band from Leeds.', ParseLastFmBio(
    '{"artist":{"name":"X","bio":{"content":"A band from <b>Leeds</b>."}}}', Err));
  AssertEquals('', Err);

  AssertEquals('', ParseLastFmBio(
    '{"error":6,"message":"The artist you supplied could not be found"}', Err));
  AssertEquals('An unknown artist', ERR_BIO_NOT_FOUND, Err);

  AssertEquals('', ParseLastFmBio('{"artist":{"name":"X","bio":{"content":"  "}}}', Err));
  AssertEquals('A known artist without a text', ERR_BIO_NOT_FOUND, Err);
  AssertEquals('', ParseLastFmBio('{"artist":{"name":"X"}}', Err));
  AssertEquals('No bio at all', ERR_BIO_NOT_FOUND, Err);

  AssertEquals('', ParseLastFmBio('{"error":10,"message":"Invalid API key"}', Err));
  AssertEquals('An invalid key', ERR_LASTFM_KEY_REJECTED, Err);
  AssertEquals('', ParseLastFmBio('{"error":26,"message":"Suspended API key"}', Err));
  AssertEquals('A blocked key', ERR_LASTFM_KEY_REJECTED, Err);
  AssertEquals('', ParseLastFmBio('{"error":33,"message":"This method requires a Pro subscription"}', Err));
  AssertEquals('A key without Pro', ERR_LASTFM_NEEDS_PRO, Err);

  AssertEquals('', ParseLastFmBio('{"error":29,"message":"Rate limit exceeded"}', Err));
  AssertEquals('Another error keeps its text', ERR_LASTFM_API_PREFIX + 'Rate limit exceeded', Err);
  AssertEquals('', ParseLastFmBio('{"error":8}', Err));
  AssertEquals('An error without a text', ERR_LASTFM_GENERIC, Err);

  AssertEquals('', ParseLastFmBio('<html>error</html>', Err));
  AssertEquals('Not JSON', 1, Pos(ERR_LASTFM_PARSE_PREFIX, Err));
end;

procedure TTestArtistSource.AnArticleAddressIsEncoded;
begin
  AssertEquals('https://en.wikipedia.org/wiki/Yes_%28band%29', WikipediaPageUrl('Yes (band)'));
  AssertEquals('https://en.wikipedia.org/wiki/AC%2FDC', WikipediaPageUrl('AC/DC'));
  AssertEquals('', WikipediaPageUrl('  '));
  AssertEquals('https://www.last.fm/music/Maya%20Fridman', LastFmArtistUrl('Maya Fridman (cello); Someone Else'));
end;

procedure TTestArtistSource.ADownloadedTextWithoutASourceFileIsLastFm;
var
  Url: string;
begin
  AssertTrue('No biography, no source', ArtistBioSource(FDir, Url) = bsNone);
  WriteText(FILE_ARTIST_BIO, 'A text.');
  AssertTrue(ArtistBioSource(FDir, Url) = bsLastFm);
  AssertEquals('', Url);
end;

procedure TTestArtistSource.ATextWithAnArticleAddressIsWikipedia;
var
  Url: string;
begin
  WriteText(FILE_ARTIST_BIO, 'A text.');
  WriteText(FILE_ARTIST_BIO_SOURCE, WikipediaPageUrl('Yes (band)'));
  AssertTrue(ArtistBioSource(FDir, Url) = bsWikipedia);
  AssertEquals('https://en.wikipedia.org/wiki/Yes_%28band%29', Url);
end;

procedure TTestArtistSource.TheOwnTextHasNoSource;
var
  Url: string;
begin
  WriteText(FILE_ARTIST_BIO, 'My own text.');
  WriteText(FILE_ARTIST_BIO_SOURCE, WikipediaPageUrl('Yes (band)'));
  WriteText(FILE_ARTIST_BIO_USER, '');
  AssertTrue(ArtistBioSource(FDir, Url) = bsNone);
  AssertEquals('', Url);
end;

{ The address of an artist picture comes out of a web answer: it is fetched
  over https only - an http address is asked for over https, anything else
  not at all }
procedure TTestArtistSource.APictureIsOnlyFetchedOverHttps;
begin
  AssertEquals('https as it is', 'https://upload.wikimedia.org/a.jpg',
    SecurePictureUrl('https://upload.wikimedia.org/a.jpg'));
  AssertEquals('http becomes https', 'https://www.theaudiodb.com/images/a.jpg',
    SecurePictureUrl('http://www.theaudiodb.com/images/a.jpg'));
  AssertEquals('HTTP in capitals too', 'https://www.theaudiodb.com/a.jpg',
    SecurePictureUrl('HTTP://www.theaudiodb.com/a.jpg'));
  AssertEquals('no other scheme', '', SecurePictureUrl('ftp://host/a.jpg'));
  AssertEquals('no file', '', SecurePictureUrl('file:///C:/Windows/a.jpg'));
  AssertEquals('no address without a scheme', '', SecurePictureUrl('//host/a.jpg'));
end;

{ An answer of hundreds of thousands of opening brackets (a broken server, a
  proxy in between) would make the JSON reader call itself that deep and run
  out of stack: it is refused like any broken answer }
procedure TTestArtistSource.ADeeplyNestedAnswerGivesNothing;
var
  Deep, Err, Txt, Ttl, Item: string;
  Dis: Boolean;
begin
  Deep := StringOfChar('[', 200000);
  AssertEquals('Last.fm: no text', '', ParseLastFmBio(Deep, Err));
  AssertTrue('and an error', Err <> '');
  AssertFalse('Wikipedia: nothing', ParseWikipediaIntro(Deep, Txt, Ttl, Item, Dis));
  AssertTrue('Brackets inside a text count for nothing: the text comes back',
    '' <> ParseLastFmBio('{"artist":{"bio":{"content":"' + StringOfChar('[', 1000) + '"}}}', Err));
end;

{ The JSON reader also takes a text in single quotes. A double quote inside
  such a text opens nothing, so the brackets that follow it are counted }
procedure TTestArtistSource.NestingBehindASingleQuotedTextIsRefused;
var
  Hidden, Seen: string;
  Data: TObject;
begin
  Hidden := '[''"'', ' + StringOfChar('[', 200) + StringOfChar(']', 200) + ', ''"'']';
  Seen := '';
  Data := nil;
  try
    try
      Data := GetCheckedJSON(Hidden);
    except
      on E: Exception do Seen := E.Message;
    end;
  finally
    Data.Free;
  end;
  AssertEquals('200 levels behind a single-quoted text', 'The answer is nested too deep', Seen);

  Seen := '';
  Data := nil;
  try
    try
      Data := GetCheckedJSON('{"a":"it''s [[[[","b":''say "[[[[" twice'',"c":[1,2]}');
    except
      on E: Exception do Seen := E.Message;
    end;
  finally
    Data.Free;
  end;
  AssertEquals('Quotes of the other kind inside a text end nothing', '', Seen);
end;

procedure TTestArtistSource.OnlyAnArticleAddressIsOpened;
var
  Url: string;
begin
  WriteText(FILE_ARTIST_BIO, 'A text.');
  WriteText(FILE_ARTIST_BIO_SOURCE, 'https://example.com/wiki/Yes');
  AssertTrue('Another site', ArtistBioSource(FDir, Url) = bsLastFm);
  AssertEquals('', Url);
  WriteText(FILE_ARTIST_BIO_SOURCE, 'https://en.wikipedia.org/wiki/Yes" & calc');
  AssertTrue('Characters an address does not have', ArtistBioSource(FDir, Url) = bsLastFm);
  AssertEquals('', Url);
  WriteText(FILE_ARTIST_BIO_SOURCE, 'https://en.wikipedia.org/wiki/');
  AssertTrue('No article', ArtistBioSource(FDir, Url) = bsLastFm);
end;

var
  TestTime: QWord = 0;

function TestClock: QWord;
begin
  Result := TestTime;
end;

procedure TTestArtistSource.AnEmptyLookupIsRememberedForAWhile;
var
  T: string;
begin
  EmptyLookupClock := @TestClock;
  try
    ForgetEmptyArtistLookups;
    TestTime := 1000000;
    AssertFalse('nothing is known yet', ArtistLookupWasEmpty('Some Band', '', T));

    { texts that say the lookup found nothing; not those of a lookup that failed }
    AssertTrue(IsEmptyLookupText(ERR_BIO_NOT_FOUND));
    AssertTrue(IsEmptyLookupText(LBL_BIO_UNAVAILABLE));
    AssertTrue(IsEmptyLookupText(ERR_LASTFM_MISSING_API_KEY));
    AssertFalse('no connection', IsEmptyLookupText(ERR_LASTFM_NETWORK_PREFIX + 'timeout'));
    AssertFalse('a refused key', IsEmptyLookupText(ERR_LASTFM_KEY_REJECTED));
    AssertFalse('a real text', IsEmptyLookupText('A band from somewhere.'));
    AssertFalse('no text at all', IsEmptyLookupText(''));

    NoteArtistLookupEmpty('Some Band', '', ERR_BIO_NOT_FOUND);
    AssertTrue('remembered', ArtistLookupWasEmpty('Some Band', '', T));
    AssertEquals('with its text', ERR_BIO_NOT_FOUND, T);
    AssertTrue('whatever the case of the name', ArtistLookupWasEmpty('SOME BAND', '', T));
    AssertFalse('another artist is not', ArtistLookupWasEmpty('Some Other Band', '', T));
    AssertFalse('nor the same artist with another key', ArtistLookupWasEmpty('Some Band', 'a-key', T));

    { a lookup that failed is not remembered }
    NoteArtistLookupEmpty('Offline Band', '', ERR_LASTFM_NETWORK_PREFIX + 'timeout');
    AssertFalse('a failed lookup', ArtistLookupWasEmpty('Offline Band', '', T));

    { after the time it is asked again }
    TestTime := TestTime + EmptyLookupMemoryMs - 1;
    AssertTrue('just before the end', ArtistLookupWasEmpty('Some Band', '', T));
    TestTime := TestTime + 1;
    AssertFalse('at the end', ArtistLookupWasEmpty('Some Band', '', T));

    NoteArtistLookupEmpty('Some Band', '', LBL_BIO_UNAVAILABLE);
    AssertTrue('noted again', ArtistLookupWasEmpty('Some Band', '', T));
    AssertEquals('with the later text', LBL_BIO_UNAVAILABLE, T);
    ForgetEmptyArtistLookups;
    AssertFalse('forgotten', ArtistLookupWasEmpty('Some Band', '', T));
  finally
    EmptyLookupClock := nil;
    ForgetEmptyArtistLookups;
  end;
end;

initialization
  RegisterTest(TTestArtistSource);

end.
