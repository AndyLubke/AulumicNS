unit AuRemoteLists;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteLists
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The lists of the remote control as a device gets them: the queue, the
  playlists and the tracks of one playlist. A list goes out in pieces of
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

type
  TRemoteRow = record
    Id: Integer;          // the queue: the entry's number for qplay / qremove
    Title, Sub: string;   // Sub: "Artist  ·  Album"
    Seconds: Integer;     // 0: not known
    Path: string;         // the file (never sent)
  end;
  TRemoteRows = array of TRemoteRow;

  TRemoteListItem = record
    Name: string;
    Count: Integer;
    Auto: Boolean;        // an auto-playlist
    Playing: Boolean;     // the queue was made from it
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
{ the playlists, then the auto-playlists }
function RemoteListsJson(AVersion: Integer; const AItems: TRemoteListItems): string;
{ the rows of the playlist at place AList of the list of version AVersion }
function RemoteListJson(AVersion, AList, AFrom: Integer; const AItem: TRemoteListItem;
  ASeconds: Integer; const ARows: TRemoteRows): string;
{ a playlist asked for from a list that is no longer the one there is }
function RemoteListGoneJson(AList: Integer): string;

implementation

uses
  Classes, AuRemoteProto;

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
    S := S + JsonStr(ARows[I].Title) + ',' + JsonStr(ARows[I].Sub) + ',' + IntToStr(ARows[I].Seconds) + ']';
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
      + BoolNum(AItems[I].Auto) + ',' + BoolNum(AItems[I].Playing) + ']';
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
      S := '[' + IntToStr(APageRows[I].Kind) + ',' + JsonStr(APageRows[I].Caption) + ','
        + JsonStr(APageRows[I].Sub) + ',' + BoolNum(APageRows[I].HasChildren) + ','
        + IntToStr(APageRows[I].Count) + ']';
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

end.
