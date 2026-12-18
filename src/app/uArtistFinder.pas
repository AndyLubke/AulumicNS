unit uArtistFinder;
{ ==============================================================================
  AulumicNS - uArtistFinder
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Finds the Wikipedia article of a music artist without guessing its title:
  MusicBrainz knows the artist by name (and, among artists of one name, by
  the albums), Wikidata knows the artist by its MusicBrainz id (and the
  MusicBrainz entry names the Wikidata item where Wikidata does not), and the
  item names the article in each language.

  The unit asks nothing itself: FindArtistArticle gets a routine that fetches
  an address and hands back the answer, so the whole path runs in a test with
  answers built in memory. The addresses, the readers of the answers and the
  choice among several artists are routines of their own.

  The artist's picture is found the same way: the Wikidata item names a file
  of Wikimedia Commons, and the wiki says who made it and under which licence
  it may be shown.
  =============================================================================}

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, fpjson;

const
  // at most this many albums are named when artists share a name
  FINDER_MAX_ALBUMS = 3;
  // no more artists than this are taken from an answer about albums
  FINDER_MAX_ALBUM_ARTISTS = 200;
  // how well a MusicBrainz entry fits the name asked for
  MB_FIT_NONE  = 0;
  MB_FIT_ALIAS = 1;   // one of its other names is the name
  MB_FIT_NAME  = 2;   // its name is the name

type
  TMbCandidate = record
    Id, Name: string;
    Fit: Integer;
  end;
  TMbCandidates = array of TMbCandidate;

  // what is known of an artist: kept, so the search runs once
  TArtistIds = record
    MbId: string;   // the MusicBrainz artist id
    Item: string;   // the Wikidata item, Q and digits
  end;

  // a picture of a Wikimedia wiki and what must be said when it is shown
  TPictureInfo = record
    Url: string;       // the picture at the width asked for (https, one of PICTURE_HOSTS)
    PageUrl: string;   // the file's page, which names author and licence in full
    Author: string;    // plain text, '' when the wiki names none
    Licence: string;   // its short name, '' when the wiki names none
    NonFree: Boolean;  // shown on the wiki as an exception to copyright: not to be taken
  end;

  // fetches an address; '' when there is no answer
  TFinderFetch = function(const AUrl: string): string of object;

// a MusicBrainz id: 8-4-4-4-12 hexadecimal digits
function IsMbId(const S: string): Boolean;
// a Wikidata item: Q and one to twelve digits
function IsWikidataItem(const S: string): Boolean;

function MbArtistSearchUrl(const AName: string): string;
// the release groups named AAlbums (the first FINDER_MAX_ALBUMS) by an artist
// of that name; '' without an album
function MbAlbumSearchUrl(const AName: string; const AAlbums: array of string): string;
function MbArtistUrl(const AMbId: string): string;
// the Wikidata items that carry this MusicBrainz artist id
function WikidataByMbIdUrl(const AMbId: string): string;
// ASite: the wiki's name at Wikidata, enwiki for the English Wikipedia;
// several are joined by '|'
function WikidataSiteUrl(const AItem, ASite: string): string;

// The artists of a search answer with how well each fits AName. False for an
// answer that is no search answer.
function ParseMbArtistSearch(const AJson, AName: string; out ACands: TMbCandidates): Boolean;
// The one artist that fits the name best, or -1: nobody fits, or several fit
// equally well (AAmbiguous) - a similar name is never taken.
function ChooseMbArtist(const ACands: TMbCandidates; out AAmbiguous: Boolean): Integer;
// the ids of the artists credited in a release group search answer
function ParseMbAlbumArtists(const AJson: string): TStringArray;
// Among the artists that fit the name best, the one credited for one of the
// albums; -1 when none or more than one is.
function ChooseByAlbums(const ACands: TMbCandidates; const AAlbumArtists: TStringArray): Integer;
// the one item of an answer to WikidataByMbIdUrl; '' for none or several
function ParseWikidataSearchItem(const AJson: string): string;
// the Wikidata item an artist's entry names, or ''
function ParseMbWikidataItem(const AJson: string): string;
// the title of the item's article on ASite, or ''
function ParseWikidataSiteTitle(const AJson, ASite: string): string;

const
  WIKI_COMMONS = 'commons.wikimedia.org';
  WIKI_ENGLISH = 'en.wikipedia.org';
  // the wikis' picture servers: the files, and their smaller versions
  PICTURE_HOSTS: array[0..1] of string = ('https://upload.wikimedia.org/', 'https://thumb.wikimedia.org/');
  // the longest author or licence text that is shown
  CREDIT_MAX_CHARS = 60;
  // Wikidata's descriptions are short; a longer text is not one
  DESCRIPTION_MAX_CHARS = 250;

// the picture a Wikidata item names
function WikidataImageUrl(const AItem: string): string;
// the file name of that picture (without "File:"), or ''
function ParseWikidataImage(const AJson: string): string;
// what a wiki (WIKI_COMMONS, WIKI_ENGLISH) knows of the picture file AFileName
function PictureInfoUrl(const AWiki, AFileName: string; AWidth: Integer): string;
// False for an answer without a picture that may be fetched
function ParsePictureInfo(const AJson: string; out AInfo: TPictureInfo): Boolean;
// The file name in the address of a picture on one of PICTURE_HOSTS (the
// picture itself or a smaller version of it), or ''
function UploadUrlFileName(const AUrl: string): string;
// the same, with the wiki that keeps the file as the address names it
// ("commons", "en", "de" ...)
function UploadUrlFile(const AUrl: string; out AWiki: string): string;
// the address without its picture server, '' for an address elsewhere
function PictureHostRest(const AUrl: string): string;
// an author or licence as a wiki gives it (it may hold markup) as one short
// line of plain text
function CleanCreditText(const S: string): string;
// True for the address of a file page of one of the two wikis, in the form
// the wiki itself gives it: only such an address is opened in the browser
function IsPicturePageUrl(const AUrl: string): Boolean;
// The picture of the item: where to fetch it and its credit. False without
// a picture that may be shown.
function FindItemPicture(const AItem: string; AWidth: Integer; AFetch: TFinderFetch;
  out AInfo: TPictureInfo): Boolean;
// The same for a picture known by its address on one of PICTURE_HOSTS
function FindUrlPicture(const AUrl: string; AWidth: Integer; AFetch: TFinderFetch;
  out AInfo: TPictureInfo): Boolean;

// The kept ids as the text of their file, and back. Lines that are no id are
// passed over.
function ArtistIdsToText(const AIds: TArtistIds): string;
function ArtistIdsFromText(const AText: string): TArtistIds;

// The title of the artist's article on ASite, or '' (not found, no answer,
// several artists of the name that the albums do not tell apart). AIds: what
// is known already goes in and is not asked again, what was found comes out.
function FindArtistArticle(const AName: string; const AAlbums: array of string;
  var AIds: TArtistIds; AFetch: TFinderFetch; const ASite: string): string;
// The same with several wikis in the order they are wanted: the title on the
// first that has an article, and that wiki in ASite.
function FindArtistArticleIn(const AName: string; const AAlbums: array of string;
  var AIds: TArtistIds; AFetch: TFinderFetch; const ASites: array of string;
  out ASite: string): string;

// The same, with the item's one-line English description ('' when it has
// none): what can be said of an artist without an article.
function FindArtistArticleEx(const AName: string; const AAlbums: array of string;
  var AIds: TArtistIds; AFetch: TFinderFetch; const ASites: array of string;
  out ASite, ADescription: string): string;
// the English description in an answer to WikidataSiteUrl, as one plain line
function ParseWikidataDescription(const AJson: string): string;
// the address of an item's page, '' for what is no item
function WikidataItemUrl(const AItem: string): string;
// the item of such an address, '' for any other address
function WikidataItemOfUrl(const AUrl: string): string;

// The first language of a list that is not English and that Wikipedia may
// have a wiki in, '' when there is none. An entry is a language ("nl") or a
// language with its region as Windows writes it ("nl-NL", "zh-Hans-CN").
function PickOtherLanguage(const ACandidates: array of string): string;
// the main language of a country by its two letters ("NL" -> "nl"), '' for
// an English-speaking country and for one not in the list
function LanguageOfCountry(const ACountry: string): string;

// A language as Wikipedia names its wikis: two or three small letters
function IsWikiLanguage(const S: string): Boolean;
// the wiki's name at Wikidata for a language (nl -> nlwiki), '' for what is
// no language
function WikiSiteOfLanguage(const ALang: string): string;
// and back ('' for a name that is no Wikipedia's)
function LanguageOfWikiSite(const ASite: string): string;

implementation

uses
  uMetaUtils, uLastFmScraper;

const
  MB_API       = 'https://musicbrainz.org/ws/2/';
  WIKIDATA_API = 'https://www.wikidata.org/w/api.php';
  ITEM_PREFIX  = 'wikidata.org/wiki/';
  MAX_CANDS    = 25;

function IsMbId(const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if Length(S) <> 36 then Exit;
  for I := 1 to 36 do
    if I in [9, 14, 19, 24] then
    begin
      if S[I] <> '-' then Exit;
    end
    else if not (S[I] in ['0'..'9', 'a'..'f', 'A'..'F']) then Exit;
  Result := True;
end;

function IsWikidataItem(const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Length(S) < 2) or (Length(S) > 13) or (S[1] <> 'Q') then Exit;
  for I := 2 to Length(S) do
    if not (S[I] in ['0'..'9']) then Exit;
  Result := True;
end;

function UrlEncode(const S: string): string;
var
  I: Integer;
begin
  Result := '';
  for I := 1 to Length(S) do
    if S[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then
      Result := Result + S[I]
    else
      Result := Result + '%' + IntToHex(Ord(S[I]), 2);
end;

// a text as a phrase of the search language: in quotes, with the two
// characters that end or escape a phrase escaped; control characters out
function Phrase(const S: string): string;
var
  I: Integer;
begin
  Result := '"';
  for I := 1 to Length(S) do
    if S[I] in ['"', '\'] then Result := Result + '\' + S[I]
    else if S[I] >= ' ' then Result := Result + S[I]
    else Result := Result + ' ';
  Result := Result + '"';
end;

function MbArtistSearchUrl(const AName: string): string;
begin
  Result := MB_API + 'artist?query=' + UrlEncode('artist:' + Phrase(Trim(AName))) +
            '&limit=' + IntToStr(MAX_CANDS) + '&fmt=json';
end;

function MbAlbumSearchUrl(const AName: string; const AAlbums: array of string): string;
var
  I, N: Integer;
  Q: string;
begin
  Result := '';
  Q := '';
  N := 0;
  for I := 0 to High(AAlbums) do
    if Trim(AAlbums[I]) <> '' then
    begin
      if N > 0 then Q := Q + ' OR ';
      Q := Q + 'releasegroup:' + Phrase(Trim(AAlbums[I]));
      Inc(N);
      if N = FINDER_MAX_ALBUMS then Break;
    end;
  if N = 0 then Exit;
  Result := MB_API + 'release-group?query=' +
            UrlEncode('artist:' + Phrase(Trim(AName)) + ' AND (' + Q + ')') +
            '&limit=' + IntToStr(MAX_CANDS) + '&fmt=json';
end;

function MbArtistUrl(const AMbId: string): string;
begin
  Result := MB_API + 'artist/' + LowerCase(AMbId) + '?inc=url-rels&fmt=json';
end;

function WikidataByMbIdUrl(const AMbId: string): string;
begin
  // P434 is the property "MusicBrainz artist ID"
  Result := WIKIDATA_API + '?action=query&list=search&srsearch=' +
            UrlEncode('haswbstatement:P434=' + LowerCase(AMbId)) + '&srlimit=2&format=json';
end;

function WikidataSiteUrl(const AItem, ASite: string): string;
begin
  Result := WIKIDATA_API + '?action=wbgetentities&ids=' + AItem +
            '&props=' + UrlEncode('sitelinks|descriptions') + '&languages=en&sitefilter=' +
            UrlEncode(ASite) + '&format=json';
end;

// The answer as JSON, nil for anything else (an answer nested too deep
// included: the reader would run out of stack on it)
function ReadJson(const AJson: string): TJSONData;
begin
  try
    Result := GetCheckedJSON(AJson);
  except
    Result := nil;
  end;
end;

function TextOf(ANode: TJSONData; const AName: string): string;
var
  N: TJSONData;
begin
  Result := '';
  if (ANode = nil) or (ANode.JSONType <> jtObject) then Exit;
  N := TJSONObject(ANode).Find(AName);
  if (N <> nil) and (N.JSONType = jtString) then Result := N.AsString;
end;

function ArrayOf(ANode: TJSONData; const AName: string): TJSONArray;
var
  N: TJSONData;
begin
  Result := nil;
  if (ANode = nil) or (ANode.JSONType <> jtObject) then Exit;
  N := TJSONObject(ANode).Find(AName);
  if (N <> nil) and (N.JSONType = jtArray) then Result := TJSONArray(N);
end;

// names are compared without capitals, accents and outer blanks
function NameForm(const S: string): string;
begin
  Result := Trim(SearchForm(S));
end;

function ParseMbArtistSearch(const AJson, AName: string; out ACands: TMbCandidates): Boolean;
var
  Root: TJSONData;
  List, Aliases: TJSONArray;
  I, K, N: Integer;
  Want: string;
  C: TMbCandidate;
begin
  Result := False;
  ACands := nil;
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    List := ArrayOf(Root, 'artists');
    if List = nil then Exit;
    Result := True;
    Want := NameForm(AName);
    N := 0;
    for I := 0 to List.Count - 1 do
    begin
      if N = MAX_CANDS then Break;
      C.Id := LowerCase(TextOf(List[I], 'id'));
      if not IsMbId(C.Id) then Continue;
      C.Name := TextOf(List[I], 'name');
      C.Fit := MB_FIT_NONE;
      if (Want <> '') and (NameForm(C.Name) = Want) then
        C.Fit := MB_FIT_NAME
      else
      begin
        Aliases := ArrayOf(List[I], 'aliases');
        if (Aliases <> nil) and (Want <> '') then
          for K := 0 to Aliases.Count - 1 do
            if NameForm(TextOf(Aliases[K], 'name')) = Want then
            begin
              C.Fit := MB_FIT_ALIAS;
              Break;
            end;
      end;
      SetLength(ACands, N + 1);
      ACands[N] := C;
      Inc(N);
    end;
  finally
    Root.Free;
  end;
end;

function BestFit(const ACands: TMbCandidates): Integer;
var
  I: Integer;
begin
  Result := MB_FIT_NONE;
  for I := 0 to High(ACands) do
    if ACands[I].Fit > Result then Result := ACands[I].Fit;
end;

function ChooseMbArtist(const ACands: TMbCandidates; out AAmbiguous: Boolean): Integer;
var
  I, Best: Integer;
begin
  Result := -1;
  AAmbiguous := False;
  Best := BestFit(ACands);
  if Best = MB_FIT_NONE then Exit;
  for I := 0 to High(ACands) do
    if ACands[I].Fit = Best then
    begin
      if Result >= 0 then
      begin
        AAmbiguous := True;
        Exit(-1);
      end;
      Result := I;
    end;
end;

function ParseMbAlbumArtists(const AJson: string): TStringArray;
var
  Root, Artist: TJSONData;
  Groups, Credit: TJSONArray;
  I, K, N: Integer;
  Id: string;
begin
  Result := nil;
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    Groups := ArrayOf(Root, 'release-groups');
    if Groups = nil then Exit;
    N := 0;
    for I := 0 to Groups.Count - 1 do
    begin
      Credit := ArrayOf(Groups[I], 'artist-credit');
      if Credit = nil then Continue;
      for K := 0 to Credit.Count - 1 do
      begin
        if Credit[K].JSONType <> jtObject then Continue;
        Artist := TJSONObject(Credit[K]).Find('artist');
        Id := LowerCase(TextOf(Artist, 'id'));
        if not IsMbId(Id) then Continue;
        if N >= FINDER_MAX_ALBUM_ARTISTS then Exit;
        SetLength(Result, N + 1);
        Result[N] := Id;
        Inc(N);
      end;
    end;
  finally
    Root.Free;
  end;
end;

function ChooseByAlbums(const ACands: TMbCandidates; const AAlbumArtists: TStringArray): Integer;
var
  I, K, Best: Integer;
  Credited: Boolean;
begin
  Result := -1;
  Best := BestFit(ACands);
  if Best = MB_FIT_NONE then Exit;
  for I := 0 to High(ACands) do
  begin
    if ACands[I].Fit <> Best then Continue;
    Credited := False;
    for K := 0 to High(AAlbumArtists) do
      if AAlbumArtists[K] = ACands[I].Id then
      begin
        Credited := True;
        Break;
      end;
    if not Credited then Continue;
    if Result >= 0 then Exit(-1);
    Result := I;
  end;
end;

function ParseWikidataSearchItem(const AJson: string): string;
var
  Root, Query: TJSONData;
  Hits: TJSONArray;
  Item: string;
begin
  Result := '';
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    if Root.JSONType <> jtObject then Exit;
    Query := TJSONObject(Root).Find('query');
    Hits := ArrayOf(Query, 'search');
    // two items with one id: Wikidata does not say which is the artist
    if (Hits = nil) or (Hits.Count <> 1) then Exit;
    Item := TextOf(Hits[0], 'title');
    if IsWikidataItem(Item) then Result := Item;
  finally
    Root.Free;
  end;
end;

function ParseMbWikidataItem(const AJson: string): string;
var
  Root, Url: TJSONData;
  Rels: TJSONArray;
  I, P: Integer;
  Res, Item: string;
begin
  Result := '';
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    Rels := ArrayOf(Root, 'relations');
    if Rels = nil then Exit;
    for I := 0 to Rels.Count - 1 do
    begin
      if TextOf(Rels[I], 'type') <> 'wikidata' then Continue;
      // a link that is no longer valid has an end date
      if (Rels[I].JSONType = jtObject) and (TJSONObject(Rels[I]).Find('ended') <> nil) and
         (TJSONObject(Rels[I]).Find('ended').JSONType = jtBoolean) and
         TJSONObject(Rels[I]).Find('ended').AsBoolean then Continue;
      Url := TJSONObject(Rels[I]).Find('url');
      Res := TextOf(Url, 'resource');
      P := Pos(ITEM_PREFIX, Res);
      if P = 0 then Continue;
      Item := Copy(Res, P + Length(ITEM_PREFIX), MaxInt);
      if IsWikidataItem(Item) then Exit(Item);
    end;
  finally
    Root.Free;
  end;
end;

function ParseWikidataSiteTitle(const AJson, ASite: string): string;
var
  Root, Entities, Entity, Links, Link: TJSONData;
begin
  Result := '';
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    if Root.JSONType <> jtObject then Exit;
    Entities := TJSONObject(Root).Find('entities');
    // one item was asked for; an item that was merged into another answers
    // under the other's number, so the one entry is taken whatever its name
    if (Entities = nil) or (Entities.JSONType <> jtObject) or (Entities.Count <> 1) then Exit;
    Entity := Entities.Items[0];
    if (Entity = nil) or (Entity.JSONType <> jtObject) then Exit;
    Links := TJSONObject(Entity).Find('sitelinks');
    if (Links = nil) or (Links.JSONType <> jtObject) then Exit;
    Link := TJSONObject(Links).Find(ASite);
    Result := Trim(TextOf(Link, 'title'));
  finally
    Root.Free;
  end;
end;

function WikidataImageUrl(const AItem: string): string;
begin
  // P18 is the property "image"
  Result := WIKIDATA_API + '?action=wbgetclaims&entity=' + AItem + '&property=P18&format=json';
end;

function ParseWikidataImage(const AJson: string): string;
var
  Root, Claims, Snak, Value: TJSONData;
  List: TJSONArray;
  I: Integer;
  Rank, Name: string;
begin
  Result := '';
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    if Root.JSONType <> jtObject then Exit;
    Claims := TJSONObject(Root).Find('claims');
    List := ArrayOf(Claims, 'P18');
    if List = nil then Exit;
    for I := 0 to List.Count - 1 do
    begin
      if List[I].JSONType <> jtObject then Continue;
      Rank := TextOf(List[I], 'rank');
      if Rank = 'deprecated' then Continue;
      Snak := TJSONObject(List[I]).Find('mainsnak');
      if (Snak = nil) or (Snak.JSONType <> jtObject) then Continue;
      Value := TJSONObject(Snak).Find('datavalue');
      Name := Trim(TextOf(Value, 'value'));
      if (Name = '') or (Length(Name) > 240) then Continue;
      // the preferred one, else the first
      if Rank = 'preferred' then Exit(Name);
      if Result = '' then Result := Name;
    end;
  finally
    Root.Free;
  end;
end;

function PictureInfoUrl(const AWiki, AFileName: string; AWidth: Integer): string;
begin
  Result := 'https://' + AWiki + '/w/api.php?action=query&titles=' + UrlEncode('File:' + AFileName) +
            '&prop=imageinfo&iiprop=' + UrlEncode('url|extmetadata') + '&iiurlwidth=' + IntToStr(AWidth) +
            '&iiextmetadatafilter=' + UrlEncode('Artist|LicenseShortName|NonFree') +
            '&format=json&formatversion=2';
end;

// How many bytes at S[I] are a character that shows nothing or turns the
// text round: DEL, the second set of control characters (U+0080 - U+009F) and
// the marks that set the direction of writing (U+202A - U+202E, U+2066 -
// U+2069). 0 for any other character.
function HiddenCharAt(const S: string; I: Integer): Integer;
begin
  Result := 0;
  if S[I] = #127 then Exit(1);
  if (S[I] = #$C2) and (I < Length(S)) and (S[I + 1] in [#$80..#$9F]) then Exit(2);
  if (S[I] = #$E2) and (I + 2 <= Length(S)) then
  begin
    if (S[I + 1] = #$80) and (S[I + 2] in [#$AA..#$AE]) then Exit(3);
    if (S[I + 1] = #$81) and (S[I + 2] in [#$A6..#$A9]) then Exit(3);
  end;
end;

// a text as one line: blanks, line ends and control characters fold into
// one blank, hidden characters go; nothing is taken for markup
function OneLine(const S: string): string;
var
  I, H: Integer;
  Blank: Boolean;
begin
  Result := '';
  Blank := False;
  I := 1;
  while I <= Length(S) do
  begin
    H := HiddenCharAt(S, I);
    if H > 0 then
      Inc(I, H)
    else
    begin
      if S[I] <= ' ' then Blank := True
      else
      begin
        if Blank and (Result <> '') then Result := Result + ' ';
        Blank := False;
        Result := Result + S[I];
      end;
      Inc(I);
    end;
  end;
end;

// a text that may hold markup as one line of plain text
function PlainLine(const S: string): string;
var
  I, Close: Integer;
  T: string;
begin
  // a "<" opens a tag only when a ">" follows; the tag becomes a blank
  T := '';
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] = '<' then
    begin
      Close := I + 1;
      while (Close <= Length(S)) and (S[Close] <> '>') and (S[Close] <> '<') do Inc(Close);
      if (Close <= Length(S)) and (S[Close] = '>') then
      begin
        T := T + ' ';
        I := Close + 1;
        Continue;
      end;
    end;
    T := T + S[I];
    Inc(I);
  end;
  Result := OneLine(T);
  if Pos('&', Result) > 0 then
  begin
    Result := StringReplace(Result, '&quot;', '"', [rfReplaceAll]);
    Result := StringReplace(Result, '&#39;', '''', [rfReplaceAll]);
    Result := StringReplace(Result, '&#039;', '''', [rfReplaceAll]);
    Result := StringReplace(Result, '&nbsp;', ' ', [rfReplaceAll]);
    Result := StringReplace(Result, '&lt;', '<', [rfReplaceAll]);
    Result := StringReplace(Result, '&gt;', '>', [rfReplaceAll]);
    Result := StringReplace(Result, '&amp;', '&', [rfReplaceAll]);
  end;
  Result := Trim(Result);
end;

function CleanCreditText(const S: string): string;
var
  I: Integer;
begin
  Result := PlainLine(S);
  if Length(Result) > CREDIT_MAX_CHARS then
  begin
    // cut between two characters, never inside one
    I := CREDIT_MAX_CHARS;
    while (I > 0) and ((Ord(Result[I + 1]) and $C0) = $80) do Dec(I);
    Result := TrimRight(Copy(Result, 1, I)) + '...';
  end;
end;

function IsPicturePageUrl(const AUrl: string): Boolean;
const
  PAGES: array[0..1] of string = ('https://' + WIKI_COMMONS + '/wiki/File:', 'https://' + WIKI_ENGLISH + '/wiki/File:');
var
  I, K: Integer;
begin
  Result := False;
  if Length(AUrl) > 600 then Exit;
  for K := 0 to High(PAGES) do
    if (Copy(AUrl, 1, Length(PAGES[K])) = PAGES[K]) and (Length(AUrl) > Length(PAGES[K])) then
    begin
      for I := Length(PAGES[K]) + 1 to Length(AUrl) do
        if not (AUrl[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~', '%', '(', ')', ',', '!', '''', '*',
                            ';', '@', '$']) then
          Exit;
      Exit(True);
    end;
end;

function ParsePictureInfo(const AJson: string; out AInfo: TPictureInfo): Boolean;
var
  Root, Query, Info, Meta, Node: TJSONData;
  Pages, Infos: TJSONArray;

  function MetaText(const AName: string): string;
  begin
    Result := '';
    if (Meta = nil) or (Meta.JSONType <> jtObject) then Exit;
    Result := TextOf(TJSONObject(Meta).Find(AName), 'value');
  end;

begin
  Result := False;
  AInfo.Url := '';
  AInfo.PageUrl := '';
  AInfo.Author := '';
  AInfo.Licence := '';
  AInfo.NonFree := False;
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    if Root.JSONType <> jtObject then Exit;
    Query := TJSONObject(Root).Find('query');
    Pages := ArrayOf(Query, 'pages');
    if (Pages = nil) or (Pages.Count <> 1) then Exit;
    Infos := ArrayOf(Pages[0], 'imageinfo');
    if (Infos = nil) or (Infos.Count < 1) or (Infos[0].JSONType <> jtObject) then Exit;
    Info := Infos[0];
    AInfo.Url := TextOf(Info, 'thumburl');
    if AInfo.Url = '' then AInfo.Url := TextOf(Info, 'url');
    // fetched from the wikis' own picture servers only, and only over https
    if PictureHostRest(AInfo.Url) = '' then
    begin
      AInfo.Url := '';
      Exit;
    end;
    AInfo.PageUrl := TextOf(Info, 'descriptionurl');
    if not IsPicturePageUrl(AInfo.PageUrl) then AInfo.PageUrl := '';
    Meta := TJSONObject(Info).Find('extmetadata');
    AInfo.Author := CleanCreditText(MetaText('Artist'));
    AInfo.Licence := CleanCreditText(MetaText('LicenseShortName'));
    Node := nil;
    if (Meta <> nil) and (Meta.JSONType = jtObject) then Node := TJSONObject(Meta).Find('NonFree');
    AInfo.NonFree := (Node <> nil) and SameText(Trim(TextOf(Node, 'value')), 'true');
    Result := True;
  finally
    Root.Free;
  end;
end;

function PictureHostRest(const AUrl: string): string;
var
  K: Integer;
begin
  Result := '';
  for K := 0 to High(PICTURE_HOSTS) do
    if Copy(AUrl, 1, Length(PICTURE_HOSTS[K])) = PICTURE_HOSTS[K] then
      Exit(Copy(AUrl, Length(PICTURE_HOSTS[K]) + 1, MaxInt));
end;

function PercentDecode(const S: string): string;
var
  I, V: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if (S[I] = '%') and (I + 2 <= Length(S)) and TryStrToInt('$' + Copy(S, I + 1, 2), V) then
    begin
      Result := Result + Chr(V);
      Inc(I, 3);
    end
    else
    begin
      Result := Result + S[I];
      Inc(I);
    end;
  end;
end;

function UploadUrlFileName(const AUrl: string): string;
var
  Wiki: string;
begin
  Result := UploadUrlFile(AUrl, Wiki);
end;

function UploadUrlFile(const AUrl: string; out AWiki: string): string;
var
  Rest: string;
  Parts: TStringArray;
  First: Integer;
begin
  Result := '';
  AWiki := '';
  Rest := PictureHostRest(AUrl);
  if Rest = '' then Exit;
  if Pos('?', Rest) > 0 then Rest := Copy(Rest, 1, Pos('?', Rest) - 1);
  // wikipedia/<wiki>/[thumb/]<x>/<xy>/<name>[/<width>px-<name>]
  Parts := Rest.Split(['/']);
  if (Length(Parts) < 5) or (Parts[0] <> 'wikipedia') then Exit;
  First := 2;
  if Parts[First] = 'thumb' then Inc(First);
  if (Length(Parts) < First + 3) or (Length(Parts[First]) <> 1) or (Length(Parts[First + 1]) <> 2) then Exit;
  Result := StringReplace(PercentDecode(Parts[First + 2]), '_', ' ', [rfReplaceAll]);
  if Length(Result) > 240 then Result := '';
  if Result <> '' then AWiki := Parts[1];
end;

function PictureOfFile(const AWiki, AFileName: string; AWidth: Integer; AFetch: TFinderFetch;
  out AInfo: TPictureInfo): Boolean;
var
  Answer: string;
begin
  Result := False;
  AInfo.Url := '';
  AInfo.PageUrl := '';
  AInfo.Author := '';
  AInfo.Licence := '';
  AInfo.NonFree := False;
  if (AFetch = nil) or (AFileName = '') then Exit;
  Answer := AFetch(PictureInfoUrl(AWiki, AFileName, AWidth));
  if Answer = '' then Exit;
  // a picture the wiki shows as an exception to copyright is not taken, and
  // one without a page to point to cannot be credited
  Result := ParsePictureInfo(Answer, AInfo) and (not AInfo.NonFree) and (AInfo.PageUrl <> '');
  // Commons holds free pictures only; a Wikipedia shows many of its own
  // files as an exception, so one of those needs its licence named
  if Result and (Pos('wikipedia/commons/', PictureHostRest(AInfo.Url)) <> 1) and (AInfo.Licence = '') then
    Result := False;
end;

function FindItemPicture(const AItem: string; AWidth: Integer; AFetch: TFinderFetch;
  out AInfo: TPictureInfo): Boolean;
var
  Answer: string;
begin
  Result := False;
  AInfo.Url := '';
  AInfo.PageUrl := '';
  AInfo.Author := '';
  AInfo.Licence := '';
  AInfo.NonFree := False;
  if (AFetch = nil) or not IsWikidataItem(AItem) then Exit;
  Answer := AFetch(WikidataImageUrl(AItem));
  if Answer = '' then Exit;
  Result := PictureOfFile(WIKI_COMMONS, ParseWikidataImage(Answer), AWidth, AFetch, AInfo);
end;

function FindUrlPicture(const AUrl: string; AWidth: Integer; AFetch: TFinderFetch;
  out AInfo: TPictureInfo): Boolean;
var
  Name, Wiki: string;
begin
  AInfo := Default(TPictureInfo);
  Name := UploadUrlFile(AUrl, Wiki);
  // The wiki that keeps the file is asked: under the same name another wiki
  // may hold another picture. A file a Wikipedia other than the English one
  // keeps for itself is not taken (its page is not one this program opens).
  if Wiki = 'commons' then
    Result := PictureOfFile(WIKI_COMMONS, Name, AWidth, AFetch, AInfo)
  else if Wiki = 'en' then
    Result := PictureOfFile(WIKI_ENGLISH, Name, AWidth, AFetch, AInfo)
  else
    Result := False;
end;

const
  IDS_MB   = 'musicbrainz=';
  IDS_ITEM = 'wikidata=';

function ArtistIdsToText(const AIds: TArtistIds): string;
begin
  Result := '';
  if IsMbId(AIds.MbId) then Result := Result + IDS_MB + LowerCase(AIds.MbId) + LineEnding;
  if IsWikidataItem(AIds.Item) then Result := Result + IDS_ITEM + AIds.Item + LineEnding;
end;

function ArtistIdsFromText(const AText: string): TArtistIds;
var
  L: TStringList;
  I: Integer;
  S, V: string;
begin
  Result.MbId := '';
  Result.Item := '';
  L := TStringList.Create;
  try
    L.Text := AText;
    for I := 0 to L.Count - 1 do
    begin
      S := Trim(L[I]);
      if Copy(S, 1, Length(IDS_MB)) = IDS_MB then
      begin
        V := LowerCase(Trim(Copy(S, Length(IDS_MB) + 1, MaxInt)));
        if IsMbId(V) then Result.MbId := V;
      end
      else if Copy(S, 1, Length(IDS_ITEM)) = IDS_ITEM then
      begin
        V := Trim(Copy(S, Length(IDS_ITEM) + 1, MaxInt));
        if IsWikidataItem(V) then Result.Item := V;
      end;
    end;
  finally
    L.Free;
  end;
end;

function IsWikiLanguage(const S: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Length(S) < 2) or (Length(S) > 3) then Exit;
  for I := 1 to Length(S) do
    if not (S[I] in ['a'..'z']) then Exit;
  Result := True;
end;

function WikiSiteOfLanguage(const ALang: string): string;
begin
  if IsWikiLanguage(ALang) then Result := ALang + 'wiki' else Result := '';
end;

function LanguageOfWikiSite(const ASite: string): string;
begin
  Result := '';
  if (Length(ASite) > 4) and (Copy(ASite, Length(ASite) - 3, 4) = 'wiki') then
    Result := Copy(ASite, 1, Length(ASite) - 4);
  if not IsWikiLanguage(Result) then Result := '';
end;

function FindArtistArticle(const AName: string; const AAlbums: array of string;
  var AIds: TArtistIds; AFetch: TFinderFetch; const ASite: string): string;
var
  Site: string;
begin
  Result := FindArtistArticleIn(AName, AAlbums, AIds, AFetch, [ASite], Site);
end;

function PickOtherLanguage(const ACandidates: array of string): string;
var
  I, P: Integer;
  L: string;
begin
  Result := '';
  for I := 0 to High(ACandidates) do
  begin
    L := LowerCase(Trim(ACandidates[I]));
    P := Pos('-', L);
    if P = 0 then P := Pos('_', L);
    if P > 0 then L := Copy(L, 1, P - 1);
    // both written forms of Norwegian share one wiki
    if (L = 'nb') or (L = 'nn') then L := 'no';
    // names Windows uses and Wikipedia does not: Filipino's wiki is Tagalog's,
    // Swiss German's is the Alemannic one, Cantonese has none of such a name
    if L = 'fil' then L := 'tl'
    else if L = 'gsw' then L := 'als'
    else if L = 'yue' then L := '';
    if (L = 'en') or not IsWikiLanguage(L) then Continue;
    Exit(L);
  end;
end;

function LanguageOfCountry(const ACountry: string): string;
const
  MAP: array[0..37] of string = (
    'NL=nl', 'BE=nl', 'SR=nl', 'DE=de', 'AT=de', 'CH=de', 'LI=de', 'FR=fr', 'LU=fr', 'MC=fr',
    'ES=es', 'MX=es', 'AR=es', 'CL=es', 'CO=es', 'PE=es', 'IT=it', 'PT=pt', 'BR=pt', 'SE=sv',
    'NO=no', 'DK=da', 'FI=fi', 'PL=pl', 'CZ=cs', 'HU=hu', 'GR=el', 'RU=ru', 'UA=uk', 'TR=tr',
    'JP=ja', 'KR=ko', 'CN=zh', 'TW=zh', 'RO=ro', 'BG=bg', 'SK=sk', 'HR=hr');
var
  I: Integer;
  C: string;
begin
  Result := '';
  C := UpperCase(Trim(ACountry));
  if Length(C) <> 2 then Exit;
  for I := 0 to High(MAP) do
    if Copy(MAP[I], 1, 2) = C then Exit(Copy(MAP[I], 4, MaxInt));
end;

const
  ITEM_PAGE = 'https://www.wikidata.org/wiki/';

function WikidataItemUrl(const AItem: string): string;
begin
  if IsWikidataItem(AItem) then Result := ITEM_PAGE + AItem else Result := '';
end;

function WikidataItemOfUrl(const AUrl: string): string;
begin
  Result := '';
  if Copy(AUrl, 1, Length(ITEM_PAGE)) <> ITEM_PAGE then Exit;
  Result := Copy(AUrl, Length(ITEM_PAGE) + 1, MaxInt);
  if not IsWikidataItem(Result) then Result := '';
end;

function ParseWikidataDescription(const AJson: string): string;
var
  Root, Entities, Entity, Descs: TJSONData;
begin
  Result := '';
  Root := ReadJson(AJson);
  if Root = nil then Exit;
  try
    if Root.JSONType <> jtObject then Exit;
    Entities := TJSONObject(Root).Find('entities');
    if (Entities = nil) or (Entities.JSONType <> jtObject) or (Entities.Count <> 1) then Exit;
    Entity := Entities.Items[0];
    if (Entity = nil) or (Entity.JSONType <> jtObject) then Exit;
    Descs := TJSONObject(Entity).Find('descriptions');
    if (Descs = nil) or (Descs.JSONType <> jtObject) then Exit;
    Result := TextOf(TJSONObject(Descs).Find('en'), 'value');
    // one plain line, whatever the answer holds
    // a description is text, not markup
    Result := OneLine(Result);
    if Length(Result) > DESCRIPTION_MAX_CHARS then Result := '';
  finally
    Root.Free;
  end;
end;

function FindArtistArticleIn(const AName: string; const AAlbums: array of string;
  var AIds: TArtistIds; AFetch: TFinderFetch; const ASites: array of string;
  out ASite: string): string;
var
  Desc: string;
begin
  Result := FindArtistArticleEx(AName, AAlbums, AIds, AFetch, ASites, ASite, Desc);
end;

function FindArtistArticleEx(const AName: string; const AAlbums: array of string;
  var AIds: TArtistIds; AFetch: TFinderFetch; const ASites: array of string;
  out ASite, ADescription: string): string;
var
  Answer, Url, Sites: string;
  I: Integer;
  Cands: TMbCandidates;
  Chosen: Integer;
  Ambiguous: Boolean;
begin
  Result := '';
  ASite := '';
  ADescription := '';
  Sites := '';
  for I := 0 to High(ASites) do
    if ASites[I] <> '' then
    begin
      if Sites <> '' then Sites := Sites + '|';
      Sites := Sites + ASites[I];
    end;
  if (AFetch = nil) or (Sites = '') then Exit;
  if not IsMbId(AIds.MbId) then AIds.MbId := '';
  if not IsWikidataItem(AIds.Item) then AIds.Item := '';

  if (AIds.MbId = '') and (AIds.Item = '') then
  begin
    if Trim(AName) = '' then Exit;
    Answer := AFetch(MbArtistSearchUrl(AName));
    if (Answer = '') or not ParseMbArtistSearch(Answer, AName, Cands) then Exit;
    Chosen := ChooseMbArtist(Cands, Ambiguous);
    if Ambiguous then
    begin
      Url := MbAlbumSearchUrl(AName, AAlbums);
      if Url = '' then Exit;
      Answer := AFetch(Url);
      if Answer = '' then Exit;
      Chosen := ChooseByAlbums(Cands, ParseMbAlbumArtists(Answer));
    end;
    if Chosen < 0 then Exit;
    AIds.MbId := Cands[Chosen].Id;
  end;

  if AIds.Item = '' then
  begin
    // Wikidata first: it answers at once, MusicBrainz takes a request a second
    Answer := AFetch(WikidataByMbIdUrl(AIds.MbId));
    if Answer <> '' then AIds.Item := ParseWikidataSearchItem(Answer);
    if AIds.Item = '' then
    begin
      Answer := AFetch(MbArtistUrl(AIds.MbId));
      if Answer = '' then Exit;
      AIds.Item := ParseMbWikidataItem(Answer);
      if AIds.Item = '' then Exit;
    end;
  end;

  // one request for all the wikis; the first in the order wanted that has
  // an article
  Answer := AFetch(WikidataSiteUrl(AIds.Item, Sites));
  if Answer = '' then Exit;
  ADescription := ParseWikidataDescription(Answer);
  for I := 0 to High(ASites) do
  begin
    if ASites[I] = '' then Continue;
    Result := ParseWikidataSiteTitle(Answer, ASites[I]);
    if Result <> '' then
    begin
      ASite := ASites[I];
      Exit;
    end;
  end;
end;

end.
