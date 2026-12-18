unit uLastFmScraper;

{ ==============================================================================
  AulumicNS - uLastFmScraper
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Fetches the artist information of Artist Info on one worker thread: the
  biography from the Last.fm API (with the user's own API key from the
  settings) or, without a key or when Last.fm has none, the introduction of
  the English Wikipedia article; the picture the artist's Wikidata item
  names, else the article's own picture - only one whose author and licence
  the wiki names, which are kept beside it. The article is found through
  MusicBrainz and Wikidata (uArtistFinder); when they do not know the artist,
  its title is guessed and the page checked with Wikidata.

  No API key is built in. WinHTTP is part of Windows, so no DLL ships with
  the program.
  =============================================================================}

{$mode ObjFPC}{$H+}

interface

uses
  Classes, SysUtils, Forms, fpjson, jsonparser, Windows, SyncObjs,
  uSettingsManager, uArtistFinder;

type
  TLastFmBioEvent = procedure(const AArtistName, ABioText, AImagePath: string) of object;

  { TLastFmWorker (Artist Biography & Image) }

  // One permanent worker thread (not a new thread for every artist click).
  //  * RequestArtist / Cancel are called on the UI thread. Every request gets a
  //    new generation number; a newer request (or Cancel) makes the running
  //    lookup stop at its next check and aborts its running HTTP request.
  //  * The worker never touches LCL objects. Results are queued in FResults
  //    (copies only) and delivered on the UI thread by DrainResults via
  //    TThread.Queue; results of an outdated generation are discarded.
  //  * All HTTP traffic uses WinHTTP (winhttp.dll, part of Windows) with
  //    resolve/connect/send/receive timeouts and without the Windows internet
  //    cache, so URLs containing the API key are never written to disk.
  //  * The owner frees the worker; Destroy aborts any running request and
  //    waits for the thread (no FreeOnTerminate, no Synchronize).
  TLastFmWorker = class(TThread)
  private
    FLock          : SyncObjs.TCriticalSection;
    FWakeEvent     : SyncObjs.TEvent;
    FGeneration    : Integer;      // Current request generation (Interlocked)
    FHasJob        : Boolean;      // Guarded by FLock
    FJobArtist     : string;       // Guarded by FLock
    FJobForce      : Boolean;      // Guarded by FLock
    FJobApiKey     : string;       // Guarded by FLock
    FJobAlbums     : TStringArray; // Guarded by FLock
    FJobLang       : string;       // Guarded by FLock: the second language, '' = none
    FNowLang       : string;       // of the lookup being worked on (worker only)
    FNowUnanswered : Boolean;      // a request of this lookup got no answer (worker only)
    FNowGeneration : Integer;      // the lookup being worked on (worker only)
    FNowForce      : Boolean;
    FJobGeneration : Integer;      // Guarded by FLock
    FResults       : TList;        // PLastFmResult items, guarded by FLock
    FActiveRequest : Pointer;      // Running WinHTTP request handle, guarded by FLock
    FSession       : Pointer;      // WinHTTP session, used by the worker only
    FCallback      : TLastFmBioEvent;

    function  IsCancelled(AGeneration: Integer): Boolean;
    procedure CloseActiveRequest;
    procedure PostResult(AGeneration: Integer; const AArtistName, ABioText, AImagePath: string);
    procedure DrainResults;
    function  HttpGet(const AUrl: string; AGeneration: Integer; AMaxBytes: Int64;
      ADest: TStream; ANoCache: Boolean; out AStatus: Integer): Boolean;
    procedure ProcessJob(const AArtistName: string; AForceRefresh: Boolean;
      const AApiKey: string; const AAlbums: TStringArray; AGeneration: Integer);
    function  FinderFetch(const AUrl: string): string;
  protected
    procedure Execute; override;
  public
    constructor Create(ACallback: TLastFmBioEvent);
    destructor Destroy; override;

    // UI thread only. AAlbums: some albums of the artist, which tell artists
    // of one name apart
    procedure RequestArtist(const AArtistName: string; AForceRefresh: Boolean;
      const AAlbums: TStringArray = nil);
    procedure Cancel;
  end;

// Utility exports
function SanitizeFolderName(const S: string): string;
function ExtractFirstArtist(const AArtist: string): string;
function CleanArtistSearchName(const AArtist: string): string;
function SimpleURLEncode(const S: string): string;
// MusicInfo folder (with trailing delimiter) of an artist, in the
// same order the scraper uses its caches. Artist Info saves edited bios and
// own pictures there, so they end up in the folder that is shown.
function ResolveArtistCacheDir(const AArtist: string): string;

type
  TBioSource = (bsNone, bsLastFm, bsWikipedia, bsWikidata);

// Reads the answer of Wikipedia's page query (extracts + pageprops,
// formatversion 2). True with the introduction as paragraphs, the page's title
// and its Wikidata item when the page exists, is no disambiguation page and
// has a text. AIsDisambiguation tells a disambiguation page from a missing one.
function ParseWikipediaIntro(const AJson: string; out AText, ATitle, AItemID: string;
  out AIsDisambiguation: Boolean): Boolean;
function WikipediaPageUrl(const ATitle: string; const ALang: string = 'en'): string;
// The language of an article address as WikipediaPageUrl makes it ('en',
// 'nl' ...), '' for any other address - only such an address is opened
function WikipediaLanguageOfUrl(const AUrl: string): string;
// The second language of artist texts for a setting (ARTIST_LANG_OPTIONS):
// for the automatic choice the first of this PC's languages that is not
// English (WindowsLanguages), else the chosen one, '' for none and for
// English - an artist without an English article is looked up in it
function OtherWikiLanguage(const ASetting: string = 'auto'): string;
// What Windows says of the user's languages, the most telling first: the
// display language, the preferred languages, the regional format, and the
// main language of the country that is set
function WindowsLanguages: TStringArray;
// a language's English name ("Dutch"), its code in capitals when Windows
// does not know it
function LanguageEnglishName(const ALang: string): string;
// Wikidata's one-line description as the text of an artist without an
// article: a sentence that begins with a capital and ends with a full stop
function ArtistDescriptionText(const ADescription: string): string;
// True when that description may be the artist's text: there is one, its
// item is known, and the finder found NO article - an article that only
// could not be fetched this time must not be replaced by one line
function DescriptionStandsIn(const AArticleTitle, ADescription, AItem: string): Boolean;
// True when a request got no answer to judge by: none at all, or the
// server's word that it cannot answer now (too busy, an error of its own).
// A "not found" is an answer.
function RequestWentUnanswered(AGot: Boolean; AStatus: Integer): Boolean;
// Reads the answer of Last.fm's artist.getinfo. The biography as plain text,
// or '' with AErrorMsg: ERR_BIO_NOT_FOUND when Last.fm does not know the
// artist or has no text for it, ERR_LASTFM_KEY_REJECTED for a key it does not
// accept, ERR_LASTFM_NEEDS_PRO for a key whose owner has no Pro subscription
// (Last.fm answers only scrobbling for such keys), else what went wrong.
function ParseLastFmBio(const AJson: string; out AErrorMsg: string): string;
function LastFmArtistUrl(const AArtist: string): string;
// Where the saved biography in AArtistDir (with trailing delimiter) came
// from: bsNone without one or for the user's own text. AUrl is the article's
// address for bsWikipedia and the item's page for bsWikidata (the one-line
// description of an artist without an article), else ''. A downloaded text
// without a source file is Last.fm's; with one that names no page of the
// wikis it is bsNone.
function ArtistBioSource(const AArtistDir: string; out AUrl: string): TBioSource;
// GetJSON for an answer from the web; an answer nested deeper than 64
// levels (outside its texts) raises an exception like any broken answer -
// the JSON reader calls itself once per level and would run out of stack
function GetCheckedJSON(const AJson: string): TJSONData;
// The address of a picture named in a web answer, to be fetched over https
// only: an http address in its https form, any other scheme ''
function SecurePictureUrl(const AUrl: string): string;
// What the program calls itself in its requests: its name and version and
// where its maker is found, as the services ask of every program
function HttpUserAgent: string;
// True for an address of MusicBrainz, which takes one request a second
function IsMusicBrainzUrl(const AUrl: string): Boolean;
// The ids kept for an artist in AArtistDir (with trailing delimiter)
function LoadArtistIds(const AArtistDir: string): TArtistIds;
procedure SaveArtistIds(const AArtistDir: string; const AIds: TArtistIds);
// The credit of the downloaded picture in AArtistDir: who made it, its
// licence and the address of its page ('' unless it is a file page of the
// wikis). False without a picture, for the user's own and for one saved
// without a credit.
function ArtistPictureCredit(const AArtistDir: string; out AUrl, AAuthor, ALicence: string): Boolean;
procedure SaveArtistPictureCredit(const AArtistDir: string; const AInfo: TPictureInfo);

// An artist for whom a lookup found no text is not asked again for a while
// (EmptyLookupMemoryMs; never across a restart, and not with another key).
// True for a text that says "nothing found" - not for one that says the
// lookup itself failed (no connection, a refused key):
function IsEmptyLookupText(const AText: string): Boolean;
// ALang: the second language the lookup asked in ('' = none) - with another
// one the answer may be another
procedure NoteArtistLookupEmpty(const AArtist, AApiKey, AText: string; const ALang: string = '');
// True with the text of that lookup while it is remembered
function ArtistLookupWasEmpty(const AArtist, AApiKey: string; out AText: string;
  const ALang: string = ''): Boolean;
procedure ForgetEmptyArtistLookups;

var
  // stands in for the PC's language: a test sets it ('-' = none)
  WikiLanguageOverride: string = '';
  EmptyLookupMemoryMs: QWord = 60 * 60 * 1000;
  // the clock of that memory (a test sets its own)
  EmptyLookupClock: function: QWord = nil;

implementation

uses
  uAppStrings, uAppConsts, uMetaUtils, uOSUtils, uVersionHelper;

var
  // The key for which Last.fm asked for a Pro subscription; used by the
  // worker thread only (Artist Info has one window, so one worker at a time)
  LastFmProRefusedKey: string = '';

type
  TEmptyLookup = record
    Key, Text: string;
    At: QWord;
  end;

var
  EmptyLookups: array of TEmptyLookup;
  EmptyLock: TRTLCriticalSection;

function EmptyNow: QWord;
begin
  if Assigned(EmptyLookupClock) then Result := EmptyLookupClock() else Result := GetTickCount64;
end;

function EmptyKey(const AArtist, AApiKey, ALang: string): string;
begin
  Result := UTF8Encode(WideLowerCase(UTF8Decode(Trim(AArtist)))) + #1 + AApiKey + #1 + ALang;
end;

function IsEmptyLookupText(const AText: string): Boolean;
var
  T: string;
begin
  T := Trim(AText);
  Result := (T = ERR_BIO_NOT_FOUND) or (T = LBL_BIO_UNAVAILABLE) or (T = ERR_LASTFM_MISSING_API_KEY);
end;

procedure NoteArtistLookupEmpty(const AArtist, AApiKey, AText: string; const ALang: string);
var
  K: string;
  I, N: Integer;
begin
  if (Trim(AArtist) = '') or not IsEmptyLookupText(AText) then Exit;
  K := EmptyKey(AArtist, AApiKey, ALang);
  EnterCriticalSection(EmptyLock);
  try
    N := Length(EmptyLookups);
    for I := 0 to N - 1 do
      if EmptyLookups[I].Key = K then
      begin
        EmptyLookups[I].Text := AText;
        EmptyLookups[I].At := EmptyNow;
        Exit;
      end;
    SetLength(EmptyLookups, N + 1);
    EmptyLookups[N].Key := K;
    EmptyLookups[N].Text := AText;
    EmptyLookups[N].At := EmptyNow;
  finally
    LeaveCriticalSection(EmptyLock);
  end;
end;

function ArtistLookupWasEmpty(const AArtist, AApiKey: string; out AText: string;
  const ALang: string): Boolean;
var
  K: string;
  I: Integer;
begin
  Result := False;
  AText := '';
  K := EmptyKey(AArtist, AApiKey, ALang);
  EnterCriticalSection(EmptyLock);
  try
    for I := 0 to High(EmptyLookups) do
      if EmptyLookups[I].Key = K then
      begin
        Result := EmptyNow - EmptyLookups[I].At < EmptyLookupMemoryMs;
        if Result then AText := EmptyLookups[I].Text;
        Exit;
      end;
  finally
    LeaveCriticalSection(EmptyLock);
  end;
end;

procedure ForgetEmptyArtistLookups;
begin
  EnterCriticalSection(EmptyLock);
  try
    EmptyLookups := nil;
  finally
    LeaveCriticalSection(EmptyLock);
  end;
end;

// =============================================================================
// Minimal WinHTTP declarations (winhttp.dll is a standard
// Windows system DLL; FPC ships no import unit for it).
// =============================================================================
type
  HINTERNET = Pointer;

  {$PACKRECORDS C}
  TAL_URL_COMPONENTS = record
    dwStructSize      : DWORD;
    lpszScheme        : PWideChar;
    dwSchemeLength    : DWORD;
    nScheme           : Integer;
    lpszHostName      : PWideChar;
    dwHostNameLength  : DWORD;
    nPort             : Word;
    lpszUserName      : PWideChar;
    dwUserNameLength  : DWORD;
    lpszPassword      : PWideChar;
    dwPasswordLength  : DWORD;
    lpszUrlPath       : PWideChar;
    dwUrlPathLength   : DWORD;
    lpszExtraInfo     : PWideChar;
    dwExtraInfoLength : DWORD;
  end;
  {$PACKRECORDS DEFAULT}

const
  WINHTTP_DLL                         = 'winhttp.dll';
  AL_WINHTTP_ACCESS_TYPE_DEFAULT_PROXY   = 0;
  AL_WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY = 4;   // Windows 8.1+ (system proxy settings)
  AL_WINHTTP_FLAG_SECURE              = $00800000;
  AL_INTERNET_SCHEME_HTTPS            = 2;
  AL_WINHTTP_QUERY_STATUS_CODE        = 19;
  AL_WINHTTP_QUERY_FLAG_NUMBER        = $20000000;

  // Timeouts (ms)
  HTTP_TIMEOUT_RESOLVE = 5000;
  HTTP_TIMEOUT_CONNECT = 5000;
  HTTP_TIMEOUT_SEND    = 10000;
  HTTP_TIMEOUT_RECEIVE = 10000;

  // Response size limits
  MAX_JSON_BYTES  = 4 * BYTES_PER_MB;
  MAX_IMAGE_BYTES = 25 * BYTES_PER_MB;

  HTTP_AGENT_NAME    = 'Aulumic';
  HTTP_AGENT_CONTACT = 'https://aulumic.nl';
  MUSICBRAINZ_HOST   = 'https://musicbrainz.org/';
  // MusicBrainz refuses every request of an address that sends more than
  // one a second; a little more room than that
  MUSICBRAINZ_PACE_MS = 1100;
  // it answers 503 while its servers are busy: tried again once, soon - a
  // longer wait would hold back the text, which the guessed title finds too
  MUSICBRAINZ_RETRIES  = 1;
  MUSICBRAINZ_RETRY_MS = 1500;
  // a picture is asked for at this width, one of the wikis' standard sizes
  PICTURE_WIDTH = 960;

var
  // when the last request to MusicBrainz ended (worker only)
  MusicBrainzAskedAt: QWord = 0;
  MusicBrainzAsked: Boolean = False;

function HttpUserAgent: string;
var
  V: string;
begin
  // a program file without version information has none to name
  V := Trim(GetAppVersion);
  Result := HTTP_AGENT_NAME;
  if (V <> '') and (V[1] in ['0'..'9']) then Result := Result + '/' + V;
  Result := Result + ' ( ' + HTTP_AGENT_CONTACT + ' )';
end;

function IsMusicBrainzUrl(const AUrl: string): Boolean;
begin
  Result := SameText(Copy(AUrl, 1, Length(MUSICBRAINZ_HOST)), MUSICBRAINZ_HOST);
end;

function LoadArtistIds(const AArtistDir: string): TArtistIds;
var
  L: TStringList;
begin
  Result.MbId := '';
  Result.Item := '';
  if not FileExists(AArtistDir + FILE_ARTIST_IDS) then Exit;
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(AArtistDir + FILE_ARTIST_IDS, TEncoding.UTF8);
      Result := ArtistIdsFromText(L.Text);
    except
      // a file that cannot be read: the artist is looked up again
    end;
  finally
    L.Free;
  end;
end;

function ArtistPictureCredit(const AArtistDir: string; out AUrl, AAuthor, ALicence: string): Boolean;
var
  L: TStringList;
begin
  Result := False;
  AUrl := '';
  AAuthor := '';
  ALicence := '';
  if (AArtistDir = '') or (not FileExists(AArtistDir + FILE_ARTIST_IMAGE)) or
     FileExists(AArtistDir + FILE_ARTIST_IMAGE_USER) or
     (not FileExists(AArtistDir + FILE_ARTIST_IMAGE_SOURCE)) then
    Exit;
  L := TStringList.Create;
  try
    try
      L.LoadFromFile(AArtistDir + FILE_ARTIST_IMAGE_SOURCE, TEncoding.UTF8);
    except
      Exit;
    end;
    if L.Count > 0 then AUrl := Trim(L[0]);
    if L.Count > 1 then AAuthor := CleanCreditText(L[1]);
    if L.Count > 2 then ALicence := CleanCreditText(L[2]);
    // the address is opened in the browser: only a file page of the wikis
    if not IsPicturePageUrl(AUrl) then AUrl := '';
    Result := (AUrl <> '') or (AAuthor <> '') or (ALicence <> '');
  finally
    L.Free;
  end;
end;

procedure SaveArtistPictureCredit(const AArtistDir: string; const AInfo: TPictureInfo);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Add(AInfo.PageUrl);
    L.Add(CleanCreditText(AInfo.Author));
    L.Add(CleanCreditText(AInfo.Licence));
    try
      SaveStringsAtomic(L, AArtistDir + FILE_ARTIST_IMAGE_SOURCE, TEncoding.UTF8);
    except
      // the picture then shows without its credit line
    end;
  finally
    L.Free;
  end;
end;

procedure SaveArtistIds(const AArtistDir: string; const AIds: TArtistIds);
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    L.Text := ArtistIdsToText(AIds);
    if L.Count = 0 then Exit;
    try
      if not DirectoryExists(AArtistDir) then ForceDirectories(AArtistDir);
      SaveStringsAtomic(L, AArtistDir + FILE_ARTIST_IDS, TEncoding.UTF8);
    except
      // not kept: the artist is looked up again next time
    end;
  finally
    L.Free;
  end;
end;

function AL_WinHttpOpen(pszAgentW: PWideChar; dwAccessType: DWORD; pszProxyW,
  pszProxyBypassW: PWideChar; dwFlags: DWORD): HINTERNET; stdcall;
  external WINHTTP_DLL name 'WinHttpOpen';
function AL_WinHttpConnect(hSession: HINTERNET; pswzServerName: PWideChar;
  nServerPort: Word; dwReserved: DWORD): HINTERNET; stdcall;
  external WINHTTP_DLL name 'WinHttpConnect';
function AL_WinHttpOpenRequest(hConnect: HINTERNET; pwszVerb, pwszObjectName,
  pwszVersion, pwszReferrer: PWideChar; ppwszAcceptTypes: Pointer;
  dwFlags: DWORD): HINTERNET; stdcall;
  external WINHTTP_DLL name 'WinHttpOpenRequest';
function AL_WinHttpSendRequest(hRequest: HINTERNET; lpszHeaders: PWideChar;
  dwHeadersLength: DWORD; lpOptional: Pointer; dwOptionalLength,
  dwTotalLength: DWORD; dwContext: PtrUInt): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpSendRequest';
function AL_WinHttpReceiveResponse(hRequest: HINTERNET; lpReserved: Pointer): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpReceiveResponse';
function AL_WinHttpQueryHeaders(hRequest: HINTERNET; dwInfoLevel: DWORD;
  pwszName: PWideChar; lpBuffer: Pointer; var lpdwBufferLength: DWORD;
  lpdwIndex: Pointer): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpQueryHeaders';
function AL_WinHttpQueryDataAvailable(hRequest: HINTERNET;
  var lpdwNumberOfBytesAvailable: DWORD): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpQueryDataAvailable';
function AL_WinHttpReadData(hRequest: HINTERNET; lpBuffer: Pointer;
  dwNumberOfBytesToRead: DWORD; var lpdwNumberOfBytesRead: DWORD): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpReadData';
function AL_WinHttpSetTimeouts(hInternet: HINTERNET; nResolveTimeout,
  nConnectTimeout, nSendTimeout, nReceiveTimeout: Integer): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpSetTimeouts';
function AL_WinHttpCloseHandle(hInternet: HINTERNET): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpCloseHandle';
function AL_WinHttpCrackUrl(pwszUrl: PWideChar; dwUrlLength: DWORD;
  dwFlags: DWORD; var lpUrlComponents: TAL_URL_COMPONENTS): BOOL; stdcall;
  external WINHTTP_DLL name 'WinHttpCrackUrl';

type
  PLastFmResult = ^TLastFmResult;
  TLastFmResult = record
    Generation : Integer;
    ArtistName : string;
    BioText    : string;
    ImagePath  : string;
  end;

{ --- Global Utilities --- }

function ExtractFirstArtist(const AArtist: string): string;
var
  p: integer;
begin
  Result := Trim(AArtist);
  p := Pos(';', Result);
  if p > 0 then
    Result := Trim(Copy(Result, 1, p - 1));

  if Result = '' then
    Result := LBL_UNKNOWN_ARTIST;
end;

// =============================================================================
// Cleans performer strings:
// 1. Strips everything between (), [], and {} including the brackets.
// 2. Strips '-' (or en-dash / em-dash) and everything behind it.
// =============================================================================
function CleanArtistSearchName(const AArtist: string): string;
var
  I, OutLen, Depth, DashPos: integer;
  WorkStr: string;
  C: Char;
begin
  WorkStr := Trim(AArtist);
  if WorkStr = '' then
    Exit('');

  // 1. Strip everything between (), [], and {} and collapse double spaces in one pass
  SetLength(Result, Length(WorkStr));
  OutLen      := 0;
  Depth       := 0;

  for I := 1 to Length(WorkStr) do
  begin
    C := WorkStr[I];
    case C of
      '(', '[', '{':
        begin
          Inc(Depth);
        end;
      ')', ']', '}':
        begin
          if Depth > 0 then
            Dec(Depth);
        end;
      else
        if Depth = 0 then
        begin
          if (C = ' ') and ((OutLen = 0) or (Result[OutLen] = ' ')) then
            Continue;
          Inc(OutLen);
          Result[OutLen] := C;
        end;
    end;
  end;

  while (OutLen > 0) and (Result[OutLen] = ' ') do
    Dec(OutLen);
  SetLength(Result, OutLen);

  if Result = '' then
    Exit('');

  // Only run UTF-8 dash replacements if multi-byte dash prefix exists
  if Pos(#$E2#$80, Result) > 0 then
  begin
    Result := StringReplace(Result, #$E2#$80#$93, ' - ', [rfReplaceAll]);
    Result := StringReplace(Result, #$E2#$80#$94, ' - ', [rfReplaceAll]);
  end;

  // 2. Strip '- <instrument>' suffix after the name
  // Only a spaced dash separates a suffix ("Jean-Luc Ponty -
  // Violin"). An unspaced '-' would cut hyphenated names
  // ("Jay-Z" -> "Jay", "a-ha" -> "a", "Wu-Tang Clan" -> "Wu"), so they would be
  // looked up and cached as another artist.
  DashPos := Pos(' -', Result);
  if DashPos = 0 then
    DashPos := Pos('- ', Result);

  if DashPos > 0 then
    Result := Trim(Copy(Result, 1, DashPos - 1));
end;

function SimpleURLEncode(const S: string): string;
const
  HEX_CHARS: array[0..15] of Char = '0123456789ABCDEF';
var
  I, OutIdx: integer;
  C: Char;
begin
  if S = '' then
    Exit('');

  // Single-pass pre-allocated buffer
  SetLength(Result, Length(S) * 3);
  OutIdx := 0;

  for I := 1 to Length(S) do
  begin
    C := S[I];
    if C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~'] then
    begin
      Inc(OutIdx);
      Result[OutIdx] := C;
    end
    else
    begin
      Inc(OutIdx);
      Result[OutIdx] := '%';
      Inc(OutIdx);
      Result[OutIdx] := HEX_CHARS[Ord(C) shr 4];
      Inc(OutIdx);
      Result[OutIdx] := HEX_CHARS[Ord(C) and $0F];
    end;
  end;

  SetLength(Result, OutIdx);
end;

function StripHTML(const S: string): string;
var
  I, OutLen, ReadMorePos: integer;
  InTag: boolean;
begin
  if S = '' then
    Exit('');

  // Single-pass buffer allocation instead of char-by-char reallocation
  SetLength(Result, Length(S));
  OutLen := 0;
  InTag  := False;

  for I := 1 to Length(S) do
  begin
    if S[I] = '<' then
      InTag := True
    else if S[I] = '>' then
      InTag := False
    else if not InTag then
    begin
      Inc(OutLen);
      Result[OutLen] := S[I];
    end;
  end;

  SetLength(Result, OutLen);

  // Only scan for HTML entities if '&' is actually present
  if Pos('&', Result) > 0 then
  begin
    Result := StringReplace(Result, '&quot;', '"', [rfReplaceAll]);
    Result := StringReplace(Result, '&amp;', '&', [rfReplaceAll]);
    Result := StringReplace(Result, '&apos;', '''', [rfReplaceAll]);
    Result := StringReplace(Result, '&#39;', '''', [rfReplaceAll]);
    Result := StringReplace(Result, '&nbsp;', ' ', [rfReplaceAll]);
    Result := StringReplace(Result, '&lt;', '<', [rfReplaceAll]);
    Result := StringReplace(Result, '&gt;', '>', [rfReplaceAll]);
  end;

  ReadMorePos := Pos('Read more on Last.fm', Result);
  if ReadMorePos > 0 then
    SetLength(Result, ReadMorePos - 1);

  Result := Trim(Result);
end;

function SanitizeFolderName(const S: string): string;
var
  I: integer;
begin
  Result := Trim(S);
  for I := Length(Result) downto 1 do
  begin
    if Result[I] in [#0..#31, '<', '>', ':', '"', '/', '\', '|', '?', '*'] then
      Result[I] := '_';
  end;

  // Windows silently strips trailing periods and spaces from directory
  // names (breaking cache paths for artists like "R.E.M." or "St. Vincent").
  while (Length(Result) > 0) and (Result[Length(Result)] in ['.', ' ']) do
    Result[Length(Result)] := '_';

  if Result = '' then
    Result := '_';

  // Windows cannot create a folder named after a device
  // ("Nul", "Aux", "Con.Funk", ...). A leading underscore makes the name legal.
  if IsReservedDeviceName(Result) then
    Result := '_' + Result;
end;

function ResolveArtistCacheDir(const AArtist: string): string;
var
  FirstArtist, Cleaned, PrimaryDir, FallbackDir: string;
begin
  FirstArtist := ExtractFirstArtist(AArtist);
  Cleaned     := CleanArtistSearchName(FirstArtist);

  if (Cleaned = '') or (Cleaned = FirstArtist) then
    Exit(AppMusicInfoDir + SanitizeFolderName(FirstArtist) + DirectorySeparator);

  // Same priority as ProcessJob: cleaned name first, the full name as fallback
  PrimaryDir  := AppMusicInfoDir + SanitizeFolderName(Cleaned) + DirectorySeparator;
  FallbackDir := AppMusicInfoDir + SanitizeFolderName(FirstArtist) + DirectorySeparator;

  if FileExists(PrimaryDir + FILE_ARTIST_BIO) then
    Result := PrimaryDir
  else if FileExists(FallbackDir + FILE_ARTIST_BIO) then
    Result := FallbackDir
  else if FileExists(PrimaryDir + FILE_ARTIST_IMAGE) then
    Result := PrimaryDir
  else if FileExists(FallbackDir + FILE_ARTIST_IMAGE) then
    Result := FallbackDir
  else
    Result := PrimaryDir;   // where a new lookup saves first
end;

const
  // a title may be 255 bytes, each three characters once encoded
  WIKIPEDIA_URL_MAX     = 1200;
  WIKIPEDIA_HOST_TAIL   = '.wikipedia.org';
  WIKIPEDIA_PAGE_PATH   = '/wiki/';
  WIKIPEDIA_INTRO_QUERY = '/w/api.php?action=query' +
    '&prop=extracts%7Cpageprops&exintro=1&explaintext=1&redirects=1' +
    '&format=json&formatversion=2&titles=';
  // A shorter text is a stub line, not a biography
  WIKIPEDIA_MIN_INTRO   = 40;

function ParseLastFmBio(const AJson: string; out AErrorMsg: string): string;
const
  LASTFM_ERR_NOT_FOUND   = 6;   // "The artist you supplied could not be found"
  LASTFM_ERR_INVALID_KEY = 10;
  LASTFM_ERR_BLOCKED_KEY = 26;
  LASTFM_ERR_NEEDS_PRO   = 33;  // the key's owner has no Pro subscription
var
  Root, Node: TJSONData;
begin
  Result    := '';
  AErrorMsg := '';
  try
    Root := GetCheckedJSON(AJson);
    try
      if not Assigned(Root) then
      begin
        AErrorMsg := ERR_LASTFM_GENERIC;
        Exit;
      end;

      Node := Root.FindPath('error');
      if Assigned(Node) then
      begin
        if (Node.JSONType = jtNumber) and
           ((Node.AsInteger = LASTFM_ERR_INVALID_KEY) or (Node.AsInteger = LASTFM_ERR_BLOCKED_KEY)) then
          AErrorMsg := ERR_LASTFM_KEY_REJECTED
        else if (Node.JSONType = jtNumber) and (Node.AsInteger = LASTFM_ERR_NEEDS_PRO) then
          AErrorMsg := ERR_LASTFM_NEEDS_PRO
        else if (Node.JSONType = jtNumber) and (Node.AsInteger = LASTFM_ERR_NOT_FOUND) then
          AErrorMsg := ERR_BIO_NOT_FOUND
        else
        begin
          Node := Root.FindPath('message');
          if Assigned(Node) and (Node.JSONType = jtString) then
            AErrorMsg := ERR_LASTFM_API_PREFIX + Node.AsString
          else
            AErrorMsg := ERR_LASTFM_GENERIC;
        end;
        Exit;
      end;

      Node := Root.FindPath('artist.bio.content');
      if Assigned(Node) and (Node.JSONType = jtString) and (Trim(Node.AsString) <> '') then
        Result := StripHTML(Node.AsString);
      // An artist Last.fm knows without a text
      if Result = '' then
        AErrorMsg := ERR_BIO_NOT_FOUND;
    finally
      Root.Free;
    end;
  except
    on E: Exception do
    begin
      Result    := '';
      AErrorMsg := ERR_LASTFM_PARSE_PREFIX + E.Message;
    end;
  end;
end;

function ParseWikipediaIntro(const AJson: string; out AText, ATitle, AItemID: string;
  out AIsDisambiguation: Boolean): Boolean;
var
  Root, Page, Node: TJSONData;
  Lines: TStringList;
  I: Integer;
  Para: string;
begin
  Result            := False;
  AText             := '';
  ATitle            := '';
  AItemID           := '';
  AIsDisambiguation := False;
  if Trim(AJson) = '' then
    Exit;

  try
    Root := GetCheckedJSON(AJson);
    try
      if (Root = nil) or (Root.JSONType <> jtObject) then
        Exit;
      Page := Root.FindPath('query.pages[0]');
      if (Page = nil) or (Page.JSONType <> jtObject) or
         (Page.FindPath('missing') <> nil) or (Page.FindPath('invalid') <> nil) then
        Exit;

      if Page.FindPath('pageprops.disambiguation') <> nil then
      begin
        AIsDisambiguation := True;
        Exit;
      end;

      Node := Page.FindPath('title');
      if Assigned(Node) and (Node.JSONType = jtString) then
        ATitle := Trim(Node.AsString);
      Node := Page.FindPath('pageprops.wikibase_item');
      if Assigned(Node) and (Node.JSONType = jtString) then
        AItemID := Trim(Node.AsString);
      Node := Page.FindPath('extract');
      if Assigned(Node) and (Node.JSONType = jtString) then
      begin
        // One line per paragraph; an empty line between them reads better
        Lines := TStringList.Create;
        try
          Lines.Text := Node.AsString;
          for I := 0 to Lines.Count - 1 do
          begin
            Para := Trim(Lines[I]);
            if Para = '' then
              Continue;
            if AText <> '' then
              AText := AText + LineEnding + LineEnding;
            AText := AText + Para;
          end;
        finally
          Lines.Free;
        end;
      end;

      Result := (ATitle <> '') and (Length(AText) >= WIKIPEDIA_MIN_INTRO);
      if not Result then
        AText := '';
    finally
      Root.Free;
    end;
  except
    Result := False;
    AText  := '';
  end;
end;

function GetLocaleInfoEx(lpLocaleName: PWideChar; LCType: DWORD; lpLCData: PWideChar;
  cchData: Integer): Integer; stdcall; external 'kernel32.dll' name 'GetLocaleInfoEx';

function GetUserDefaultUILanguage: Word; stdcall; external 'kernel32.dll' name 'GetUserDefaultUILanguage';

function GetUserPreferredUILanguages(dwFlags: DWORD; pulNumLanguages: PULONG; pwszLanguagesBuffer: PWideChar;
  pcchLanguagesBuffer: PULONG): BOOL; stdcall; external 'kernel32.dll' name 'GetUserPreferredUILanguages';
function GetUserDefaultLocaleName(lpLocaleName: PWideChar; cchLocaleName: Integer): Integer; stdcall;
  external 'kernel32.dll' name 'GetUserDefaultLocaleName';
function GetUserGeoID(GeoClass: DWORD): LongInt; stdcall; external 'kernel32.dll' name 'GetUserGeoID';
function GetGeoInfoW(Location: LongInt; GeoType: DWORD; lpGeoData: PWideChar; cchData: Integer;
  LangId: Word): Integer; stdcall; external 'kernel32.dll' name 'GetGeoInfoW';

function WindowsLanguages: TStringArray;
const
  LOCALE_SISO639LANGNAME = $59;
  MUI_LANGUAGE_NAME      = $8;
  GEOCLASS_NATION        = 16;
  GEO_ISO2               = 4;
  GEOID_NOT_AVAILABLE    = -1;
var
  Buf: array[0..1023] of WideChar;
  N, Geo: Integer;
  Count, Size: ULONG;
  P: PWideChar;

  procedure Add(const S: string);
  begin
    if S = '' then Exit;
    SetLength(Result, Length(Result) + 1);
    Result[High(Result)] := S;
  end;

begin
  Result := nil;
  // the language Windows is shown in
  N := GetLocaleInfoW(MAKELCID(GetUserDefaultUILanguage, SORT_DEFAULT), LOCALE_SISO639LANGNAME, @Buf[0], Length(Buf));
  if N > 1 then Add(UTF8Encode(UnicodeString(PWideChar(@Buf[0]))));
  // the preferred languages: names one after another, an empty one at the end
  Count := 0;
  Size := Length(Buf);
  FillChar(Buf, SizeOf(Buf), 0);
  if GetUserPreferredUILanguages(MUI_LANGUAGE_NAME, @Count, @Buf[0], @Size) then
  begin
    Buf[High(Buf)] := #0;
    Buf[High(Buf) - 1] := #0;
    P := @Buf[0];
    while (P^ <> #0) and (Length(Result) < 16) do
    begin
      Add(UTF8Encode(UnicodeString(P)));
      Inc(P, Length(UnicodeString(P)) + 1);
    end;
  end;
  // the regional format
  N := GetUserDefaultLocaleName(@Buf[0], 85);
  if N > 1 then Add(UTF8Encode(UnicodeString(PWideChar(@Buf[0]))));
  // the country
  Geo := GetUserGeoID(GEOCLASS_NATION);
  if Geo <> GEOID_NOT_AVAILABLE then
  begin
    N := GetGeoInfoW(Geo, GEO_ISO2, @Buf[0], 16, 0);
    if N > 1 then Add(LanguageOfCountry(UTF8Encode(UnicodeString(PWideChar(@Buf[0])))));
  end;
end;

function OtherWikiLanguage(const ASetting: string): string;
begin
  if ASetting = ARTIST_LANG_NONE then
    Exit('');
  if (ASetting <> '') and (ASetting <> ARTIST_LANG_AUTO) then
    Result := PickOtherLanguage([ASetting])
  else if WikiLanguageOverride <> '' then
    Result := PickOtherLanguage([WikiLanguageOverride])
  else
    Result := PickOtherLanguage(WindowsLanguages);
end;

function DescriptionStandsIn(const AArticleTitle, ADescription, AItem: string): Boolean;
begin
  Result := (AArticleTitle = '') and (Trim(ADescription) <> '') and IsWikidataItem(AItem);
end;

function RequestWentUnanswered(AGot: Boolean; AStatus: Integer): Boolean;
begin
  Result := (not AGot) or (AStatus <= 0) or (AStatus = 429) or (AStatus >= 500);
end;

function ArtistDescriptionText(const ADescription: string): string;
begin
  Result := Trim(ADescription);
  if Result = '' then Exit;
  if Result[1] in ['a'..'z'] then Result[1] := UpCase(Result[1]);
  if not (Result[Length(Result)] in ['.', '!', '?']) then Result := Result + '.';
end;

function LanguageEnglishName(const ALang: string): string;
const
  LOCALE_SENGLISHLANGUAGENAME = $1001;
var
  Buf: array[0..127] of WideChar;
  W: UnicodeString;
  N: Integer;
begin
  Result := UpperCase(ALang);
  if not IsWikiLanguage(ALang) then Exit;
  W := UnicodeString(ALang);
  if ALang = 'no' then W := 'nb';
  N := GetLocaleInfoEx(PWideChar(W), LOCALE_SENGLISHLANGUAGENAME, @Buf[0], Length(Buf));
  if N > 1 then Result := UTF8Encode(UnicodeString(PWideChar(@Buf[0])));
  // Windows names a language it does not know "Unknown Language (xx)"
  if (Result = '') or (Pos('Unknown', Result) = 1) then Result := UpperCase(ALang);
  if ALang = 'no' then Result := 'Norwegian';
end;

function WikipediaLanguageOfUrl(const AUrl: string): string;
var
  P, I: Integer;
  Lang, Rest: string;
begin
  Result := '';
  if (Copy(AUrl, 1, 8) <> 'https://') or (Length(AUrl) > WIKIPEDIA_URL_MAX) then Exit;
  P := Pos(WIKIPEDIA_HOST_TAIL + WIKIPEDIA_PAGE_PATH, AUrl);
  if P < 11 then Exit;
  Lang := Copy(AUrl, 9, P - 9);
  if not IsWikiLanguage(Lang) then Exit;
  Rest := Copy(AUrl, P + Length(WIKIPEDIA_HOST_TAIL + WIKIPEDIA_PAGE_PATH), MaxInt);
  if Rest = '' then Exit;
  for I := 1 to Length(Rest) do
    if not (Rest[I] in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '~', '%']) then Exit;
  Result := Lang;
end;

function WikipediaPageUrl(const ATitle: string; const ALang: string): string;
begin
  if (Trim(ATitle) = '') or not IsWikiLanguage(ALang) then
    Exit('');
  Result := 'https://' + ALang + WIKIPEDIA_HOST_TAIL + WIKIPEDIA_PAGE_PATH +
    SimpleURLEncode(StringReplace(Trim(ATitle), ' ', '_', [rfReplaceAll]));
end;

function LastFmArtistUrl(const AArtist: string): string;
var
  First, Cleaned: string;
begin
  First   := ExtractFirstArtist(AArtist);
  Cleaned := CleanArtistSearchName(First);
  if Cleaned = '' then
    Cleaned := First;
  Result := 'https://www.last.fm/music/' + SimpleURLEncode(Cleaned);
end;

function GetCheckedJSON(const AJson: string): TJSONData;
const
  MAX_DEPTH = 64;
var
  I, Depth: Integer;
  InText, Escaped: Boolean;
  Quote: Char;
begin
  Depth := 0;
  Quote := '"';
  InText := False;
  Escaped := False;
  for I := 1 to Length(AJson) do
  begin
    if InText then
    begin
      if Escaped then Escaped := False
      else if AJson[I] = '\' then Escaped := True
      else if AJson[I] = Quote then InText := False;
      Continue;
    end;
    case AJson[I] of
      // the reader takes a text in single quotes too; it ends at the quote it began with
      '"', '''':
        begin
          InText := True;
          Quote := AJson[I];
        end;
      '[', '{':
        begin
          Inc(Depth);
          if Depth > MAX_DEPTH then raise Exception.Create('The answer is nested too deep');
        end;
      ']', '}': Dec(Depth);
    end;
  end;
  Result := GetJSON(AJson);
end;
function SecurePictureUrl(const AUrl: string): string;
var
  U: string;
begin
  U := Trim(AUrl);
  if SameText(Copy(U, 1, 8), 'https://') then Result := U
  else if SameText(Copy(U, 1, 7), 'http://') then Result := 'https://' + Copy(U, 8, MaxInt)
  else Result := '';
end;

function ArtistBioSource(const AArtistDir: string; out AUrl: string): TBioSource;
var
  SL: TStringList;
  Line: string;
  I: Integer;
begin
  Result := bsNone;
  AUrl   := '';
  if (AArtistDir = '') or (not FileExists(AArtistDir + FILE_ARTIST_BIO)) or
     FileExists(AArtistDir + FILE_ARTIST_BIO_USER) then
    Exit;

  Result := bsLastFm;
  if not FileExists(AArtistDir + FILE_ARTIST_BIO_SOURCE) then
    Exit;

  Line := '';
  SL   := TStringList.Create;
  try
    try
      SL.LoadFromFile(AArtistDir + FILE_ARTIST_BIO_SOURCE, TEncoding.UTF8);
      if SL.Count > 0 then
        Line := Trim(SL[0]);
    except
      Line := '';
    end;
  finally
    SL.Free;
  end;

  // The address is opened in the browser: only an encoded article address
  // or the page of a Wikidata item
  if WikidataItemOfUrl(Line) <> '' then
  begin
    Result := bsWikidata;
    AUrl   := Line;
    Exit;
  end;
  // a source file that names no such page says nothing: no line, rather
  // than the name of another source
  if WikipediaLanguageOfUrl(Line) = '' then
    Exit(bsNone);

  Result := bsWikipedia;
  AUrl   := Line;
end;

{ TLastFmWorker }

constructor TLastFmWorker.Create(ACallback: TLastFmBioEvent);
begin
  // Create suspended so every field is initialized before Execute runs
  inherited Create(True);
  FreeOnTerminate := False;
  Priority        := tpLower;

  FLock          := SyncObjs.TCriticalSection.Create;
  FWakeEvent     := SyncObjs.TEvent.Create(nil, False, False, '');  // auto-reset
  FResults       := TList.Create;
  FGeneration    := 0;
  FHasJob        := False;
  FJobGeneration := 0;
  FActiveRequest := nil;
  FSession       := nil;
  FCallback      := ACallback;

  Start;
end;

destructor TLastFmWorker.Destroy;
var
  I: Integer;
begin
  // Invalidate every pending result, abort a running request, wake and wait
  FCallback := nil;
  InterlockedIncrement(FGeneration);
  Terminate;
  CloseActiveRequest;
  if Assigned(FWakeEvent) then
    FWakeEvent.SetEvent;
  WaitFor;
  TThread.RemoveQueuedEvents(Self);

  if Assigned(FResults) then
  begin
    for I := 0 to FResults.Count - 1 do
      Dispose(PLastFmResult(FResults[I]));
    FResults.Free;
  end;

  FWakeEvent.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TLastFmWorker.RequestArtist(const AArtistName: string; AForceRefresh: Boolean;
  const AAlbums: TStringArray);
var
  Gen    : Integer;
  ApiKey : string;
  Lang   : string;
  I      : Integer;
begin
  // Read the settings here, on the UI thread (never inside the worker)
  ApiKey := '';
  Lang   := OtherWikiLanguage;
  if Assigned(AppSettings) then
  begin
    ApiKey := Trim(AppSettings.Data.LastFmApiKey);
    Lang   := OtherWikiLanguage(AppSettings.Data.ArtistInfoLanguage);
  end;
  UniqueString(Lang);
  UniqueString(ApiKey);

  Gen := InterlockedIncrement(FGeneration);

  // Abort the download of an older request right away instead of waiting
  // for it to finish or time out - before the new job is there to be taken,
  // so it is never a request of the new job that is closed
  CloseActiveRequest;

  FLock.Enter;
  try
    FJobArtist := AArtistName;
    UniqueString(FJobArtist);
    FJobForce      := AForceRefresh;
    FJobApiKey     := ApiKey;
    FJobLang       := Lang;
    SetLength(FJobAlbums, Length(AAlbums));
    for I := 0 to High(AAlbums) do
    begin
      FJobAlbums[I] := AAlbums[I];
      UniqueString(FJobAlbums[I]);
    end;
    FJobGeneration := Gen;
    FHasJob        := True;
  finally
    FLock.Leave;
  end;

  FWakeEvent.SetEvent;
end;

procedure TLastFmWorker.Cancel;
begin
  InterlockedIncrement(FGeneration);
  FLock.Enter;
  try
    FHasJob := False;
  finally
    FLock.Leave;
  end;
  CloseActiveRequest;
end;

function TLastFmWorker.IsCancelled(AGeneration: Integer): Boolean;
begin
  Result := Terminated or (InterlockedCompareExchange(FGeneration, 0, 0) <> AGeneration);
end;

// Any thread. Closing a WinHTTP request handle from another thread is the
// documented way to abort a synchronous WinHTTP call that is in progress.
procedure TLastFmWorker.CloseActiveRequest;
begin
  if not Assigned(FLock) then
    Exit;
  FLock.Enter;
  try
    if FActiveRequest <> nil then
    begin
      AL_WinHttpCloseHandle(FActiveRequest);
      FActiveRequest := nil;
    end;
  finally
    FLock.Leave;
  end;
end;

// Worker thread: store a copy of the result and ask the UI thread to drain
procedure TLastFmWorker.PostResult(AGeneration: Integer;
  const AArtistName, ABioText, AImagePath: string);
var
  R: PLastFmResult;
begin
  if IsCancelled(AGeneration) then
    Exit;

  New(R);
  R^.Generation := AGeneration;
  R^.ArtistName := AArtistName;
  R^.BioText    := ABioText;
  R^.ImagePath  := AImagePath;
  UniqueString(R^.ArtistName);
  UniqueString(R^.BioText);
  UniqueString(R^.ImagePath);

  FLock.Enter;
  try
    FResults.Add(R);
  finally
    FLock.Leave;
  end;

  TThread.Queue(Self, @DrainResults);
end;

// UI thread: deliver every queued result that still belongs to the current
// request. Items are removed one at a time, so an exception raised by the
// callback can never leak the remaining items (they are delivered by the
// next queued DrainResults call or disposed in Destroy).
procedure TLastFmWorker.DrainResults;
var
  R          : PLastFmResult;
  Gen        : Integer;
  AName      : string;
  ABio       : string;
  AImage     : string;
  CurrentGen : Integer;
  Handler    : TLastFmBioEvent;
begin
  while True do
  begin
    R := nil;
    FLock.Enter;
    try
      if FResults.Count > 0 then
      begin
        R := PLastFmResult(FResults[0]);
        FResults.Delete(0);
      end;
    finally
      FLock.Leave;
    end;

    if R = nil then
      Break;

    Gen    := R^.Generation;
    AName  := R^.ArtistName;
    ABio   := R^.BioText;
    AImage := R^.ImagePath;
    Dispose(R);

    CurrentGen := InterlockedCompareExchange(FGeneration, 0, 0);
    Handler    := FCallback;
    if (Gen = CurrentGen) and (not Terminated) and
       (not Application.Terminated) and Assigned(Handler) then
      Handler(AName, ABio, AImage);
  end;
end;

// Worker thread: GET AUrl into ADest. Returns True when the complete body was
// received (any HTTP status; see AStatus). Aborts on cancellation, timeouts,
// or when the body exceeds AMaxBytes.
function TLastFmWorker.HttpGet(const AUrl: string; AGeneration: Integer;
  AMaxBytes: Int64; ADest: TStream; ANoCache: Boolean; out AStatus: Integer): Boolean;
const
  VERB_GET: UnicodeString = 'GET';
  NO_CACHE_HEADERS: UnicodeString = 'Cache-Control: no-cache'#13#10'Pragma: no-cache'#13#10;
var
  WUrl, Host, UrlPath, Extra, ObjName : UnicodeString;
  UC          : TAL_URL_COMPONENTS;
  HConnect    : HINTERNET;
  HRequest    : HINTERNET;
  Flags       : DWORD;
  StatusCode  : DWORD;
  StatusLen   : DWORD;
  Avail, Got  : DWORD;
  ReadNow     : DWORD;
  Total       : Int64;
  SendOK      : BOOL;
  Buf         : array[0..16383] of Byte;
begin
  Result  := False;
  AStatus := 0;
  if (FSession = nil) or (AUrl = '') or (not Assigned(ADest)) or IsCancelled(AGeneration) then
    Exit;

  WUrl := UTF8Decode(AUrl);

  UC := Default(TAL_URL_COMPONENTS);
  UC.dwStructSize      := SizeOf(UC);
  UC.dwSchemeLength    := DWORD($FFFFFFFF);
  UC.dwHostNameLength  := DWORD($FFFFFFFF);
  UC.dwUrlPathLength   := DWORD($FFFFFFFF);
  UC.dwExtraInfoLength := DWORD($FFFFFFFF);
  if not AL_WinHttpCrackUrl(PWideChar(WUrl), 0, 0, UC) then
    Exit;

  SetString(Host,    UC.lpszHostName,  UC.dwHostNameLength);
  SetString(UrlPath, UC.lpszUrlPath,   UC.dwUrlPathLength);
  SetString(Extra,   UC.lpszExtraInfo, UC.dwExtraInfoLength);
  ObjName := UrlPath + Extra;
  if ObjName = '' then
    ObjName := '/';
  if Host = '' then
    Exit;

  Flags := 0;
  if UC.nScheme = AL_INTERNET_SCHEME_HTTPS then
    Flags := AL_WINHTTP_FLAG_SECURE;

  HConnect := AL_WinHttpConnect(FSession, PWideChar(Host), UC.nPort, 0);
  if HConnect = nil then
    Exit;
  try
    HRequest := AL_WinHttpOpenRequest(HConnect, PWideChar(VERB_GET), PWideChar(ObjName),
                  nil, nil, nil, Flags);
    if HRequest = nil then
      Exit;

    // Publish the handle so Cancel / RequestArtist / Destroy can abort it
    FLock.Enter;
    try
      FActiveRequest := HRequest;
    finally
      FLock.Leave;
    end;

    try
      if IsCancelled(AGeneration) then
        Exit;

      if ANoCache then
        SendOK := AL_WinHttpSendRequest(HRequest, PWideChar(NO_CACHE_HEADERS),
                    DWORD($FFFFFFFF), nil, 0, 0, 0)
      else
        SendOK := AL_WinHttpSendRequest(HRequest, nil, 0, nil, 0, 0, 0);

      if (not SendOK) or IsCancelled(AGeneration) then
        Exit;
      if not AL_WinHttpReceiveResponse(HRequest, nil) then
        Exit;

      StatusCode := 0;
      StatusLen  := SizeOf(StatusCode);
      if AL_WinHttpQueryHeaders(HRequest,
           AL_WINHTTP_QUERY_STATUS_CODE or AL_WINHTTP_QUERY_FLAG_NUMBER,
           nil, @StatusCode, StatusLen, nil) then
        AStatus := Integer(StatusCode);

      Total := 0;
      repeat
        if IsCancelled(AGeneration) then
          Exit;

        Avail := 0;
        if not AL_WinHttpQueryDataAvailable(HRequest, Avail) then
          Exit;
        if Avail = 0 then
          Break;   // End of body

        while Avail > 0 do
        begin
          ReadNow := Avail;
          if ReadNow > SizeOf(Buf) then
            ReadNow := SizeOf(Buf);

          Got := 0;
          if not AL_WinHttpReadData(HRequest, @Buf[0], ReadNow, Got) then
            Exit;
          if Got = 0 then
            Break;

          Inc(Total, Got);
          if Total > AMaxBytes then
            Exit;

          ADest.WriteBuffer(Buf[0], Got);
          Dec(Avail, Got);
        end;
      until False;

      Result := not IsCancelled(AGeneration);
    finally
      // Close the request unless another thread already closed it to abort it
      FLock.Enter;
      try
        if FActiveRequest = HRequest then
        begin
          FActiveRequest := nil;
          AL_WinHttpCloseHandle(HRequest);
        end;
      finally
        FLock.Leave;
      end;
    end;
  finally
    AL_WinHttpCloseHandle(HConnect);
  end;
end;

procedure TLastFmWorker.Execute;
var
  HasJob   : Boolean;
  JArtist  : string;
  JForce   : Boolean;
  JApiKey  : string;
  JAlbums  : TStringArray;
  JGen     : Integer;
begin
  // One WinHTTP session for the lifetime of the worker. Prefer the system
  // proxy settings (Windows 8.1+), fall back to the WinHTTP default.
  FSession := AL_WinHttpOpen(PWideChar(UnicodeString(HttpUserAgent)),
                AL_WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, nil, nil, 0);
  if FSession = nil then
    FSession := AL_WinHttpOpen(PWideChar(UnicodeString(HttpUserAgent)),
                  AL_WINHTTP_ACCESS_TYPE_DEFAULT_PROXY, nil, nil, 0);
  if FSession <> nil then
    AL_WinHttpSetTimeouts(FSession, HTTP_TIMEOUT_RESOLVE, HTTP_TIMEOUT_CONNECT,
      HTTP_TIMEOUT_SEND, HTTP_TIMEOUT_RECEIVE);

  try
    while not Terminated do
    begin
      FWakeEvent.WaitFor(INFINITE);
      if Terminated then
        Break;

      FLock.Enter;
      try
        HasJob  := FHasJob;
        JArtist := FJobArtist;
        JForce  := FJobForce;
        JApiKey := FJobApiKey;
        JGen    := FJobGeneration;
        UniqueString(JArtist);
        UniqueString(JApiKey);
        JAlbums := FJobAlbums;
        FJobAlbums := nil;
        FNowLang := FJobLang;
        UniqueString(FNowLang);
        FHasJob := False;
      finally
        FLock.Leave;
      end;

      if (not HasJob) or IsCancelled(JGen) then
        Continue;

      // One failing lookup must never stop the worker
      try
        ProcessJob(JArtist, JForce, JApiKey, JAlbums, JGen);
      except
        // Swallow: the panel keeps its previous content
      end;
      // A request that arrived meanwhile left FWakeEvent signaled (auto-reset),
      // so the loop picks it up immediately.
    end;
  finally
    if FSession <> nil then
    begin
      AL_WinHttpCloseHandle(FSession);
      FSession := nil;
    end;
  end;
end;

// Worker thread: one lookup. It is cancelled through IsCancelled (not
// Terminated), delivers its result with PostResult (never Synchronize) and
// uses WinHTTP for the transport.
// Fetches an address for the finder, for the lookup being worked on.
// Requests to MusicBrainz keep their distance from each other; the wait ends
// at once when the lookup is cancelled.
function TLastFmWorker.FinderFetch(const AUrl: string): string;
var
  SS: TStringStream;
  Status, Tries: Integer;
  Wait: QWord;
  ToMusicBrainz, Got: Boolean;
begin
  Result := '';
  Got := False;
  ToMusicBrainz := IsMusicBrainzUrl(AUrl);
  Wait := MUSICBRAINZ_PACE_MS;
  Tries := 0;
  repeat
    if ToMusicBrainz then
      while MusicBrainzAsked and (GetTickCount64 - MusicBrainzAskedAt < Wait) do
      begin
        if IsCancelled(FNowGeneration) then Exit;
        Sleep(50);
      end;
    if IsCancelled(FNowGeneration) then Exit;

    Status := 0;
    SS := TStringStream.Create('');
    try
      try
        if HttpGet(AUrl, FNowGeneration, MAX_JSON_BYTES, SS, FNowForce, Status) and
           (Status = 200) and (not IsCancelled(FNowGeneration)) then
          Result := SS.DataString;
      except
        Result := '';
      end;
    finally
      SS.Free;
      if ToMusicBrainz then
      begin
        MusicBrainzAskedAt := GetTickCount64;
        MusicBrainzAsked := True;
      end;
    end;
    Inc(Tries);
    Wait := MUSICBRAINZ_RETRY_MS;
    Got := Got or (Status > 0);
  until (Result <> '') or (not ToMusicBrainz) or (Status <> 503) or (Tries > MUSICBRAINZ_RETRIES);
  if (Result = '') and RequestWentUnanswered(Got, Status) and (not IsCancelled(FNowGeneration)) then
    FNowUnanswered := True;
end;

procedure TLastFmWorker.ProcessJob(const AArtistName: string; AForceRefresh: Boolean;
  const AApiKey: string; const AAlbums: TStringArray; AGeneration: Integer);
var
  // the article the finder found for FinderName ('' = none), asked once a lookup
  // and the artist's Wikidata item ('' = not known)
  // and the language of that article ('en', or the PC's)
  // and the item's one-line description ('' = none)
  FinderName, FinderTitle, FinderItem, FinderLang, FinderDesc: string;
  FinderAsked: Boolean;
  ArtistDir, JsonFile: string;
  FirstArtist, CleanedArtist, PrimaryArtist, FallbackArtist, ActiveArtist: string;
  ResultText, ResultImagePath: string;
  ImageFound: boolean;
  BioWasAlreadyCached: boolean;
  NeedImageFetch: boolean;
  ProgressImage: string;
  KeepUserBio, UserImage: boolean;
  Remembered: boolean;
  RememberedText: string;

  function Cancelled: boolean;
  begin
    Result := IsCancelled(AGeneration);
  end;

  function IsValidDownloadedFile(const AFilePath: string; MinBytes: Int64 = 1024): boolean;
  var
    SearchRec: TSearchRec;
  begin
    Result := False;
    try
      if FindFirst(AFilePath, faAnyFile, SearchRec) = 0 then
      begin
        try
          Result := ((SearchRec.Attr and faDirectory) = 0) and (SearchRec.Size >= MinBytes);
        finally
          SysUtils.FindClose(SearchRec);
        end;
      end;
    except
      Result := False;
    end;
  end;

  // Returns the response body. When AcceptAnyStatus is False only HTTP 200
  // bodies are returned (the Last.fm API sends its JSON error messages with
  // 4xx codes, so that caller accepts any status).
  function DownloadHTTPSJSON(const AUrl: string; AcceptAnyStatus: boolean = False): string;
  var
    SS: TStringStream;
    Status: Integer;
    Got: Boolean;
  begin
    Result := '';
    if Cancelled then
      Exit;

    Got := False;
    Status := 0;
    SS := TStringStream.Create('');
    try
      try
        Got := HttpGet(AUrl, AGeneration, MAX_JSON_BYTES, SS, AForceRefresh, Status);
        if Got and (AcceptAnyStatus or (Status = 200)) and (not Cancelled) then
          Result := SS.DataString;
      except
        Result := '';
        Got := False;
      end;
    finally
      SS.Free;
    end;
    // nothing to judge by: this lookup is not remembered as "nothing found"
    if RequestWentUnanswered(Got, Status) and (not Cancelled) then
      FNowUnanswered := True;
  end;

  // ===========================================================================
  // Fast Disk-Cache Check (Zero Network I/O)
  // Checks if MusicInfo\<ACandidateName>\artist_bio.txt already exists on disk.
  // ===========================================================================
  function TryLoadCachedArtistBio(const ACandidateName: string): boolean;
  var
    CandidateDir, CandidateJson, LoadedBio: string;
    SL: TStringList;
  begin
    Result := False;
    if Cancelled or (ACandidateName = '') then
      Exit;

    CandidateDir  := AppMusicInfoDir + SanitizeFolderName(ACandidateName) + DirectorySeparator;
    CandidateJson := CandidateDir + FILE_ARTIST_BIO;

    if not FileExists(CandidateJson) then
      Exit;

    LoadedBio := '';
    SL        := TStringList.Create;
    try
      try
        SL.LoadFromFile(CandidateJson, TEncoding.UTF8);
        LoadedBio := Trim(SL.Text);
      except
        LoadedBio := '';
      end;
    finally
      SL.Free;
    end;

    if LoadedBio <> '' then
    begin
      ActiveArtist        := ACandidateName;
      ArtistDir           := CandidateDir;
      JsonFile            := CandidateJson;
      ResultImagePath     := CandidateDir + FILE_ARTIST_IMAGE;
      BioWasAlreadyCached := True;
      ResultText          := LoadedBio;
      Result              := True;
    end;
  end;

  // Uses &autocorrect=1 for Last.fm spelling/diacritic resolution
  function TryFetchLastFmBio(const ASearchArtist: string; out AErrorMsg: string): string;
  var
    JSONRaw: string;
  begin
    Result    := '';
    AErrorMsg := '';
    if Cancelled or (ASearchArtist = '') then
      Exit;
    // A key without Pro gets the same answer for every artist: not asked again
    // while the program runs, unless another key is entered
    if (LastFmProRefusedKey <> '') and (LastFmProRefusedKey = AApiKey) then
    begin
      AErrorMsg := ERR_LASTFM_NEEDS_PRO;
      Exit;
    end;

    // HTTPS, so the API key is never sent in clear text
    JSONRaw := '';
    try
      JSONRaw := DownloadHTTPSJSON('https://ws.audioscrobbler.com/2.0/?method=artist.getinfo&artist=' +
        SimpleURLEncode(ASearchArtist) + '&autocorrect=1&api_key=' + SimpleURLEncode(AApiKey) +
        '&format=json', True);
    except
      on E: Exception do
      begin
        AErrorMsg := ERR_LASTFM_NETWORK_PREFIX + E.Message;
        JSONRaw   := '';
      end;
      else
        JSONRaw := '';
    end;

    if (JSONRaw = '') and (AErrorMsg = '') and (not Cancelled) then
      AErrorMsg := ERR_LASTFM_NETWORK_PREFIX + ERR_LASTFM_NO_RESPONSE;

    if (JSONRaw = '') or Cancelled then
      Exit;

    Result := ParseLastFmBio(JSONRaw, AErrorMsg);
    if AErrorMsg = ERR_LASTFM_NEEDS_PRO then
      LastFmProRefusedKey := AApiKey;
  end;

  function WikipediaBioForName(const ACandidateName: string; out APageUrl: string): string; forward;

  function TryFetchAndSaveArtistBio(const ACandidateName: string): boolean;
  var
    SL: TStringList;
    CachedBioText, FetchedBio, ErrorText, WikiUrl: string;
  begin
    Result        := False;
    CachedBioText := '';
    FetchedBio    := '';
    ErrorText     := '';
    WikiUrl       := '';

    if Cancelled or (ACandidateName = '') then
      Exit;

    ActiveArtist        := ACandidateName;
    ArtistDir           := AppMusicInfoDir + SanitizeFolderName(ACandidateName) + DirectorySeparator;
    JsonFile            := ArtistDir + FILE_ARTIST_BIO;
    ResultImagePath     := ArtistDir + FILE_ARTIST_IMAGE;
    BioWasAlreadyCached := FileExists(JsonFile);

    try
      if BioWasAlreadyCached then
      begin
        SL := TStringList.Create;
        try
          try
            SL.LoadFromFile(JsonFile, TEncoding.UTF8);
            CachedBioText := Trim(SL.Text);
          except
            CachedBioText := '';
          end;
        finally
          SL.Free;
        end;
      end;

      if not Cancelled then
      begin
        if AApiKey <> '' then
          FetchedBio := TryFetchLastFmBio(ACandidateName, ErrorText);

        // Without a key, or when Last.fm has no text: Wikipedia. A rejected
        // key keeps its message, so that it gets noticed and replaced.
        if (FetchedBio = '') and (ErrorText <> ERR_LASTFM_KEY_REJECTED) and (not Cancelled) then
          FetchedBio := WikipediaBioForName(ACandidateName, WikiUrl);

        if (FetchedBio <> '') and (not Cancelled) then
        begin
          ResultText := FetchedBio;
          Result     := True;

          if not DirectoryExists(ArtistDir) then
            ForceDirectories(ArtistDir);

          // Skip the cache write when this lookup was cancelled, and write it
          // atomically so a reader never sees a half-written bio file
          if not Cancelled then
          begin
            SL := TStringList.Create;
            try
              try
                SL.Text := ResultText;
                if SaveStringsAtomic(SL, JsonFile, TEncoding.UTF8) then
                begin
                  SysUtils.DeleteFile(ArtistDir + FILE_ARTIST_BIO_USER);
                  // Where the text is from: the article's address, or no file
                  SysUtils.DeleteFile(ArtistDir + FILE_ARTIST_BIO_SOURCE);
                  if WikiUrl <> '' then
                  begin
                    SL.Text := WikiUrl;
                    // a text whose source cannot be kept would be credited
                    // wrongly at the next opening: it is fetched again then
                    if not SaveStringsAtomic(SL, ArtistDir + FILE_ARTIST_BIO_SOURCE, TEncoding.UTF8) then
                      SysUtils.DeleteFile(JsonFile);
                  end;
                end;
              except
              end;
            finally
              SL.Free;
            end;
          end;
        end
        else if CachedBioText <> '' then
        begin
          ResultText := CachedBioText;
          Result     := True;
        end
        else if AApiKey = '' then
          ResultText := ERR_LASTFM_MISSING_API_KEY
        else if ErrorText <> '' then
        begin
          ResultText := ErrorText;
        end;
      end;
    except
      on E: Exception do
      begin
        if CachedBioText <> '' then
        begin
          ResultText := CachedBioText;
          Result     := True;
        end
        else
          ResultText := ERR_LASTFM_RESOLVE_PREFIX + E.Message;
      end
      else
      begin
        if CachedBioText <> '' then
        begin
          ResultText := CachedBioText;
          Result     := True;
        end;
      end;
    end;
  end;

  function DownloadAndProcessImage(const AAddress: string): boolean;
  var
    AUrl        : string;
    TempImgPath : string;
    FS          : TFileStream;
    Status      : Integer;
    Downloaded  : boolean;
  begin
    Result := False;
    { the address comes from a web answer: https only }
    AUrl := SecurePictureUrl(AAddress);
    if (AUrl = '') or Cancelled then
      Exit;

    if not DirectoryExists(ArtistDir) then
      ForceDirectories(ArtistDir);

    TempImgPath := ResultImagePath + '.' + IntToStr(GetCurrentThreadId) + '.tmp.jpg';
    SysUtils.DeleteFile(TempImgPath);

    try
      Downloaded := False;
      Status     := 0;
      try
        FS := TFileStream.Create(TempImgPath, fmCreate);
        try
          Downloaded := HttpGet(AUrl, AGeneration, MAX_IMAGE_BYTES, FS, AForceRefresh, Status);
        finally
          FS.Free;
        end;
      except
        Downloaded := False;
      end;

      if Downloaded and (Status = 200) and (not Cancelled) and
         IsValidDownloadedFile(TempImgPath, 2048) then
      begin
        // Atomic replace (no delete-then-rename gap)
        if DownscaleImageFile(TempImgPath, 800) and (not Cancelled) then
          Result := CommitAtomicFile(TempImgPath, ResultImagePath, False);
        // A downloaded picture is not the user's own, and the credit of the
        // picture before is not its credit
        if Result then
        begin
          SysUtils.DeleteFile(ArtistDir + FILE_ARTIST_IMAGE_USER);
          SysUtils.DeleteFile(ArtistDir + FILE_ARTIST_IMAGE_SOURCE);
        end;
      end;
    finally
      if FileExists(TempImgPath) then
        SysUtils.DeleteFile(TempImgPath);
    end;
  end;

  // Fetches a picture of the wikis and keeps its credit beside it
  function TakePicture(const AInfo: TPictureInfo): boolean;
  begin
    Result := (not Cancelled) and DownloadAndProcessImage(AInfo.Url);
    // a lookup cancelled meanwhile (the user's own picture, or its removal)
    // leaves no credit behind
    if Result and (not Cancelled) then
      SaveArtistPictureCredit(ArtistDir, AInfo);
  end;

  // Asks Wikidata whether an entry is a music artist, by the
  // presence of a MusicBrainz artist ID (property P434). Language independent:
  // "Biosphere" (the ecological term) has none, Biosphere the musician has one.
  // Returns 1 = music artist, 0 = not a music artist, -1 = unknown (no answer).
  function WikidataIsMusicArtist(const AItemID: string): Integer;
  var
    I: Integer;
    JSONResp: string;
    WdJSON, ClaimsNode, P434Node: TJSONData;
  begin
    Result := -1;
    if Cancelled or (Length(AItemID) < 2) or (UpCase(AItemID[1]) <> 'Q') then
      Exit;
    for I := 2 to Length(AItemID) do
      if not (AItemID[I] in ['0'..'9']) then
        Exit;

    JSONResp := DownloadHTTPSJSON('https://www.wikidata.org/w/api.php?action=wbgetclaims&entity=' +
      AItemID + '&property=P434&format=json');
    if (JSONResp = '') or Cancelled then
      Exit;

    try
      WdJSON := GetCheckedJSON(JSONResp);
      try
        if Assigned(WdJSON) and (WdJSON.JSONType = jtObject) and
           (WdJSON.FindPath('error') = nil) then
        begin
          ClaimsNode := WdJSON.FindPath('claims');
          if Assigned(ClaimsNode) then
          begin
            Result   := 0;
            P434Node := nil;
            if ClaimsNode.JSONType = jtObject then
              P434Node := ClaimsNode.FindPath('P434');
            if Assigned(P434Node) and (P434Node.JSONType = jtArray) and (P434Node.Count > 0) then
              Result := 1;
          end;
        end;
      finally
        WdJSON.Free;
      end;
    except
      Result := -1;
    end;
  end;

  // The title of the artist's English Wikipedia article as MusicBrainz and
  // Wikidata name it, or '' when they do not know the artist. What they
  // found is kept in the artist's folder, so the search runs once; Refresh
  // searches anew.
  function FoundArticle(const ACandidateName: string): string;
  var
    Dir, Site, Desc: string;
    Ids, Was: TArtistIds;
  begin
    Result := '';
    Site := '';
    Desc := '';
    if Cancelled or (ACandidateName = '') then
      Exit;
    if FinderAsked and (FinderName = ACandidateName) then
      Exit(FinderTitle);

    Dir := AppMusicInfoDir + SanitizeFolderName(ACandidateName) + DirectorySeparator;
    Ids.MbId := '';
    Ids.Item := '';
    if not AForceRefresh then
      Ids := LoadArtistIds(Dir);
    Was := Ids;
    try
      // the English article; without one, the article in the PC's language
      Result := FindArtistArticleEx(ACandidateName, AAlbums, Ids, @FinderFetch,
        ['enwiki', WikiSiteOfLanguage(FNowLang)], Site, Desc);
    except
      Result := '';
    end;
    if Cancelled then
      Exit('');
    if (Ids.MbId <> Was.MbId) or (Ids.Item <> Was.Item) then
      SaveArtistIds(Dir, Ids);

    FinderName  := ACandidateName;
    FinderTitle := Result;
    FinderItem  := Ids.Item;
    FinderDesc  := Desc;
    FinderLang  := LanguageOfWikiSite(Site);
    if FinderLang = '' then
      FinderLang := 'en';
    FinderAsked := True;
  end;

  // The introduction of the English Wikipedia article ASearchName. AIsOther:
  // the name leads to a disambiguation page or to a page that is not about a
  // music artist, so "<name> (musician)" / "<name> (band)" are worth a try.
  // When Wikidata gives no answer, the text is accepted. AKnown: the article
  // is the artist's, so Wikidata is not asked. ALang: the article's Wikipedia.
  function TryFetchWikipediaBio(const ASearchName: string; out AIsOther: boolean;
    out APageUrl: string; AKnown: Boolean = False; const ALang: string = 'en'): string;
  var
    JSONResp, IntroText, Title, ItemID: string;
    Disambig: Boolean;
  begin
    Result   := '';
    AIsOther := False;
    APageUrl := '';
    if Cancelled or (ASearchName = '') then
      Exit;

    if not IsWikiLanguage(ALang) then
      Exit;
    JSONResp := DownloadHTTPSJSON('https://' + ALang + WIKIPEDIA_HOST_TAIL + WIKIPEDIA_INTRO_QUERY +
      SimpleURLEncode(ASearchName));
    if (JSONResp = '') or Cancelled then
      Exit;

    if not ParseWikipediaIntro(JSONResp, IntroText, Title, ItemID, Disambig) then
    begin
      AIsOther := Disambig;
      Exit;
    end;

    if (not AKnown) and (ItemID <> '') and (WikidataIsMusicArtist(ItemID) = 0) then
    begin
      AIsOther := True;
      Exit;
    end;
    if Cancelled then
      Exit;

    Result   := IntroText;
    APageUrl := WikipediaPageUrl(Title, ALang);
  end;

  function WikipediaBioForName(const ACandidateName: string; out APageUrl: string): string;
  var
    FuzzyName, Title: string;
    IsOther, Dummy: boolean;
  begin
    // the article MusicBrainz and Wikidata name; guessing its title only
    // when they know none
    Title := FoundArticle(ACandidateName);
    if Title <> '' then
    begin
      Result := TryFetchWikipediaBio(Title, Dummy, APageUrl, True, FinderLang);
      if (Result <> '') or Cancelled then
        Exit;
    end;

    Result := TryFetchWikipediaBio(ACandidateName, IsOther, APageUrl);

    if (Result = '') and IsOther and (not Cancelled) then
    begin
      Result := TryFetchWikipediaBio(ACandidateName + ' (musician)', Dummy, APageUrl);
      if (Result = '') and (not Cancelled) then
        Result := TryFetchWikipediaBio(ACandidateName + ' (band)', Dummy, APageUrl);
    end;

    if (Result = '') and (not Cancelled) then
    begin
      FuzzyName := StripAccents(ACandidateName);
      if FuzzyName <> ACandidateName then
        Result := TryFetchWikipediaBio(FuzzyName, Dummy, APageUrl);
    end;

    if Result = '' then
      APageUrl := '';

    // No article anywhere: the one line Wikidata says of the artist, with
    // the item's page as its source
    if (Result = '') and (not Cancelled) and FinderAsked and (FinderName = ACandidateName) and
       DescriptionStandsIn(FinderTitle, FinderDesc, FinderItem) then
    begin
      Result   := ArtistDescriptionText(FinderDesc);
      APageUrl := WikidataItemUrl(FinderItem);
    end;
  end;

  function TryFetchWikipediaImage(const SearchName: string; out IsDisambiguation: boolean;
    AKnown: Boolean = False; const ALang: string = 'en'): boolean;
  var
    WikiUrl, JSONResp, ImgUrl, ThumbUrl, ItemID: string;
    WikiJSON, TypeNode, ImgNode: TJSONData;
    FormattedTitle: string;
    Info: TPictureInfo;
  begin
    Result           := False;
    IsDisambiguation := False;
    if Cancelled or (SearchName = '') or not IsWikiLanguage(ALang) then
      Exit;

    FormattedTitle := StringReplace(SearchName, ' ', '_', [rfReplaceAll]);
    WikiUrl        := 'https://' + ALang + WIKIPEDIA_HOST_TAIL + '/api/rest_v1/page/summary/' +
                      SimpleURLEncode(FormattedTitle);

    JSONResp := DownloadHTTPSJSON(WikiUrl);
    if (JSONResp = '') or Cancelled then
      Exit;

    ImgUrl   := '';
    ThumbUrl := '';
    ItemID   := '';
    try
      WikiJSON := GetCheckedJSON(JSONResp);
      try
        if Assigned(WikiJSON) and (WikiJSON.JSONType = jtObject) then
        begin
          TypeNode := WikiJSON.FindPath('type');
          if Assigned(TypeNode) and (TypeNode.JSONType = jtString) and
             SameText(TypeNode.AsString, 'disambiguation') then
          begin
            IsDisambiguation := True;
            Exit(False);
          end;

          ImgNode := WikiJSON.FindPath('originalimage.source');
          if Assigned(ImgNode) and (ImgNode.JSONType = jtString) then
            ImgUrl := ImgNode.AsString;

          ImgNode := WikiJSON.FindPath('thumbnail.source');
          if Assigned(ImgNode) and (ImgNode.JSONType = jtString) then
            ThumbUrl := ImgNode.AsString;

          ImgNode := WikiJSON.FindPath('wikibase_item');
          if Assigned(ImgNode) and (ImgNode.JSONType = jtString) then
            ItemID := Trim(ImgNode.AsString);

          if ImgUrl = '' then
          begin
            ImgUrl   := ThumbUrl;
            ThumbUrl := '';
          end;
        end;
      finally
        WikiJSON.Free;
      end;
    except
      // Silently swallow JSON errors
    end;

    if (ImgUrl = '') or Cancelled then
      Exit(False);

    // A page that is not about a music artist (e.g. the word
    // "Biosphere") is treated like a disambiguation page, so the caller tries
    // "<name> (musician)" / "<name> (band)". When Wikidata gives no answer,
    // the picture is accepted.
    if (not AKnown) and (ItemID <> '') and (WikidataIsMusicArtist(ItemID) = 0) then
    begin
      IsDisambiguation := True;
      Exit(False);
    end;
    if Cancelled then
      Exit(False);

    Info := Default(TPictureInfo);
    // Only a picture that can be credited: the wiki says who made it and
    // under which licence, and hands it out at the width asked for. One the
    // article shows as an exception to copyright is not taken.
    Result := FindUrlPicture(ImgUrl, PICTURE_WIDTH, @FinderFetch, Info) and TakePicture(Info);
  end;

  function TryFetchArtistImageForName(const CandidateName: string): boolean;
  var
    FuzzyName, Title: string;
    WasDisambig, DummyDisambig: boolean;
    Info: TPictureInfo;
  begin
    Result := False;
    if Cancelled or (CandidateName = '') then
      Exit;

    Info := Default(TPictureInfo);
    // 0. The picture the artist's Wikidata item names, then the article
    //    MusicBrainz and Wikidata name
    Title := FoundArticle(CandidateName);
    if (FinderItem <> '') and (not Cancelled) then
    begin
      Result := FindItemPicture(FinderItem, PICTURE_WIDTH, @FinderFetch, Info) and TakePicture(Info);
      if Result or Cancelled then
        Exit;
    end;
    if Title <> '' then
    begin
      Result := TryFetchWikipediaImage(Title, DummyDisambig, True, FinderLang);
      if Result or Cancelled then
        Exit;
    end;

    // 1. Primary Wikipedia lookup
    Result := TryFetchWikipediaImage(CandidateName, WasDisambig);

    // 2. Only try "(musician)" / "(band)" if Wikipedia returned a disambiguation page
    if (not Result) and WasDisambig and (not Cancelled) then
    begin
      Result := TryFetchWikipediaImage(CandidateName + ' (musician)', DummyDisambig);
      if (not Result) and (not Cancelled) then
        Result := TryFetchWikipediaImage(CandidateName + ' (band)', DummyDisambig);
    end;

    // 3. Accent-stripped fallback
    if (not Result) and (not Cancelled) then
    begin
      FuzzyName := StripAccents(CandidateName);
      if FuzzyName <> CandidateName then
        Result := TryFetchWikipediaImage(FuzzyName, DummyDisambig);
    end;
  end;

begin
  FNowGeneration      := AGeneration;
  FNowForce           := AForceRefresh;
  FNowUnanswered      := False;
  FinderName          := '';
  FinderTitle         := '';
  FinderItem          := '';
  FinderLang          := 'en';
  FinderDesc          := '';
  FinderAsked         := False;
  ResultText          := LBL_BIO_UNAVAILABLE;
  Remembered          := False;
  RememberedText      := '';
  ResultImagePath     := '';
  ArtistDir           := '';
  JsonFile            := '';
  ActiveArtist        := '';
  BioWasAlreadyCached := False;
  FirstArtist         := ExtractFirstArtist(AArtistName);
  CleanedArtist       := CleanArtistSearchName(FirstArtist);

  // Prioritize CleanedArtist first so "Maya Fridman (cello)" queries and caches
  // under "Maya Fridman" on the very first attempt, with FirstArtist as fallback
  if (CleanedArtist <> '') and (CleanedArtist <> FirstArtist) then
  begin
    PrimaryArtist  := CleanedArtist;
    FallbackArtist := FirstArtist;
  end
  else
  begin
    PrimaryArtist  := FirstArtist;
    FallbackArtist := '';
  end;

  // ===========================================================================
  // 1. ISOLATED BIO EXTRACTION (PrimaryArtist -> FallbackArtist)
  // ===========================================================================
  // Refresh keeps a biography the user edited
  KeepUserBio := AForceRefresh and
                 FileExists(ResolveArtistCacheDir(AArtistName) + FILE_ARTIST_BIO_USER);

  if ((not AForceRefresh) or KeepUserBio) and
     (TryLoadCachedArtistBio(PrimaryArtist) or
      ((FallbackArtist <> '') and TryLoadCachedArtistBio(FallbackArtist))) then
  begin
    // Loaded directly from MusicInfo disk cache (zero network calls)
  end
  else if (not AForceRefresh) and ArtistLookupWasEmpty(AArtistName, AApiKey, RememberedText, FNowLang) then
  begin
    // asked a while ago and nothing was found: the same answer, no network
    Remembered      := True;
    ResultText      := RememberedText;
    ActiveArtist    := PrimaryArtist;
    ArtistDir       := AppMusicInfoDir + SanitizeFolderName(PrimaryArtist) + DirectorySeparator;
    ResultImagePath := ArtistDir + FILE_ARTIST_IMAGE;
  end
  else
  begin
    if not TryFetchAndSaveArtistBio(PrimaryArtist) then
    begin
      if (not Cancelled) and (FallbackArtist <> '') then
      begin
        if not TryFetchAndSaveArtistBio(FallbackArtist) then
        begin
          ActiveArtist    := PrimaryArtist;
          ArtistDir       := AppMusicInfoDir + SanitizeFolderName(PrimaryArtist) + DirectorySeparator;
          ResultImagePath := ArtistDir + FILE_ARTIST_IMAGE;
        end;
      end;
    end;
  end;

  if Cancelled then
    Exit;

  // ===========================================================================
  // 2. PROGRESSIVE UI UPDATE + ISOLATED IMAGE EXTRACTION
  // Push the biography text to the UI immediately before fetching images!
  // ===========================================================================
  // Refresh keeps a picture the user chose
  UserImage := (ResultImagePath <> '') and FileExists(ResultImagePath) and
               FileExists(ExtractFilePath(ResultImagePath) + FILE_ARTIST_IMAGE_USER);

  NeedImageFetch := (not UserImage) and (not Remembered) and
                    ((not FileExists(ResultImagePath)) or AForceRefresh) and
                    ((not BioWasAlreadyCached) or AForceRefresh);

  if NeedImageFetch and (not Cancelled) then
  begin
    ProgressImage := ResultImagePath;
    if not FileExists(ProgressImage) then
      ProgressImage := '';
    PostResult(AGeneration, AArtistName, ResultText, ProgressImage);
  end;

  ImageFound := False;
  if NeedImageFetch and (not Cancelled) then
  begin
    try
      ImageFound := TryFetchArtistImageForName(ActiveArtist);

      if (not ImageFound) and (not Cancelled) and
         (ActiveArtist <> PrimaryArtist) and (PrimaryArtist <> '') then
        ImageFound := TryFetchArtistImageForName(PrimaryArtist);

      if (not ImageFound) and (not Cancelled) and
         (FallbackArtist <> '') and (ActiveArtist <> FallbackArtist) then
        ImageFound := TryFetchArtistImageForName(FallbackArtist);
    except
      // Swallow
    end;
  end;

  if not FileExists(ResultImagePath) then
    ResultImagePath := '';

  if (not Cancelled) and ((not NeedImageFetch) or ImageFound) then
    PostResult(AGeneration, AArtistName, ResultText, ResultImagePath);

  // nothing found: not asked again at the next opening - unless a request
  // got no answer, which the next opening may find otherwise
  if (not Cancelled) and (not Remembered) and (not FNowUnanswered) then
    NoteArtistLookupEmpty(AArtistName, AApiKey, ResultText, FNowLang);
end;

initialization
  InitCriticalSection(EmptyLock);

finalization
  DoneCriticalSection(EmptyLock);

end.
