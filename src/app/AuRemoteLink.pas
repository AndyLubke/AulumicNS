unit AuRemoteLink;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteLink
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What goes between the remote control's server thread and the main thread:
  the commands a device sends (a few fixed words, each with a few numbers; two
  of them name several rows) on their way in, and on the way out the state of
  the player as one
  JSON text, the cover of the playing track as a JPEG file and the answers
  to a device's questions (rows of a list), each for that device alone.

  TRemoteLink holds them under its own lock. The server thread puts commands
  in and reads state, cover and answers; the main thread takes the commands
  and sets state, cover and answers. Neither ever waits for the other.
  =============================================================================}

interface

uses
  Classes, SysUtils, SyncObjs;

const
  { a command line is short; anything longer is not one }
  REMOTE_COMMAND_MAX = 48;
  { ... but for a search: its text may be this long (bytes) }
  REMOTE_SEARCH_MAX = 100;
  { ... and not shorter than this: one letter would find most of a library }
  REMOTE_SEARCH_MIN = 2;
  { ... and for a command that names several rows: so many of them at most,
    each a number of nine digits with its space }
  REMOTE_SELECT_MAX = 100;
  REMOTE_SELECT_COMMAND_MAX = REMOTE_COMMAND_MAX + REMOTE_SELECT_MAX * 10;
  { what is done with the rows of a library list }
  REMOTE_SELECT_PLAY = 0;
  REMOTE_SELECT_NEXT = 1;
  REMOTE_SELECT_ADD = 2;
  { waiting for the main thread; more than this is thrown away }
  REMOTE_QUEUE_MAX = 64;
  { answers waiting for the server thread; more than this are thrown away }
  REMOTE_REPLIES_MAX = 64;
  REMOTE_VOLUME_MAX = 1000;
  REMOTE_SEEK_MAX = 1000;       // a position in thousandths of the track
  REMOTE_RATING_MAX = 5;
  { a place in a list, the number of an entry, a version }
  REMOTE_NUMBER_MAX = 999999999;
  { the signal path as the page shows it }
  REMOTE_SIGNAL_NONE = 0;
  REMOTE_SIGNAL_BITPERFECT = 1;
  REMOTE_SIGNAL_CHANGED = 2;

type
  TRemoteCmdKind = (
    rcPlayPause, rcNext, rcPrev, rcSeek, rcVolume, rcRate, rcHeart,
    { questions: the rows of the queue from a place, the list of playlists,
      the rows of one playlist }
    rcQueueRows, rcLists, rcListRows,
    { a track of the queue played or taken out (by its entry number), a
      playlist played from one of its tracks }
    rcQueuePlay, rcQueueRemove, rcListPlay,
    { the library. Questions: a row of a list opened, the rows of a list, the
      list of a place further up, a search. What is done with a row: played
      now, put behind the playing track, added to the queue. }
    rcLibOpen, rcLibRows, rcLibUp, rcLibFind,
    rcLibPlay, rcLibNext, rcLibAdd,
    { the settings: the tone control on / off, a tone preset (the version of
      the list and its place, 0 = Flat), ReplayGain, shuffle, repeat, stop
      after the current track }
    rcTone, rcPreset, rcReplayGain, rcShuffle, rcRepeat, rcStopAfter,
    { several rows at once: rows of a library list played, put behind the
      playing track or added; tracks of the queue taken out }
    rcLibSome, rcQueueRemoveSome,
    { all of a list but some rows: every row of a library list played, put
      behind the playing track or added; every track of the queue taken out }
    rcLibAll, rcQueueRemoveAll,
    { a question: the albums of the queue from a place }
    rcQueueGroups,
    { a question: the albums of a found list - the list, the view, the first
      album }
    rcLibGroups,
    { a playlist's tracks: a question for its albums (the version of the list
      of playlists, the playlist, the first album); several of its rows, or
      all but some, played, put behind the playing track or added }
    rcListGroups, rcListSome, rcListAll);

  TRemoteNumbers = array of Integer;

  TRemoteCommand = record
    Kind: TRemoteCmdKind;
    { rcSeek: 0 .. 1000, rcVolume: 0 .. 1000, rcRate: 0 .. 5;
      rcQueueRows: the first row; rcQueueGroups: the first album;
      rcQueuePlay / rcQueueRemove: the entry;
      rcListRows: the version of the list of playlists, the playlist's place
      in it, the first row; rcListPlay: the same with the track's place }
    Value, Value2, Value3: Integer;
    { the library (AuRemoteLists has the views): rcLibOpen: the list, the
      row, the view; rcLibRows: the list, the view, the first row; rcLibUp:
      the list, how many levels up, the view; rcLibFind: the view, and Text;
      rcLibPlay / rcLibNext / rcLibAdd: the list, the view, the row.
      rcLibOpen and the three that do something also bring the version of
      the library their row was seen in (Value4): a row of another version
      may be another album. }
    Value4: Integer;
    { rcLibSome: the list, the view, what is done (REMOTE_SELECT_*) and the
      version of the library in Value .. Value4, the rows in Rows;
      rcQueueRemoveSome: the entries in Rows. One to REMOTE_SELECT_MAX
      numbers, each larger than the one before.
      rcLibAll (the numbers of rcLibSome) and rcQueueRemoveAll (the version
      of the queue in Value): Rows are the rows or entries left out, none to
      REMOTE_SELECT_MAX of them. rcListSome / rcListAll: what is done, the
      version of the list of playlists and the playlist in Value3, Value and
      Value2, the rows (or the rows left out) in Rows. No other command has
      rows. }
    Rows: TRemoteNumbers;
    Text: string;         // rcLibFind: what is searched for
    Conn: Integer;        // the connection it came on (0: none); answers go there
  end;
  TRemoteCommands = array of TRemoteCommand;

  TRemoteReply = record
    Conn: Integer;
    Text: string;
  end;
  TRemoteReplies = array of TRemoteReply;

  { the player as the Playing and Queue tabs show it }
  TRemoteNow = record
    HasTrack: Boolean;
    Playing: Boolean;
    Title, Artist, Album: string;
    Source: string;           // "FLAC  •  24 bit / 96 kHz"
    { what is done on the way to the device, as the banner's rate line says
      it ("DSD to PCM: 705.6 kHz"); '' when nothing is done }
    SignalLine: string;
    Signal: Integer;          // REMOTE_SIGNAL_*
    Rating: Integer;          // 0 .. 5
    Favourite: Boolean;
    PosSec, DurSec: Integer;  // whole seconds; DurSec 0: the length is not known
    Volume: Integer;          // 0 .. 1000
    Muted: Boolean;
    VolumeFixed: Boolean;     // the volume cannot be changed now
    CoverId: Integer;         // 0: no cover; another number: another picture
    { the queue: its rows change with QueueVer; the playing row and the one
      that follows by their places (-1: none) }
    QueueVer: Integer;
    QueuePos, QueueNext: Integer;
    QueueCount, QueueSec: Integer;
    QueueName: string;        // the playlist it was made from
    QueueAuto: Boolean;       // ... an auto-playlist: nothing can be taken out
    { the list of playlists and their rows change with ListsVer }
    ListsVer: Integer;
    { the library's lists change with LibVer; whether tracks can be added to
      the queue now, and put right behind the playing track }
    LibVer: Integer;
    CanAdd, CanNext: Boolean;
    { the settings }
    ToneOn: Boolean;
    ToneDsd: Boolean;         // DSD goes out as DSD: the tone control does nothing now
    PresetText: string;       // what the bands match: a preset's name, Flat, Custom
    Presets: array of string; // the names of the presets (Flat is not one of them)
    PresetVer: Integer;       // changes with the list
    ReplayGain: Integer;      // 0 .. 2, as in Preferences
    Shuffle: Integer;         // 0 off, 1 tracks, 2 albums
    RepeatMode: Integer;      // 0 off, 1 all, 2 one track
    StopAfter: Boolean;
  end;

  TRemoteLink = class
  private
    FLock: TCriticalSection;
    FState: string;
    FStateVersion: Integer;
    FCover: string;
    FCoverId: Integer;
    FCoverCount: Integer;
    FQueue: TRemoteCommands;
    FReplies: TRemoteReplies;
    FThumbDir: string;
  public
    constructor Create;
    destructor Destroy; override;
    { the main thread: the state as JSON; True when it is another one }
    function SetState(const AJson: string): Boolean;
    { the main thread: the cover as a JPEG file ('' = none); gives its id }
    function SetCover(const AJpeg: string): Integer;
    function CoverId: Integer;
    { the folder of the albums' small cover pictures, with its delimiter
      ('': none). Set by the main thread, read by the server thread. }
    procedure SetThumbDir(const ADir: string);
    function ThumbDir: string;
    { the main thread: an answer for one connection; False when too many wait }
    function Reply(AConn: Integer; const AText: string): Boolean;
    { the server thread }
    function State(out AVersion: Integer): string;
    function StateVersion: Integer;
    function Cover: string;
    { the server thread: False when the queue is full. A new position or
      volume takes the place of one that still waits; a question that waits
      already is not asked twice. }
    function Push(const ACmd: TRemoteCommand): Boolean;
    { the server thread: the answers, in the order they were given }
    function TakeReplies: TRemoteReplies;
    { the main thread: everything that waits, in the order it came }
    function Take: TRemoteCommands;
  end;

{ a message of a device as a command; False for anything else }
function ParseRemoteCommand(const AText: string; out ACmd: TRemoteCommand): Boolean;
{ what a command does with rows of the library (rcLibPlay, rcLibNext or
  rcLibAdd) and with which rows: the one row of such a command, or the rows
  of rcLibSome }
function RemoteLibActionOf(const ACmd: TRemoteCommand; out ARows: TRemoteNumbers): TRemoteCmdKind;
{ the rows of a command are the ones left out: it means all the others of
  its list (rcLibAll, rcQueueRemoveAll) }
function RemoteAllBut(const ACmd: TRemoteCommand): Boolean;
{ the state as the page gets it }
function RemoteStateJson(const N: TRemoteNow): string;

implementation

uses
  AuRemoteProto;

const
  CMD_WORDS: array[TRemoteCmdKind] of string = (
    'playpause', 'next', 'prev', 'seek', 'volume', 'rate', 'heart',
    'queue', 'lists', 'pl', 'qplay', 'qremove', 'pplay',
    'lopen', 'lrows', 'lup', 'lfind', 'lplay', 'lnext', 'ladd',
    'tone', 'preset', 'rg', 'shuffle', 'repeat', 'stopafter',
    'lsel', 'qsel', 'lall', 'qall', 'qgroups', 'lgroups',
    'pgroups', 'psel', 'pall');
  { how many numbers follow the word, and the largest each may be. The two
    commands with rows are read by ParseRows: here they have the numbers in
    front of their rows. }
  CMD_ARGS: array[TRemoteCmdKind] of Integer = (0, 0, 0, 1, 1, 1, 0, 1, 0, 3, 1, 1, 3,
    4, 3, 3, 1, 4, 4, 4,
    1, 2, 1, 1, 1, 1,
    4, 0, 4, 1, 1, 3,
    3, 3, 3);
  CMD_MAX: array[TRemoteCmdKind] of Integer = (0, 0, 0, REMOTE_SEEK_MAX, REMOTE_VOLUME_MAX,
    REMOTE_RATING_MAX, 0, REMOTE_NUMBER_MAX, 0, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX,
    REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX,
    REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX,
    REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX,
    1, REMOTE_NUMBER_MAX, 2, 2, 2, 1,
    REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX,
    REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX, REMOTE_NUMBER_MAX);
  FIND_WORD = 'lfind ';

{ a whole number without a sign: at most four digits for a small range, nine
  for a place or an entry }
function ParseNumber(const S: string; AMax: Integer; out AValue: Integer): Boolean;
var
  I, MaxDigits: Integer;
  V: Int64;
begin
  Result := False;
  AValue := 0;
  if AMax <= 9999 then MaxDigits := 4 else MaxDigits := 9;
  if (S = '') or (Length(S) > MaxDigits) then Exit;
  V := 0;
  for I := 1 to Length(S) do
  begin
    if not (S[I] in ['0'..'9']) then Exit;
    V := V * 10 + Ord(S[I]) - Ord('0');
  end;
  if V > AMax then Exit;
  AValue := Integer(V);
  Result := True;
end;

{ A command with rows: the word, its numbers in front (for the library what
  is done, the list, the view and the library's version; for all of the
  queue its version), then one to REMOTE_SELECT_MAX rows, each larger than
  the one before - so no row comes twice, and the same selection is always
  the same text. A command for all of a list names the rows left out, and
  may name none. Every part is followed by exactly one space, as in the
  other commands. }
function ParseRows(const AText: string; AKind: TRemoteCmdKind; out ACmd: TRemoteCommand): Boolean;
var
  P, Start, N, V, Max, Count: Integer;
  Head: array[0..3] of Integer;
  Rows: TRemoteNumbers;
begin
  Result := False;
  ACmd := Default(TRemoteCommand);
  if Length(AText) > REMOTE_SELECT_COMMAND_MAX then Exit;
  Head[0] := 0; Head[1] := 0; Head[2] := 0; Head[3] := 0;
  Rows := nil;
  SetLength(Rows, REMOTE_SELECT_MAX);
  Count := 0;
  N := 0;
  Start := Length(CMD_WORDS[AKind]) + 2;
  for P := Start to Length(AText) + 1 do
    if (P > Length(AText)) or (AText[P] = ' ') then
    begin
      if N < CMD_ARGS[AKind] then
      begin
        if (AKind in [rcLibSome, rcLibAll, rcListSome, rcListAll]) and (N = 0) then Max := REMOTE_SELECT_ADD
        else Max := CMD_MAX[AKind];
        if not ParseNumber(Copy(AText, Start, P - Start), Max, V) then Exit;
        Head[N] := V;
      end
      else
      begin
        if Count >= REMOTE_SELECT_MAX then Exit;
        if not ParseNumber(Copy(AText, Start, P - Start), REMOTE_NUMBER_MAX, V) then Exit;
        if (Count > 0) and (V <= Rows[Count - 1]) then Exit;
        Rows[Count] := V;
        Inc(Count);
      end;
      Inc(N);
      Start := P + 1;
    end;
  if N < CMD_ARGS[AKind] then Exit;
  if (Count = 0) and not (AKind in [rcLibAll, rcQueueRemoveAll, rcListAll]) then Exit;
  SetLength(Rows, Count);
  ACmd.Kind := AKind;
  if AKind in [rcLibSome, rcLibAll] then
  begin
    ACmd.Value3 := Head[0];
    ACmd.Value := Head[1];
    ACmd.Value2 := Head[2];
    ACmd.Value4 := Head[3];
  end
  else if AKind in [rcListSome, rcListAll] then
  begin
    { what is done, the version of the list of playlists, the playlist }
    ACmd.Value3 := Head[0];
    ACmd.Value := Head[1];
    ACmd.Value2 := Head[2];
  end
  else if AKind = rcQueueRemoveAll then
    ACmd.Value := Head[0];
  ACmd.Rows := Rows;
  Result := True;
end;

function RemoteLibActionOf(const ACmd: TRemoteCommand; out ARows: TRemoteNumbers): TRemoteCmdKind;
begin
  ARows := nil;
  Result := ACmd.Kind;
  if not (ACmd.Kind in [rcLibSome, rcLibAll]) then
  begin
    SetLength(ARows, 1);
    ARows[0] := ACmd.Value3;
    Exit;
  end;
  ARows := ACmd.Rows;
  case ACmd.Value3 of
    REMOTE_SELECT_PLAY: Result := rcLibPlay;
    REMOTE_SELECT_NEXT: Result := rcLibNext;
  else
    Result := rcLibAdd;
  end;
end;

function RemoteAllBut(const ACmd: TRemoteCommand): Boolean;
begin
  Result := ACmd.Kind in [rcLibAll, rcQueueRemoveAll, rcListAll];
end;

function ParseRemoteCommand(const AText: string; out ACmd: TRemoteCommand): Boolean;
var
  Parts: array[0..4] of string;
  N, P, Start, I: Integer;
  K: TRemoteCmdKind;
  Found: Boolean;
  V: array[0..3] of Integer;
begin
  Result := False;
  ACmd := Default(TRemoteCommand);
  { a search: the word, the view, then the text as it is (no control
    characters, not empty, not too long) }
  if Copy(AText, 1, Length(FIND_WORD)) = FIND_WORD then
  begin
    P := Pos(' ', AText, Length(FIND_WORD) + 1);
    if (P = 0) or not ParseNumber(Copy(AText, Length(FIND_WORD) + 1, P - Length(FIND_WORD) - 1),
      REMOTE_NUMBER_MAX, I) then Exit;
    N := Length(AText) - P;
    if (N < REMOTE_SEARCH_MIN) or (N > REMOTE_SEARCH_MAX) then Exit;
    for Start := P + 1 to Length(AText) do
      if AText[Start] < ' ' then Exit;
    ACmd.Kind := rcLibFind;
    ACmd.Value := I;
    ACmd.Text := Copy(AText, P + 1, N);
    Exit(True);
  end;
  { several rows: a longer line with its own limits }
  for K in [rcLibSome, rcQueueRemoveSome, rcLibAll, rcQueueRemoveAll, rcListSome, rcListAll] do
    if Copy(AText, 1, Length(CMD_WORDS[K]) + 1) = CMD_WORDS[K] + ' ' then
      Exit(ParseRows(AText, K, ACmd));
  if (AText = '') or (Length(AText) > REMOTE_COMMAND_MAX) then Exit;
  { the word and its numbers, each part followed by exactly one space }
  for N := Low(Parts) to High(Parts) do Parts[N] := '';
  N := 0;
  Start := 1;
  for P := 1 to Length(AText) + 1 do
    if (P > Length(AText)) or (AText[P] = ' ') then
    begin
      if N > High(Parts) then Exit;
      Parts[N] := Copy(AText, Start, P - Start);
      if Parts[N] = '' then Exit;
      Inc(N);
      Start := P + 1;
    end;
  Found := False;
  K := rcPlayPause;
  for K := Low(TRemoteCmdKind) to High(TRemoteCmdKind) do
    if Parts[0] = CMD_WORDS[K] then
    begin
      Found := True;
      Break;
    end;
  if not Found or (K in [rcLibFind, rcLibSome, rcQueueRemoveSome, rcLibAll, rcQueueRemoveAll, rcListSome, rcListAll])
    or (N - 1 <> CMD_ARGS[K]) then Exit;
  V[0] := 0; V[1] := 0; V[2] := 0; V[3] := 0;
  for I := 1 to N - 1 do
    if not ParseNumber(Parts[I], CMD_MAX[K], V[I - 1]) then Exit;
  ACmd.Kind := K;
  ACmd.Value := V[0];
  ACmd.Value2 := V[1];
  ACmd.Value3 := V[2];
  ACmd.Value4 := V[3];
  Result := True;
end;

function BoolText(B: Boolean): string;
begin
  if B then Result := 'true' else Result := 'false';
end;

function RemoteStateJson(const N: TRemoteNow): string;
var
  I: Integer;
  Names: string;
begin
  Names := '';
  for I := 0 to High(N.Presets) do
  begin
    if I > 0 then Names := Names + ',';
    Names := Names + JsonStr(N.Presets[I]);
  end;
  Result := '{"t":"state"'
    + ',"track":' + BoolText(N.HasTrack)
    + ',"playing":' + BoolText(N.Playing)
    + ',"title":' + JsonStr(N.Title)
    + ',"artist":' + JsonStr(N.Artist)
    + ',"album":' + JsonStr(N.Album)
    + ',"source":' + JsonStr(N.Source)
    + ',"path":' + JsonStr(N.SignalLine)
    + ',"signal":' + IntToStr(N.Signal)
    + ',"rating":' + IntToStr(N.Rating)
    + ',"fav":' + BoolText(N.Favourite)
    + ',"pos":' + IntToStr(N.PosSec)
    + ',"dur":' + IntToStr(N.DurSec)
    + ',"vol":' + IntToStr(N.Volume)
    + ',"muted":' + BoolText(N.Muted)
    + ',"volfixed":' + BoolText(N.VolumeFixed)
    + ',"cover":' + IntToStr(N.CoverId)
    + ',"qver":' + IntToStr(N.QueueVer)
    + ',"qpos":' + IntToStr(N.QueuePos)
    + ',"qnext":' + IntToStr(N.QueueNext)
    + ',"qcount":' + IntToStr(N.QueueCount)
    + ',"qsec":' + IntToStr(N.QueueSec)
    + ',"qname":' + JsonStr(N.QueueName)
    + ',"qauto":' + BoolText(N.QueueAuto)
    + ',"lver":' + IntToStr(N.ListsVer)
    + ',"libver":' + IntToStr(N.LibVer)
    + ',"canadd":' + BoolText(N.CanAdd)
    + ',"cannext":' + BoolText(N.CanNext)
    + ',"tone":' + BoolText(N.ToneOn)
    + ',"tonedsd":' + BoolText(N.ToneDsd)
    + ',"preset":' + JsonStr(N.PresetText)
    + ',"presets":[' + Names + ']'
    + ',"pver":' + IntToStr(N.PresetVer)
    + ',"rg":' + IntToStr(N.ReplayGain)
    + ',"shuffle":' + IntToStr(N.Shuffle)
    + ',"repeat":' + IntToStr(N.RepeatMode)
    + ',"stopafter":' + BoolText(N.StopAfter)
    + '}';
end;

{ ---- TRemoteLink ---- }

constructor TRemoteLink.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
end;

destructor TRemoteLink.Destroy;
begin
  FLock.Free;
  inherited Destroy;
end;

function TRemoteLink.SetState(const AJson: string): Boolean;
begin
  FLock.Enter;
  try
    Result := AJson <> FState;
    if Result then
    begin
      FState := AJson;
      Inc(FStateVersion);
    end;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.SetCover(const AJpeg: string): Integer;
begin
  FLock.Enter;
  try
    FCover := AJpeg;
    if AJpeg = '' then FCoverId := 0
    else
    begin
      { never 0, and never a number a picture had before (a browser keeps
        the pictures it has by their address) }
      Inc(FCoverCount);
      if FCoverCount <= 0 then FCoverCount := 1;
      FCoverId := FCoverCount;
    end;
    Result := FCoverId;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.CoverId: Integer;
begin
  FLock.Enter;
  try
    Result := FCoverId;
  finally
    FLock.Leave;
  end;
end;

procedure TRemoteLink.SetThumbDir(const ADir: string);
begin
  FLock.Enter;
  try
    FThumbDir := ADir;
    UniqueString(FThumbDir);
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.ThumbDir: string;
begin
  FLock.Enter;
  try
    Result := FThumbDir;
    UniqueString(Result);
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.Reply(AConn: Integer; const AText: string): Boolean;
var
  N: Integer;
begin
  FLock.Enter;
  try
    N := Length(FReplies);
    Result := (AConn > 0) and (N < REMOTE_REPLIES_MAX);
    if not Result then Exit;
    SetLength(FReplies, N + 1);
    FReplies[N].Conn := AConn;
    FReplies[N].Text := AText;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.TakeReplies: TRemoteReplies;
begin
  FLock.Enter;
  try
    Result := FReplies;
    FReplies := nil;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.State(out AVersion: Integer): string;
begin
  FLock.Enter;
  try
    Result := FState;
    AVersion := FStateVersion;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.StateVersion: Integer;
begin
  FLock.Enter;
  try
    Result := FStateVersion;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.Cover: string;
begin
  FLock.Enter;
  try
    Result := FCover;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.Push(const ACmd: TRemoteCommand): Boolean;
var
  I, N: Integer;
begin
  FLock.Enter;
  try
    { a slider that is dragged sends many values: only the last one counts }
    if ACmd.Kind in [rcSeek, rcVolume] then
      for I := 0 to High(FQueue) do
        if FQueue[I].Kind = ACmd.Kind then
        begin
          FQueue[I].Value := ACmd.Value;
          Exit(True);
        end;
    { a list that is scrolled to and fro asks again for what it asked for }
    if ACmd.Kind in [rcQueueRows, rcQueueGroups, rcLists, rcListRows, rcLibRows, rcLibGroups, rcListGroups] then
      for I := 0 to High(FQueue) do
        if (FQueue[I].Kind = ACmd.Kind) and (FQueue[I].Conn = ACmd.Conn) and (FQueue[I].Value = ACmd.Value)
          and (FQueue[I].Value2 = ACmd.Value2) and (FQueue[I].Value3 = ACmd.Value3) then
          Exit(True);
    { a search typed on: only the last text of a device counts }
    if ACmd.Kind = rcLibFind then
      for I := 0 to High(FQueue) do
        if (FQueue[I].Kind = rcLibFind) and (FQueue[I].Conn = ACmd.Conn) then
        begin
          FQueue[I] := ACmd;
          Exit(True);
        end;
    N := Length(FQueue);
    if N >= REMOTE_QUEUE_MAX then Exit(False);
    SetLength(FQueue, N + 1);
    FQueue[N] := ACmd;
    Result := True;
  finally
    FLock.Leave;
  end;
end;

function TRemoteLink.Take: TRemoteCommands;
begin
  FLock.Enter;
  try
    Result := FQueue;
    FQueue := nil;
  finally
    FLock.Leave;
  end;
end;

end.
