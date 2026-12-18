unit AuRemoteLists;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteLists
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The lists of the remote control as a device gets them: the queue, the
  playlists and the tracks of one playlist, the library's lists, the albums
  of a list (its headings) and the rows a search found. A list goes out in pieces of
  REMOTE_ROWS_PAGE rows, as the page scrolls to them, so a playlist with the
  whole library in it costs a device no more than a short one.

  Every answer carries the version of what it was made from; the page drops
  the rows it has when the state names another version.
  =============================================================================}

interface

uses
  SysUtils;

const
  REMOTE_ROWS_PAGE = 100;
  { the albums of the queue go out in pieces of so many }
  REMOTE_GROUPS_PAGE = 500;
  { so many of the rows a text was found in are named in the answer; the
    count is of all of them }
  REMOTE_FIND_MAX = 500;

type
  TRemoteRow = record
    Id: Integer;          // the queue: the entry's number for qplay / qremove
    Title, Sub: string;   // Sub: "Artist  ·  Album"
    Seconds: Integer;     // 0: not known
    Path: string;         // the file (never sent)
    { The queue's albums are made from these (RemoteMarkGroups); none of them
      is sent with a row. AlbumKey: rows that follow each other with the same
      key are one album ('' never joins a neighbour); Hash: the name of the
      album's small cover picture. }
    Artist, Album, AlbumArtist: string;
    AlbumKey, Hash: string;
    { the track's and the disc's number in the tags (0: none; never sent) }
    TrackNum, DiscNum: Integer;
    { what the row shows below its title when it is under an album's
      heading: its artist where the heading names another one, else '' }
    Under: string;
    { the number the row shows under an album's heading: the track number of
      the tags ("03"; "2-03" in an album with several discs), else its place under the heading }
    No: string;
  end;
  TRemoteRows = array of TRemoteRow;
  TRemoteFound = array of Integer;

  { an album of the queue: the row it begins at and what its heading shows }
  TRemoteGroup = record
    Start: Integer;
    Album, Artist, Hash: string;
  end;
  TRemoteGroups = array of TRemoteGroup;

  TRemoteListItem = record
    Name: string;
    Count: Integer;
    Auto: Boolean;        // an auto-playlist
    Playing: Boolean;     // the queue was made from it
    PlayTarget: Boolean;  // Play now puts its tracks here, in place of what it holds
  end;
  TRemoteListItems = array of TRemoteListItem;

  { A row of a library list. In the tree: what kind of thing it is (for its
    picture), its name, whether a level lies below it. As a tile: the album,
    its artist, the name of its small cover picture, its tracks and how many
    of them a search found. }
  TRemoteLibRow = record
    Kind: Integer;          // REMOTE_LIB_*
    Caption, Sub: string;
    HasChildren: Boolean;
    Count: Integer;         // tracks (0: not counted)
    Found: Integer;
    Hash: string;
    { a track a search found, under its album's heading: its artist where the
      heading names another one, and its number (as a row of the queue) }
    Under, No: string;
  end;
  TRemoteLibRows = array of TRemoteLibRow;
  TRemoteNames = array of string;
  TRemoteFlags = array of Boolean;

const
  { what a row of the tree is }
  REMOTE_LIB_GROUP = 0;
  REMOTE_LIB_ARTIST = 1;
  REMOTE_LIB_ALBUM = 2;
  REMOTE_LIB_GENRE = 3;
  REMOTE_LIB_FOLDER = 4;
  REMOTE_LIB_TRACK = 5;
  REMOTE_LIB_COMPOSER = 6;
  REMOTE_LIB_LINK = 7;        // a virtual folder
  { a view is one number: tiles or tree, the order backwards, the order }
  REMOTE_VIEW_TILES = 1;
  REMOTE_VIEW_REVERSE = 2;
  REMOTE_VIEW_SORT = 4;       // times the number of the order
  REMOTE_VIEW_SORTS = 6;
  { the two names the program gives a small cover picture: the 32 hex digits
    of a checksum, or this word for an album without tags }
  REMOTE_THUMB_HEX = 32;
  REMOTE_THUMB_UNKNOWN = 'unknown_album';
  { what one command of a device may add to a playlist, and how long a
    playlist may get that way }
  REMOTE_ADD_MAX = 5000;
  REMOTE_PLAYLIST_MAX = 100000;

function RemoteViewTiles(AView: Integer): Boolean;
function RemoteViewReverse(AView: Integer): Boolean;
{ the number of the order (0 when the view names none there is) }
function RemoteViewSort(AView: Integer): Integer;
{ A piece of a library list: APageRows are its rows from AFrom on, ACount is
  how many it has in all, APath the names from the top of the library down
  to it, AQuery the search it is the result of ('' none). }
function RemoteLibJson(ALid, AView, AVer, AFrom, ACount: Integer; const APath: TRemoteNames;
  const AQuery: string; const APageRows: TRemoteLibRows): string;
{ a list the program no longer has }
function RemoteLibGoneJson(ALid: Integer): string;
{ a line for the device that did something ("12 tracks added to the queue") }
function RemoteNoteJson(const AText: string): string;
{ the name of a small cover picture as a device may ask for it: one of the
  two forms the program makes - never a part of a path, never the name of a
  device of Windows (con, nul, com1 ...) }
function RemoteThumbNameOk(const AName: string): Boolean;
{ ATracks more tracks may go into a playlist of ACount through one command }
function RemoteAddAllowed(ATracks, ACount: Integer): Boolean;
{ Tracks collected from several rows (two composers of one piece): True for
  the first time a file comes, False for every further time. A path is the
  same file whatever its capitals. }
function RemoteFirstOfEach(const APaths: array of string): TRemoteFlags;
{ Items leave the queue (ADrop, one flag per item): which entries of the
  playlist the queue was made from leave with them. An item is the n-th of
  its file in the queue, and the n-th entry with that file is the one meant.
  False when an item has no such entry, or ADrop has not a flag for every
  item: then nothing may be taken out. }
function RemoteEntriesToDrop(const AQueuePaths, AEntryPaths: array of string; const ADrop: array of Boolean;
  out AEntryDrop: TRemoteFlags): Boolean;

{ the line under a title: artist and album, as far as they are known }
function RemoteSubText(const AArtist, AAlbum: string): string;
{ the length of all rows, in seconds (those without one count 0) }
function RemoteRowsSeconds(const ARows: TRemoteRows): Integer;
{ the queue's rows from AFrom on }
function RemoteQueueJson(AVersion, AFrom: Integer; const ARows: TRemoteRows): string;
{ The albums of the queue: rows that follow each other and belong to one
  album are a group, and each row's Under is set for its place in one. No
  groups (and no Under) when there would be more headings than half the rows:
  a queue of single tracks is a plain list. }
function RemoteMarkGroups(var ARows: TRemoteRows): TRemoteGroups;
{ The queue as it is now (the entry and the file of each track, in the play
  order) against the rows it was sent as: True when it holds the same tracks
  in the same places. }
function RemoteSameQueue(const AIds: array of Integer; const APaths: array of string;
  const ARows: TRemoteRows): Boolean;
{ The tracks a search found, put in order: album by album (by AlbumKey, so by
  album artist and album), inside an album by disc, track number and file. }
procedure RemoteSortFound(var ARows: TRemoteRows);
{ What an album's heading shows as its name: the album, or - for files without
  one (AUnknown is the library's word for that) - the name of their folder. }
function RemoteAlbumShown(const AAlbum, AFolder, AUnknown: string): string;
{ the albums of a found list from group AFrom on; ARowCount: its rows }
function RemoteLibGroupsJson(ALid, AView, AVersion, AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
{ the albums of the playlist at place AList (of the list of version AVersion)
  from group AFrom on; ARowCount: its rows }
function RemoteListGroupsJson(AVersion, AList, AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
{ Which of a list's ACount rows a command names: the rows of ARows, or - with
  AAllBut - every row but those. False when a row is not in the list or
  nothing is left to act on. }
function RemotePickRows(ACount: Integer; const ARows: array of Integer; AAllBut: Boolean;
  out APicked: TRemoteFlags): Boolean;
{ the queue's albums from group AFrom on; ARowCount: the rows of the queue }
function RemoteGroupsJson(AVersion, AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
{ the playlists, then the auto-playlists }
function RemoteListsJson(AVersion: Integer; const AItems: TRemoteListItems): string;
{ What may be done with a selection made in a playlist (AWhat: one of
  REMOTE_SELECT_* of AuRemoteLink - play 0, next 1, add 2): everything, but
  never Play now in the playlist that Play now fills - it would replace the
  playlist by the selection. }
function RemoteSelectionAllowed(const AItem: TRemoteListItem; AWhat: Integer): Boolean;
{ Whether tracks can be added to the playlist at place ATarget: it is there,
  it is no auto-playlist, and it is not the playlist the tracks come from
  (ASource; -1: they come from the library). }
function RemoteAddTarget(const AItems: TRemoteListItems; ATarget, ASource: Integer): Boolean;
{ the rows of the playlist at place AList of the list of version AVersion }
function RemoteListJson(AVersion, AList, AFrom: Integer; const AItem: TRemoteListItem;
  ASeconds: Integer; const ARows: TRemoteRows): string;
{ a playlist asked for from a list that is no longer the one there is }
function RemoteListGoneJson(AList: Integer): string;

{ The rows of a queue or playlist that hold a text: every word of AText is in
  the row's title, artist, album or album artist, in any order; capitals,
  accents, full stops and commas do not count. The result names the first
  REMOTE_FIND_MAX of them in the list's order, ACount is of all. }
function RemoteFindRows(const ARows: TRemoteRows; const AText: string; out ACount: Integer): TRemoteFound;
{ the answer for the queue of version AVersion ... }
function RemoteQueueFoundJson(AVersion: Integer; const AText: string; ACount: Integer; const AFound: TRemoteFound): string;
{ ... for a queue that is no longer the one asked about ... }
function RemoteQueueFoundGoneJson(AVersion: Integer; const AText: string): string;
{ ... and for the playlist at place AList of the list of version AVersion }
function RemoteListFoundJson(AVersion, AList: Integer; const AText: string; ACount: Integer; const AFound: TRemoteFound): string;

implementation

uses
  Classes, AuRemoteProto, uMetaUtils;

function RemoteSubText(const AArtist, AAlbum: string): string;
begin
  if (AArtist <> '') and (AAlbum <> '') then Result := AArtist + '  ·  ' + AAlbum
  else Result := AArtist + AAlbum;
end;

function RemoteRowsSeconds(const ARows: TRemoteRows): Integer;
var
  I: Integer;
  Sum: Int64;
begin
  Sum := 0;
  for I := 0 to High(ARows) do
    if ARows[I].Seconds > 0 then Inc(Sum, ARows[I].Seconds);
  if Sum > High(Integer) then Sum := High(Integer);
  Result := Integer(Sum);
end;

{ the rows [AFrom, AFrom + REMOTE_ROWS_PAGE) as a JSON array; AWithId: the
  entry's number first }
function RowsArray(AFrom: Integer; const ARows: TRemoteRows; AWithId: Boolean): string;
var
  I, Last: Integer;
  S: string;
begin
  Result := '[';
  if AFrom < 0 then AFrom := 0;
  Last := AFrom + REMOTE_ROWS_PAGE - 1;
  if Last > High(ARows) then Last := High(ARows);
  for I := AFrom to Last do
  begin
    S := '[';
    if AWithId then S := S + IntToStr(ARows[I].Id) + ',';
    S := S + JsonStr(ARows[I].Title) + ',' + JsonStr(ARows[I].Sub) + ',' + IntToStr(ARows[I].Seconds);
    if (ARows[I].Under <> '') or (ARows[I].No <> '') then
    begin
      S := S + ',' + JsonStr(ARows[I].Under);
      if ARows[I].No <> '' then S := S + ',' + JsonStr(ARows[I].No);
    end;
    S := S + ']';
    if I > AFrom then Result := Result + ',';
    Result := Result + S;
  end;
  Result := Result + ']';
end;

function RemoteQueueJson(AVersion, AFrom: Integer; const ARows: TRemoteRows): string;
begin
  if AFrom < 0 then AFrom := 0;
  Result := '{"t":"queue","ver":' + IntToStr(AVersion)
    + ',"from":' + IntToStr(AFrom)
    + ',"count":' + IntToStr(Length(ARows))
    + ',"rows":' + RowsArray(AFrom, ARows, True) + '}';
end;

function RemoteMarkGroups(var ARows: TRemoteRows): TRemoteGroups;
var
  I, K, N, Last: Integer;
  Same, Discs: Boolean;
begin
  Result := nil;
  for I := 0 to High(ARows) do
  begin
    ARows[I].Under := '';
    ARows[I].No := '';
  end;
  N := 0;
  SetLength(Result, Length(ARows));
  for I := 0 to High(ARows) do
    if (I = 0) or (ARows[I].AlbumKey = '') or (ARows[I].AlbumKey <> ARows[I - 1].AlbumKey) then
    begin
      Result[N].Start := I;
      Inc(N);
    end;
  if N * 2 > Length(ARows) then Exit(nil);
  SetLength(Result, N);
  for K := 0 to N - 1 do
  begin
    I := Result[K].Start;
    if K < N - 1 then Last := Result[K + 1].Start - 1 else Last := High(ARows);
    Result[K].Album := ARows[I].Album;
    if RemoteThumbNameOk(ARows[I].Hash) then Result[K].Hash := ARows[I].Hash;
    { the album artist, else the artist when all its tracks have the same }
    Result[K].Artist := ARows[I].AlbumArtist;
    if Result[K].Artist = '' then
    begin
      Same := True;
      for I := Result[K].Start + 1 to Last do
        if not SameText(ARows[I].Artist, ARows[Result[K].Start].Artist) then Same := False;
      if Same then Result[K].Artist := ARows[Result[K].Start].Artist;
    end;
    { the disc goes in front only where the album's tracks here are of more
      than one disc }
    Discs := False;
    for I := Result[K].Start + 1 to Last do
      if ARows[I].DiscNum <> ARows[Result[K].Start].DiscNum then Discs := True;
    for I := Result[K].Start to Last do
    begin
      if not SameText(ARows[I].Artist, Result[K].Artist) then ARows[I].Under := ARows[I].Artist;
      if ARows[I].TrackNum <= 0 then ARows[I].No := Format('%.2d', [I - Result[K].Start + 1])
      else if Discs and (ARows[I].DiscNum > 0) then
        ARows[I].No := Format('%d-%.2d', [ARows[I].DiscNum, ARows[I].TrackNum])
      else ARows[I].No := Format('%.2d', [ARows[I].TrackNum]);
    end;
  end;
end;

function RemoteSameQueue(const AIds: array of Integer; const APaths: array of string;
  const ARows: TRemoteRows): Boolean;
var
  I: Integer;
begin
  if (Length(AIds) <> Length(ARows)) or (Length(APaths) <> Length(ARows)) then Exit(False);
  for I := 0 to High(ARows) do
    if (AIds[I] <> ARows[I].Id) or (APaths[I] <> ARows[I].Path) then Exit(False);
  Result := True;
end;

{ from, count, rows and the groups [AFrom, AFrom + REMOTE_GROUPS_PAGE), as the
  end of an answer }
function GroupsTail(AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
var
  I, Last: Integer;
begin
  if AFrom < 0 then AFrom := 0;
  Result := ',"from":' + IntToStr(AFrom)
    + ',"count":' + IntToStr(Length(AGroups))
    + ',"rows":' + IntToStr(ARowCount)
    + ',"groups":[';
  Last := AFrom + REMOTE_GROUPS_PAGE - 1;
  if Last > High(AGroups) then Last := High(AGroups);
  for I := AFrom to Last do
  begin
    if I > AFrom then Result := Result + ',';
    Result := Result + '[' + IntToStr(AGroups[I].Start) + ',' + JsonStr(AGroups[I].Album) + ','
      + JsonStr(AGroups[I].Artist) + ',' + JsonStr(AGroups[I].Hash) + ']';
  end;
  Result := Result + ']}';
end;

function RemoteGroupsJson(AVersion, AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
begin
  Result := '{"t":"qgroups","ver":' + IntToStr(AVersion) + GroupsTail(AFrom, ARowCount, AGroups);
end;

function RemoteLibGroupsJson(ALid, AView, AVersion, AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
begin
  Result := '{"t":"lgroups","lid":' + IntToStr(ALid) + ',"view":' + IntToStr(AView)
    + ',"ver":' + IntToStr(AVersion) + GroupsTail(AFrom, ARowCount, AGroups);
end;

function RemoteAddTarget(const AItems: TRemoteListItems; ATarget, ASource: Integer): Boolean;
begin
  Result := (ATarget >= 0) and (ATarget <= High(AItems)) and not AItems[ATarget].Auto and (ATarget <> ASource);
end;

function RemoteSelectionAllowed(const AItem: TRemoteListItem; AWhat: Integer): Boolean;
begin
  Result := (AWhat <> 0) or not AItem.PlayTarget;
end;

function RemoteListGroupsJson(AVersion, AList, AFrom, ARowCount: Integer; const AGroups: TRemoteGroups): string;
begin
  Result := '{"t":"pgroups","ver":' + IntToStr(AVersion) + ',"n":' + IntToStr(AList)
    + GroupsTail(AFrom, ARowCount, AGroups);
end;

function RemotePickRows(ACount: Integer; const ARows: array of Integer; AAllBut: Boolean;
  out APicked: TRemoteFlags): Boolean;
var
  I, N: Integer;
begin
  Result := False;
  APicked := nil;
  if ACount <= 0 then Exit;
  SetLength(APicked, ACount);
  for I := 0 to ACount - 1 do APicked[I] := AAllBut;
  N := 0;
  for I := 0 to High(ARows) do
  begin
    if (ARows[I] < 0) or (ARows[I] >= ACount) then Exit;
    if APicked[ARows[I]] = AAllBut then Inc(N);
    APicked[ARows[I]] := not AAllBut;
  end;
  if AAllBut then Result := N < ACount else Result := N > 0;
end;

function RemoteAlbumShown(const AAlbum, AFolder, AUnknown: string): string;
begin
  Result := Trim(AAlbum);
  if (Result = '') or SameText(Result, AUnknown) then
    Result := ExtractFileName(ExcludeTrailingPathDelimiter(AFolder));
end;

{ a before b in a found list }
function FoundBefore(const A, B: TRemoteRow): Boolean;
var
  C: Integer;
begin
  C := CompareStr(A.AlbumKey, B.AlbumKey);
  if C = 0 then C := A.DiscNum - B.DiscNum;
  if C = 0 then C := A.TrackNum - B.TrackNum;
  if C = 0 then C := CompareText(A.Path, B.Path);
  Result := C < 0;
end;

procedure RemoteSortFound(var ARows: TRemoteRows);
var
  Tmp: TRemoteRows;

  { a merge sort: rows that are equal keep their order }
  procedure Sort(ALo, AHi: Integer);
  var
    Mid, I, J, K: Integer;
  begin
    if AHi <= ALo then Exit;
    Mid := (ALo + AHi) div 2;
    Sort(ALo, Mid);
    Sort(Mid + 1, AHi);
    if not FoundBefore(ARows[Mid + 1], ARows[Mid]) then Exit;
    for I := ALo to AHi do Tmp[I] := ARows[I];
    I := ALo;
    J := Mid + 1;
    for K := ALo to AHi do
      if (J > AHi) or ((I <= Mid) and not FoundBefore(Tmp[J], Tmp[I])) then
      begin
        ARows[K] := Tmp[I];
        Inc(I);
      end
      else
      begin
        ARows[K] := Tmp[J];
        Inc(J);
      end;
  end;

begin
  if Length(ARows) < 2 then Exit;
  Tmp := nil;
  SetLength(Tmp, Length(ARows));
  Sort(0, High(ARows));
end;

function BoolNum(B: Boolean): string;
begin
  if B then Result := '1' else Result := '0';
end;

function RemoteListsJson(AVersion: Integer; const AItems: TRemoteListItems): string;
var
  I: Integer;
begin
  Result := '{"t":"lists","ver":' + IntToStr(AVersion) + ',"items":[';
  for I := 0 to High(AItems) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + '[' + JsonStr(AItems[I].Name) + ',' + IntToStr(AItems[I].Count) + ','
      + BoolNum(AItems[I].Auto) + ',' + BoolNum(AItems[I].Playing);
    if AItems[I].PlayTarget then Result := Result + ',1';
    Result := Result + ']';
  end;
  Result := Result + ']}';
end;

function RemoteListJson(AVersion, AList, AFrom: Integer; const AItem: TRemoteListItem;
  ASeconds: Integer; const ARows: TRemoteRows): string;
begin
  if AFrom < 0 then AFrom := 0;
  Result := '{"t":"pl","ver":' + IntToStr(AVersion)
    + ',"n":' + IntToStr(AList)
    + ',"name":' + JsonStr(AItem.Name)
    + ',"auto":' + BoolNum(AItem.Auto)
    + ',"playing":' + BoolNum(AItem.Playing)
    + ',"sec":' + IntToStr(ASeconds)
    + ',"from":' + IntToStr(AFrom)
    + ',"count":' + IntToStr(Length(ARows))
    + ',"rows":' + RowsArray(AFrom, ARows, False) + '}';
end;

function RemoteListGoneJson(AList: Integer): string;
begin
  Result := '{"t":"pl","gone":1,"n":' + IntToStr(AList) + '}';
end;

function RemoteViewTiles(AView: Integer): Boolean;
begin
  Result := (AView and REMOTE_VIEW_TILES) <> 0;
end;

function RemoteViewReverse(AView: Integer): Boolean;
begin
  Result := (AView and REMOTE_VIEW_REVERSE) <> 0;
end;

function RemoteViewSort(AView: Integer): Integer;
begin
  Result := AView div REMOTE_VIEW_SORT;
  if (Result < 0) or (Result >= REMOTE_VIEW_SORTS) then Result := 0;
end;

function RemoteLibJson(ALid, AView, AVer, AFrom, ACount: Integer; const APath: TRemoteNames;
  const AQuery: string; const APageRows: TRemoteLibRows): string;
var
  I, Last: Integer;
  S: string;
begin
  if AFrom < 0 then AFrom := 0;
  Result := '{"t":"lib","lid":' + IntToStr(ALid)
    + ',"view":' + IntToStr(AView)
    + ',"ver":' + IntToStr(AVer)
    + ',"path":[';
  for I := 0 to High(APath) do
  begin
    if I > 0 then Result := Result + ',';
    Result := Result + JsonStr(APath[I]);
  end;
  Result := Result + '],"q":' + JsonStr(AQuery)
    + ',"from":' + IntToStr(AFrom)
    + ',"count":' + IntToStr(ACount)
    + ',"rows":[';
  Last := High(APageRows);
  if Last > REMOTE_ROWS_PAGE - 1 then Last := REMOTE_ROWS_PAGE - 1;
  for I := 0 to Last do
  begin
    if RemoteViewTiles(AView) then
      S := '[' + JsonStr(APageRows[I].Caption) + ',' + JsonStr(APageRows[I].Sub) + ','
        + JsonStr(APageRows[I].Hash) + ',' + IntToStr(APageRows[I].Count) + ','
        + IntToStr(APageRows[I].Found) + ']'
    else
    begin
      S := '[' + IntToStr(APageRows[I].Kind) + ',' + JsonStr(APageRows[I].Caption) + ','
        + JsonStr(APageRows[I].Sub) + ',' + BoolNum(APageRows[I].HasChildren) + ','
        + IntToStr(APageRows[I].Count);
      if (APageRows[I].Under <> '') or (APageRows[I].No <> '') then
        S := S + ',' + JsonStr(APageRows[I].Under) + ',' + JsonStr(APageRows[I].No);
      S := S + ']';
    end;
    if I > 0 then Result := Result + ',';
    Result := Result + S;
  end;
  Result := Result + ']}';
end;

function RemoteLibGoneJson(ALid: Integer): string;
begin
  Result := '{"t":"lib","gone":1,"lid":' + IntToStr(ALid) + '}';
end;

function RemoteNoteJson(const AText: string): string;
begin
  Result := '{"t":"note","text":' + JsonStr(AText) + '}';
end;

function RemoteThumbNameOk(const AName: string): Boolean;
var
  I: Integer;
begin
  if AName = REMOTE_THUMB_UNKNOWN then Exit(True);
  Result := False;
  if Length(AName) <> REMOTE_THUMB_HEX then Exit;
  for I := 1 to Length(AName) do
    if not (AName[I] in ['0'..'9', 'a'..'f']) then Exit;
  Result := True;
end;

function RemoteAddAllowed(ATracks, ACount: Integer): Boolean;
begin
  Result := (ATracks > 0) and (ATracks <= REMOTE_ADD_MAX) and (ACount >= 0)
    and (ACount <= REMOTE_PLAYLIST_MAX - ATracks);
end;

{ The places are sorted by their path and, for the same path, by themselves:
  the first of each run is the first time the file came. Sorting once keeps
  this quick for the tracks of a whole library. }
function RemoteFirstOfEach(const APaths: array of string): TRemoteFlags;
var
  Keys: array of string;
  Idx: array of Integer;
  I: Integer;

  function Before(A, B: Integer): Boolean;
  var
    C: Integer;
  begin
    C := CompareStr(Keys[A], Keys[B]);
    Result := (C < 0) or ((C = 0) and (A < B));
  end;

  procedure Sort(L, R: Integer);
  var
    Lo, Hi, Mid, T: Integer;
  begin
    while L < R do
    begin
      Lo := L;
      Hi := R;
      Mid := Idx[L + (R - L) div 2];
      repeat
        while Before(Idx[Lo], Mid) do Inc(Lo);
        while Before(Mid, Idx[Hi]) do Dec(Hi);
        if Lo <= Hi then
        begin
          T := Idx[Lo];
          Idx[Lo] := Idx[Hi];
          Idx[Hi] := T;
          Inc(Lo);
          Dec(Hi);
        end;
      until Lo > Hi;
      { the smaller part by a call, the larger one in this loop: the calls
        never go deep }
      if Hi - L < R - Lo then
      begin
        Sort(L, Hi);
        L := Lo;
      end
      else
      begin
        Sort(Lo, R);
        R := Hi;
      end;
    end;
  end;

begin
  Result := nil;
  SetLength(Result, Length(APaths));
  if Length(APaths) = 0 then Exit;
  Keys := nil;
  Idx := nil;
  SetLength(Keys, Length(APaths));
  SetLength(Idx, Length(APaths));
  for I := 0 to High(APaths) do
  begin
    Keys[I] := LowerCase(APaths[I]);
    Idx[I] := I;
  end;
  Sort(0, High(Idx));
  Result[Idx[0]] := True;
  for I := 1 to High(Idx) do
    Result[Idx[I]] := Keys[Idx[I]] <> Keys[Idx[I - 1]];
end;

function RemoteEntriesToDrop(const AQueuePaths, AEntryPaths: array of string; const ADrop: array of Boolean;
  out AEntryDrop: TRemoteFlags): Boolean;
var
  Names: TStringList;
  Seen, Next: array of Integer;
  Wanted: array of array of Integer;
  I, At, Nth, Dropped, Marked: Integer;
begin
  Result := False;
  AEntryDrop := nil;
  if Length(ADrop) <> Length(AQueuePaths) then Exit;
  SetLength(AEntryDrop, Length(AEntryPaths));
  Names := TStringList.Create;
  try
    { the files of the items that leave, each once }
    Names.UseLocale := False;
    Names.CaseSensitive := True;
    Names.Sorted := True;
    Names.Duplicates := dupIgnore;
    Dropped := 0;
    for I := 0 to High(ADrop) do
      if ADrop[I] then
      begin
        Names.Add(LowerCase(AQueuePaths[I]));
        Inc(Dropped);
      end;
    if Dropped = 0 then Exit(True);
    Seen := nil;
    Next := nil;
    Wanted := nil;
    SetLength(Seen, Names.Count);
    SetLength(Next, Names.Count);
    SetLength(Wanted, Names.Count);
    { the queue: which copies of each file leave (the first is copy 0) }
    for I := 0 to High(AQueuePaths) do
      if Names.Find(LowerCase(AQueuePaths[I]), At) then
      begin
        Nth := Seen[At];
        Inc(Seen[At]);
        if ADrop[I] then
        begin
          SetLength(Wanted[At], Length(Wanted[At]) + 1);
          Wanted[At][High(Wanted[At])] := Nth;
        end;
      end;
    { the entries: the same copies }
    for I := 0 to High(Seen) do Seen[I] := 0;
    Marked := 0;
    for I := 0 to High(AEntryPaths) do
      if Names.Find(LowerCase(AEntryPaths[I]), At) then
      begin
        Nth := Seen[At];
        Inc(Seen[At]);
        if (Next[At] < Length(Wanted[At])) and (Wanted[At][Next[At]] = Nth) then
        begin
          AEntryDrop[I] := True;
          Inc(Next[At]);
          Inc(Marked);
        end;
      end;
    Result := Marked = Dropped;
  finally
    Names.Free;
  end;
end;

{ the form a text is compared in: as a search compares, without full stops
  and commas }
function FindForm(const S: string): string;
var
  I, N: Integer;
begin
  Result := SearchForm(S);
  if (Pos('.', Result) = 0) and (Pos(',', Result) = 0) then Exit;
  N := 0;
  for I := 1 to Length(Result) do
    if not (Result[I] in ['.', ',']) then
    begin
      Inc(N);
      Result[N] := Result[I];
    end;
  SetLength(Result, N);
end;

function RemoteFindRows(const ARows: TRemoteRows; const AText: string; out ACount: Integer): TRemoteFound;
var
  Words: TStringList;
  Title, Sub, Artist: string;
  I, W, N: Integer;
  Hit: Boolean;
begin
  Result := nil;
  ACount := 0;
  Words := TStringList.Create;
  try
    Words.Delimiter := ' ';
    Words.StrictDelimiter := True;
    Words.DelimitedText := FindForm(AText);
    for I := Words.Count - 1 downto 0 do
      if Words[I] = '' then Words.Delete(I);
    if Words.Count = 0 then Exit;
    N := 0;
    Sub := '';
    Artist := '';
    for I := 0 to High(ARows) do
    begin
      Title := FindForm(ARows[I].Title);
      { the tracks of an album follow each other with the same artist and
        album: their form is made once }
      if (I = 0) or (ARows[I].Sub <> ARows[I - 1].Sub) then Sub := FindForm(ARows[I].Sub);
      if (I = 0) or (ARows[I].AlbumArtist <> ARows[I - 1].AlbumArtist) then Artist := FindForm(ARows[I].AlbumArtist);
      Hit := True;
      for W := 0 to Words.Count - 1 do
        if (Pos(Words[W], Title) = 0) and (Pos(Words[W], Sub) = 0) and (Pos(Words[W], Artist) = 0) then
        begin
          Hit := False;
          Break;
        end;
      if not Hit then Continue;
      Inc(ACount);
      if N >= REMOTE_FIND_MAX then Continue;
      if N >= Length(Result) then SetLength(Result, N * 2 + 16);
      Result[N] := I;
      Inc(N);
    end;
    SetLength(Result, N);
  finally
    Words.Free;
  end;
end;
function FoundTail(const AText: string; ACount: Integer; const AFound: TRemoteFound): string;
var
  SB: TStringBuilder;
  I: Integer;
begin
  SB := TStringBuilder.Create;
  try
    SB.Append(',"q":').Append(JsonStr(AText)).Append(',"count":').Append(ACount).Append(',"rows":[');
    for I := 0 to High(AFound) do
    begin
      if I > 0 then SB.Append(',');
      SB.Append(AFound[I]);
    end;
    SB.Append(']}');
    Result := SB.ToString;
  finally
    SB.Free;
  end;
end;

function RemoteQueueFoundJson(AVersion: Integer; const AText: string; ACount: Integer; const AFound: TRemoteFound): string;
begin
  Result := '{"t":"qfound","ver":' + IntToStr(AVersion) + FoundTail(AText, ACount, AFound);
end;

function RemoteQueueFoundGoneJson(AVersion: Integer; const AText: string): string;
begin
  Result := '{"t":"qfound","ver":' + IntToStr(AVersion) + ',"q":' + JsonStr(AText) + ',"gone":1}';
end;

function RemoteListFoundJson(AVersion, AList: Integer; const AText: string; ACount: Integer; const AFound: TRemoteFound): string;
begin
  Result := '{"t":"pfound","ver":' + IntToStr(AVersion) + ',"n":' + IntToStr(AList) + FoundTail(AText, ACount, AFound);
end;
end.
