unit uDbStore;

{ ==============================================================================
  AulumicNS - uDbStore
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The storage of the library and the user statistics (library.adb +
  library.jnl, stats.adb + stats.jnl):

    <name>.adb   snapshot: header (magic, format version, generation, body
                 length), the body, CRC-32 over header and body. Written
                 atomically (uOSUtils.SaveStreamAtomic: temporary file,
                 flushed, renamed over the old one).
    <name>.jnl   journal of the changes since that snapshot: a header with
                 the generation of its snapshot, then records
                 [length][CRC-32][payload]. A torn last record (crash during a
                 write) is ignored and cut off before the next append; a
                 journal of another generation is ignored (it was already
                 merged into a newer snapshot when the snapshot was written).

  A file another program holds open is not a damaged file. A snapshot that
  cannot be opened gives dlInUse: its owner then holds the journal
  (TDbJournal.Held) and saves nothing, so both files stay as they are. A
  journal that cannot be opened is "unread": its owner reads it again before
  its next write (Replay); when that fails too, the file is renamed to
  <name>.jnl.unread-<time> before a new journal is begun, and the next start
  reads it with the journal (ReplayAside).

  A write that fails is not a held file either. SaveSnapshot hands out the
  system's reason; a journal that could not take a record says so (Failed,
  LastError) until its owner has written the next snapshot, which holds
  every change. The owners remember both and say them (SaveFailed).

  TDbWriter / TDbReader read and write little-endian fields; the reader
  checks every length and raises EDbFormat on a damaged body. TDbStrPool
  interns the strings of a snapshot (folders, artists, albums repeat), so a
  track stores small ids.

  No shared state; a TDbJournal is used by one owner under its own lock.
  =============================================================================}

{$mode ObjFPC}{$H+}
{$R-}{$Q-}

interface

uses
  Classes, SysUtils, contnrs;

type
  EDbFormat = class(Exception);

  { TDbWriter }

  TDbWriter = class
  private
    FData: TBytes;
    FLen: Integer;
    procedure Need(N: Integer); inline;
  public
    procedure U8(V: Byte);
    procedure U32(V: Cardinal);
    procedure I32(V: Integer);
    procedure I64(V: Int64);
    procedure U64(V: QWord);
    procedure Bool(V: Boolean);
    procedure Dbl(V: Double);
    { UTF-8 text with a 32-bit length }
    procedure Str(const S: string);
    procedure Raw(const Buf; N: Integer);
    function Bytes: TBytes;
    property Size: Integer read FLen;
  end;

  { TDbReader }

  TDbReader = class
  private
    FData: TBytes;
    FPos, FEnd: Integer;
    procedure Need(N: Integer); inline;
  public
    constructor Create(const AData: TBytes; AStart: Integer = 0; ALen: Integer = -1);
    function U8: Byte;
    function U32: Cardinal;
    function I32: Integer;
    function I64: Int64;
    function U64: QWord;
    function Bool: Boolean;
    function Dbl: Double;
    function Str: string;
    { a count that the rest of the data can hold (each item at least AMinItemBytes) }
    function Count(AMinItemBytes: Integer): Integer;
    function AtEnd: Boolean;
    property Position: Integer read FPos;
  end;

  { TDbStrPool: the strings of a snapshot; id 0 is the empty string }

  TDbStrPool = class
  private
    FItems: array of string;
    FCount: Integer;
    FMap: TFPDataHashTable;      // string -> id + 1
  public
    constructor Create;
    destructor Destroy; override;
    function Intern(const S: string): Cardinal;
    { as Intern, but a new text is kept as a copy made here (the caller's
      string may live in another thread's memory) }
    function InternCopy(const S: string): Cardinal;
    function Str(Id: Cardinal): string;
    procedure WriteTo(W: TDbWriter);
    procedure ReadFrom(R: TDbReader);
    property Count: Integer read FCount;
  end;

  { TDbJournal }

  TDbJournal = class
  private
    FFile: string;
    FMagic: AnsiString;
    FStream: TFileStream;
    FGeneration: QWord;
    FValidEnd: Int64;            // end of the last good record (from Replay)
    FKnown: Boolean;             // FGeneration / FValidEnd describe the file
    FUnread: Boolean;            // the file is there but could not be opened by Replay
    FBadHeader: Boolean;         // the file is there, its header is not a journal's
    FHeld: Boolean;
    FFailed: Boolean;
    FLastError: string;
    FBatch: Integer;            // BeginBatch calls that are still open
    FBatchPending: Boolean;      // records of the batch are not flushed yet
    function KeepUnreadAside: Boolean;
    function OpenForAppend: Boolean;
  public
    constructor Create(const AFile: string; const AMagic: AnsiString);
    destructor Destroy; override;
    { the payloads of the journal of snapshot AGeneration (none when the
      journal is missing, damaged in its header or of another generation).
      The open is tried ATries times, 50 ms apart; a file that still cannot
      be opened leaves Unread set. A damaged record with good ones behind it
      is passed over. }
    function Replay(AGeneration: QWord; APayloads: TList; ATries: Integer = 10): Integer;
    { the payloads of the journals kept aside (<name>.unread-<time>) that
      belong to snapshot AGeneration, oldest first: call it before Replay.
      They stay until a newer snapshot is loaded: those of an older snapshot
      are deleted here. }
    function ReplayAside(AGeneration: QWord; APayloads: TList): Integer;
    { a new, empty journal for snapshot AGeneration }
    function Reset(AGeneration: QWord): Boolean;
    { after snapshot AGeneration was written: the journal is no longer held,
      nothing counts as failed (the snapshot has every change) and a new,
      empty journal is begun. False when that could not be begun: the next
      Append tries again. }
    function StartAfterSnapshot(AGeneration: QWord): Boolean;
    { appends one record and flushes it to the disk }
    function Append(const APayload: TBytes): Boolean;
    { many records in a row: they are flushed together at EndBatch (a flush
      per record is about half a millisecond on a fast disk, so some thousand
      records would be seconds). The calls nest. }
    procedure BeginBatch;
    procedure EndBatch;
    procedure Close;
    function Size: Int64;
    property FileName: string read FFile;
    { the journal file is there, but Replay could not open it }
    property Unread: Boolean read FUnread;
    { nothing is written while set: Append and Reset fail and leave the file
      as it is (the snapshot of this journal could not be read) }
    property Held: Boolean read FHeld write FHeld;
    { a record could not be written since the last snapshot (the disk is
      full or gone, the file cannot be made): that change is in memory only.
      Never set by a held journal - that one is not written on purpose. }
    property Failed: Boolean read FFailed;
    { why the latest write that failed did so ('' since the last snapshot
      when none has) }
    property LastError: string read FLastError;
  end;

  { a payload of TDbJournal.Replay (owned by the list: FreePayloads) }
  PDbPayload = ^TDbPayload;
  TDbPayload = record
    Data: TBytes;
  end;

  { what LoadSnapshotEx found }
  TDbLoad = (
    dlLoaded,
    dlMissing,     // no such file
    dlInUse,       // the file is there and cannot be opened or read now
    dlDamaged);    // read, and not a whole file of this kind

const
  DB_FORMAT_VERSION = 1;
  { a snapshot that could not be written is not tried again for the size of
    the journal before this time has passed (a save that is asked for is
    always tried) }
  SNAPSHOT_RETRY_MS = 5 * 60 * 1000;

function Crc32Of(P: PByte; Len: Integer; Crc: Cardinal = 0): Cardinal;

{ writes a snapshot atomically; AMagic is 8 characters }
function SaveSnapshot(const AFile: string; const AMagic: AnsiString; AGeneration: QWord;
  const ABody: TBytes; out AError: string): Boolean;
{ reads a snapshot: False with AError when it is missing (AError = ''),
  of another kind, damaged or in use }
function LoadSnapshot(const AFile: string; const AMagic: AnsiString; out AGeneration: QWord;
  out ABody: TBytes; out AError: string): Boolean;
{ the same, telling a file that cannot be opened (another program holds it;
  tried ATries times, 50 ms apart) from a damaged one }
function LoadSnapshotEx(const AFile: string; const AMagic: AnsiString; out AGeneration: QWord;
  out ABody: TBytes; out AError: string; ATries: Integer = 10): TDbLoad;

procedure FreePayloads(AList: TList);

implementation

uses
  Windows, uOSUtils;

const
  SNAP_HEADER = 8 + 4 + 8 + 8;          // magic, version, generation, body length
  JNL_HEADER  = 8 + 4 + 8 + 4;          // magic, version, generation, CRC of the header
  MAX_RECORD  = 64 * 1024 * 1024;
  SNAP_SAVE_TRIES = 3;

  ERR_JOURNAL_NOT_ASIDE = 'the journal is in use by another program and could not be put aside';

var
  CrcTable: array[0..255] of Cardinal;

procedure MakeCrcTable;
var
  I, K: Integer;
  C: Cardinal;
begin
  for I := 0 to 255 do
  begin
    C := Cardinal(I);
    for K := 0 to 7 do
      if (C and 1) <> 0 then C := $EDB88320 xor (C shr 1) else C := C shr 1;
    CrcTable[I] := C;
  end;
end;

function Crc32Of(P: PByte; Len: Integer; Crc: Cardinal): Cardinal;
var
  I: Integer;
begin
  Result := not Crc;
  for I := 0 to Len - 1 do
  begin
    Result := CrcTable[(Result xor P^) and $FF] xor (Result shr 8);
    Inc(P);
  end;
  Result := not Result;
end;

{ TDbWriter }

procedure TDbWriter.Need(N: Integer);
var
  Cap: Integer;
begin
  if FLen + N <= Length(FData) then Exit;
  Cap := Length(FData) * 2;
  if Cap < 4096 then Cap := 4096;
  while Cap < FLen + N do Cap := Cap * 2;
  SetLength(FData, Cap);
end;

procedure TDbWriter.Raw(const Buf; N: Integer);
begin
  if N <= 0 then Exit;
  Need(N);
  Move(Buf, FData[FLen], N);
  Inc(FLen, N);
end;

procedure TDbWriter.U8(V: Byte);
begin
  Raw(V, 1);
end;

procedure TDbWriter.U32(V: Cardinal);
begin
  V := NtoLE(V);
  Raw(V, 4);
end;

procedure TDbWriter.I32(V: Integer);
begin
  U32(Cardinal(V));
end;

procedure TDbWriter.I64(V: Int64);
begin
  V := NtoLE(V);
  Raw(V, 8);
end;

procedure TDbWriter.U64(V: QWord);
begin
  V := NtoLE(V);
  Raw(V, 8);
end;

procedure TDbWriter.Bool(V: Boolean);
begin
  U8(Ord(V));
end;

procedure TDbWriter.Dbl(V: Double);
begin
  Raw(V, 8);
end;

procedure TDbWriter.Str(const S: string);
begin
  U32(Length(S));
  if S <> '' then Raw(S[1], Length(S));
end;

function TDbWriter.Bytes: TBytes;
begin
  Result := Copy(FData, 0, FLen);
end;

{ TDbReader }

constructor TDbReader.Create(const AData: TBytes; AStart: Integer; ALen: Integer);
begin
  inherited Create;
  FData := AData;
  FPos := AStart;
  if ALen < 0 then FEnd := Length(AData) else FEnd := AStart + ALen;
  if (FPos < 0) or (FEnd > Length(AData)) or (FPos > FEnd) then
    raise EDbFormat.Create('invalid data range');
end;

procedure TDbReader.Need(N: Integer);
begin
  if (N < 0) or (FPos + N > FEnd) then
    raise EDbFormat.Create('data ends too early');
end;

function TDbReader.U8: Byte;
begin
  Need(1);
  Result := FData[FPos];
  Inc(FPos);
end;

function TDbReader.U32: Cardinal;
begin
  Need(4);
  Move(FData[FPos], Result, 4);
  Result := LEtoN(Result);
  Inc(FPos, 4);
end;

function TDbReader.I32: Integer;
begin
  Result := Integer(U32);
end;

function TDbReader.I64: Int64;
begin
  Need(8);
  Move(FData[FPos], Result, 8);
  Result := LEtoN(Result);
  Inc(FPos, 8);
end;

function TDbReader.U64: QWord;
begin
  Need(8);
  Move(FData[FPos], Result, 8);
  Result := LEtoN(Result);
  Inc(FPos, 8);
end;

function TDbReader.Bool: Boolean;
begin
  Result := U8 <> 0;
end;

function TDbReader.Dbl: Double;
begin
  Need(8);
  Move(FData[FPos], Result, 8);
  Inc(FPos, 8);
end;

function TDbReader.Str: string;
var
  N: Cardinal;
begin
  N := U32;
  if N > Cardinal(FEnd - FPos) then raise EDbFormat.Create('text longer than the data');
  Result := '';
  if N = 0 then Exit;
  SetLength(Result, N);
  Move(FData[FPos], Result[1], N);
  Inc(FPos, N);
end;

function TDbReader.Count(AMinItemBytes: Integer): Integer;
var
  N: Cardinal;
begin
  N := U32;
  if AMinItemBytes < 1 then AMinItemBytes := 1;
  if Int64(N) * AMinItemBytes > FEnd - FPos then raise EDbFormat.Create('count larger than the data');
  Result := Integer(N);
end;

function TDbReader.AtEnd: Boolean;
begin
  Result := FPos >= FEnd;
end;

{ TDbStrPool }

constructor TDbStrPool.Create;
begin
  inherited Create;
  FMap := TFPDataHashTable.Create;
  SetLength(FItems, 256);
  FItems[0] := '';
  FCount := 1;
end;

destructor TDbStrPool.Destroy;
begin
  FMap.Free;
  inherited Destroy;
end;

function TDbStrPool.Intern(const S: string): Cardinal;
var
  P: Pointer;
begin
  if S = '' then Exit(0);
  P := FMap.Items[S];
  if P <> nil then Exit(Cardinal(PtrUInt(P)) - 1);
  if FCount = Length(FItems) then SetLength(FItems, FCount * 2);
  FItems[FCount] := S;
  Result := FCount;
  Inc(FCount);
  FMap.Add(S, Pointer(PtrUInt(Result) + 1));
end;

function TDbStrPool.InternCopy(const S: string): Cardinal;
var
  P: Pointer;
begin
  if S = '' then Exit(0);
  P := FMap.Items[S];
  if P <> nil then Exit(Cardinal(PtrUInt(P)) - 1);
  Result := Intern(Copy(S, 1, Length(S)));
end;

function TDbStrPool.Str(Id: Cardinal): string;
begin
  if Id >= Cardinal(FCount) then raise EDbFormat.Create('unknown text id');
  Result := FItems[Id];
end;

procedure TDbStrPool.WriteTo(W: TDbWriter);
var
  I: Integer;
begin
  W.U32(FCount - 1);
  for I := 1 to FCount - 1 do W.Str(FItems[I]);
end;

procedure TDbStrPool.ReadFrom(R: TDbReader);
var
  N, I: Integer;
begin
  N := R.Count(4);
  SetLength(FItems, N + 1);
  FItems[0] := '';
  for I := 1 to N do FItems[I] := R.Str;
  FCount := N + 1;
end;

{ snapshots }

function SaveSnapshot(const AFile: string; const AMagic: AnsiString; AGeneration: QWord;
  const ABody: TBytes; out AError: string): Boolean;
var
  W: TDbWriter;
  All: TBytes;
  Crc: Cardinal;
  MS: TBytesStream;
  Tries: Integer;
begin
  Result := False;
  AError := '';
  if Length(AMagic) <> 8 then raise EDbFormat.Create('snapshot magic must have 8 characters');
  W := TDbWriter.Create;
  try
    W.Raw(AMagic[1], 8);
    W.U32(DB_FORMAT_VERSION);
    W.U64(AGeneration);
    W.U64(Length(ABody));
    if Length(ABody) > 0 then W.Raw(ABody[0], Length(ABody));
    All := W.Bytes;
  finally
    W.Free;
  end;
  Crc := NtoLE(Crc32Of(@All[0], Length(All)));
  MS := TBytesStream.Create(nil);
  try
    MS.WriteBuffer(All[0], Length(All));
    MS.WriteBuffer(Crc, 4);
    { the file may be held for a moment (a virus scanner, a backup): tried
      again shortly before the save counts as failed }
    for Tries := 1 to SNAP_SAVE_TRIES do
    begin
      if Tries > 1 then Sleep(100);
      MS.Position := 0;
      try
        Result := SaveStreamAtomic(MS, AFile, AError, True);
      except
        on E: Exception do AError := E.Message;
      end;
      if Result then Break;
    end;
    if Result then AError := '';
  finally
    MS.Free;
  end;
end;

function LoadSnapshot(const AFile: string; const AMagic: AnsiString; out AGeneration: QWord;
  out ABody: TBytes; out AError: string): Boolean;
begin
  Result := LoadSnapshotEx(AFile, AMagic, AGeneration, ABody, AError) = dlLoaded;
end;

function LoadSnapshotEx(const AFile: string; const AMagic: AnsiString; out AGeneration: QWord;
  out ABody: TBytes; out AError: string; ATries: Integer): TDbLoad;
var
  FS: TFileStream;
  All: TBytes;
  Magic: AnsiString;
  Ver: Cardinal;
  BodyLen: QWord;
  Crc, Stored: Cardinal;
  Tries: Integer;
begin
  Result := dlMissing;
  AGeneration := 0;
  ABody := nil;
  AError := '';
  All := nil;
  if not FileExists(AFile) then Exit;
  { another program may hold the file for a moment (a virus scanner, a backup
    at the start). A file that cannot be opened or read is in use, never
    damaged: what is damaged is decided from its bytes alone }
  Result := dlInUse;
  for Tries := 1 to ATries do
  begin
    if Tries > 1 then Sleep(50);
    FS := nil;
    try
      FS := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
      try
        SetLength(All, FS.Size);
        if Length(All) > 0 then FS.ReadBuffer(All[0], Length(All));
        Result := dlDamaged;
      finally
        FS.Free;
      end;
    except
      on E: Exception do AError := E.Message;
    end;
    if Result <> dlInUse then Break;
  end;
  if Result = dlInUse then Exit;
  AError := '';
  if Length(All) < SNAP_HEADER + 4 then
  begin
    AError := 'the file is too short';
    Exit;
  end;
  SetString(Magic, PAnsiChar(@All[0]), 8);
  if Magic <> AMagic then
  begin
    AError := 'not a file of this kind';
    Exit;
  end;
  Move(All[8], Ver, 4);
  Ver := LEtoN(Ver);
  if Ver > DB_FORMAT_VERSION then
  begin
    AError := Format('made by a newer version (format %d)', [Ver]);
    Exit;
  end;
  Move(All[12], AGeneration, 8);
  AGeneration := LEtoN(AGeneration);
  Move(All[20], BodyLen, 8);
  BodyLen := LEtoN(BodyLen);
  if BodyLen <> QWord(Length(All) - SNAP_HEADER - 4) then
  begin
    AError := 'the file is incomplete';
    Exit;
  end;
  Move(All[Length(All) - 4], Stored, 4);
  Stored := LEtoN(Stored);
  Crc := Crc32Of(@All[0], Length(All) - 4);
  if Crc <> Stored then
  begin
    AError := 'checksum error (the file is damaged)';
    Exit;
  end;
  ABody := Copy(All, SNAP_HEADER, BodyLen);
  Result := dlLoaded;
end;

procedure FreePayloads(AList: TList);
var
  I: Integer;
begin
  if AList = nil then Exit;
  for I := 0 to AList.Count - 1 do Dispose(PDbPayload(AList[I]));
  AList.Clear;
end;

{ TDbJournal }

constructor TDbJournal.Create(const AFile: string; const AMagic: AnsiString);
begin
  inherited Create;
  if Length(AMagic) <> 8 then raise EDbFormat.Create('journal magic must have 8 characters');
  FFile := AFile;
  FMagic := AMagic;
end;

destructor TDbJournal.Destroy;
begin
  Close;
  inherited Destroy;
end;

procedure TDbJournal.Close;
begin
  FreeAndNil(FStream);
end;

function TDbJournal.Size: Int64;
begin
  if FStream <> nil then Result := FStream.Size
  else if FKnown then Result := FValidEnd
  else Result := 0;
end;

type
  TJournalRead = (
    jrNone,              // no file, or one that ends before its header does
    jrInUse,             // there, and cannot be opened or read now
    jrBadHeader,         // not the header of a journal of this kind
    jrOtherGeneration,   // of another snapshot
    jrRead);

{ Reads the journal file AFile whole and adds the payloads of its good records
  to APayloads when it belongs to snapshot AWanted. AValidEnd: the end of the
  last good record. A record whose checksum is wrong is passed over when a
  good one follows it (its length still leads to the next record); at the end
  of the file it is a torn write and lies behind AValidEnd. }
function ReadJournalFile(const AFile: string; const AMagic: AnsiString; AWanted: QWord;
  ATries: Integer; APayloads: TList; out AGeneration: QWord; out AValidEnd: Int64): TJournalRead;
var
  FS: TFileStream;
  All: TBytes;
  Magic: AnsiString;
  Ver, HCrc, Len, Crc: Cardinal;
  P: PDbPayload;
  Pos, Total: Int64;
  Tries: Integer;
  Opened: Boolean;
begin
  Result := jrNone;
  AGeneration := 0;
  AValidEnd := 0;
  All := nil;
  if not FileExists(AFile) then Exit;
  Opened := False;
  for Tries := 1 to ATries do
  begin
    if Tries > 1 then Sleep(50);
    try
      FS := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
      try
        SetLength(All, FS.Size);
        if Length(All) > 0 then FS.ReadBuffer(All[0], Length(All));
        Opened := True;
      finally
        FS.Free;
      end;
    except
      Opened := False;
    end;
    if Opened then Break;
  end;
  if not Opened then Exit(jrInUse);
  Total := Length(All);
  if Total < JNL_HEADER then Exit;
  SetString(Magic, PAnsiChar(@All[0]), 8);
  Move(All[8], Ver, 4);
  Move(All[12], AGeneration, 8);
  Move(All[20], HCrc, 4);
  Ver := LEtoN(Ver);
  AGeneration := LEtoN(AGeneration);
  HCrc := LEtoN(HCrc);
  if (Magic <> AMagic) or (Ver > DB_FORMAT_VERSION) or (HCrc <> Crc32Of(@All[0], 20)) then
    Exit(jrBadHeader);
  if AGeneration <> AWanted then Exit(jrOtherGeneration);
  Result := jrRead;
  Pos := JNL_HEADER;
  AValidEnd := Pos;
  while Pos + 8 <= Total do
  begin
    Move(All[Pos], Len, 4);
    Move(All[Pos + 4], Crc, 4);
    Len := LEtoN(Len);
    Crc := LEtoN(Crc);
    if (Len = 0) or (Len > MAX_RECORD) or (Pos + 8 + Len > Total) then Break;
    if Crc32Of(@All[Pos + 8], Len) = Crc then
    begin
      New(P);
      SetLength(P^.Data, Len);
      Move(All[Pos + 8], P^.Data[0], Len);
      APayloads.Add(P);
      AValidEnd := Pos + 8 + Len;
    end;
    Pos := Pos + 8 + Len;
  end;
end;

function TDbJournal.Replay(AGeneration: QWord; APayloads: TList; ATries: Integer): Integer;
var
  Gen: QWord;
  ValidEnd: Int64;
  Before: Integer;
begin
  Result := 0;
  Close;
  FKnown := False;
  FGeneration := AGeneration;
  FValidEnd := 0;
  FUnread := False;
  FBadHeader := False;
  Before := APayloads.Count;
  { a journal that cannot be opened holds changes nobody read: its owner
    tries again before its next write, and it is kept aside before a new one
    is begun. One with a damaged header is kept aside too (as .damaged). }
  case ReadJournalFile(FFile, FMagic, AGeneration, ATries, APayloads, Gen, ValidEnd) of
    jrInUse:     FUnread := True;
    jrBadHeader: FBadHeader := True;
    jrRead:
      begin
        FValidEnd := ValidEnd;
        FKnown := True;
        Result := APayloads.Count - Before;
      end;
  end;
end;

function TDbJournal.ReplayAside(AGeneration: QWord; APayloads: TList): Integer;
var
  Names: TStringList;
  SR: TSearchRec;
  Dir: string;
  Gen: QWord;
  ValidEnd: Int64;
  I, Before: Integer;
begin
  Before := APayloads.Count;
  Dir := ExtractFilePath(FFile);
  Names := TStringList.Create;
  try
    if FindFirst(FFile + '.unread-*', faAnyFile, SR) = 0 then
    begin
      repeat
        if (SR.Attr and faDirectory) = 0 then Names.Add(SR.Name);
      until FindNext(SR) <> 0;
      SysUtils.FindClose(SR);
    end;
    Names.Sort;                    // the time is in the name: oldest first
    for I := 0 to Names.Count - 1 do
      if (ReadJournalFile(Dir + Names[I], FMagic, AGeneration, 2, APayloads, Gen, ValidEnd) =
          jrOtherGeneration) and (Gen < AGeneration) then
        SysUtils.DeleteFile(Dir + Names[I]);  // merged into a snapshot since, or given up
  finally
    Names.Free;
  end;
  Result := APayloads.Count - Before;
end;

{ False: the file is still there under its name and must not be overwritten }
function TDbJournal.KeepUnreadAside: Boolean;
var
  Base, Aside: string;
  N: Integer;
begin
  Result := True;
  if not FileExists(FFile) then
  begin
    FUnread := False;
    FBadHeader := False;
    Exit;
  end;
  if FBadHeader then
  begin
    { one such file is kept, the latest }
    SysUtils.DeleteFile(FFile + '.damaged');
    Result := RenameFile(FFile, FFile + '.damaged');
    if Result then FBadHeader := False;
  end
  else if FUnread then
  begin
    Base := FFile + '.unread-' + FormatDateTime('yyyymmdd-hhnnss', Now);
    Aside := Base;
    N := 1;
    while FileExists(Aside) do
    begin
      Inc(N);
      Aside := Base + '-' + IntToStr(N);
    end;
    Result := RenameFile(FFile, Aside);
    if Result then FUnread := False;
  end;
end;

function TDbJournal.Reset(AGeneration: QWord): Boolean;
var
  Head: array[0..JNL_HEADER - 1] of Byte;
  V32: Cardinal;
  V64: QWord;
begin
  Result := False;
  if FHeld then Exit;
  Close;
  { set before anything can fail: a later try must begin the journal of this
    snapshot, not of the one before }
  FGeneration := AGeneration;
  FKnown := False;
  if not KeepUnreadAside then
  begin
    FLastError := ERR_JOURNAL_NOT_ASIDE;
    Exit;
  end;
  Move(FMagic[1], Head[0], 8);
  V32 := NtoLE(Cardinal(DB_FORMAT_VERSION));
  Move(V32, Head[8], 4);
  V64 := NtoLE(AGeneration);
  Move(V64, Head[12], 8);
  V32 := NtoLE(Crc32Of(@Head[0], 20));
  Move(V32, Head[20], 4);
  try
    ForceDirectories(ExtractFileDir(FFile));
    FStream := TFileStream.Create(FFile, fmCreate or fmShareDenyWrite);
    FStream.WriteBuffer(Head, JNL_HEADER);
    FlushFileBuffers(FStream.Handle);
    FValidEnd := JNL_HEADER;
    FKnown := True;
    Result := True;
  except
    on E: Exception do
    begin
      FLastError := E.Message;
      FreeAndNil(FStream);
    end;
  end;
end;

function TDbJournal.StartAfterSnapshot(AGeneration: QWord): Boolean;
begin
  FHeld := False;
  FFailed := False;
  FLastError := '';
  Result := Reset(AGeneration);
end;

function TDbJournal.OpenForAppend: Boolean;
begin
  Result := FStream <> nil;
  if Result then Exit;
  { no journal of this snapshot yet (or a stale one): start it }
  if not (FKnown and FileExists(FFile)) then Exit(Reset(FGeneration));
  try
    FStream := TFileStream.Create(FFile, fmOpenReadWrite or fmShareDenyWrite);
    { a torn record at the end is cut off: new records must follow a good one }
    if FStream.Size <> FValidEnd then FStream.Size := FValidEnd;
    FStream.Position := FValidEnd;
    Result := True;
  except
    { not reachable now: the good records stay, the next append tries again }
    on E: Exception do
    begin
      FLastError := E.Message;
      FreeAndNil(FStream);
      Result := False;
    end;
  end;
end;

{ a short write names its reason (a full disk); WriteBuffer would only say
  that a write failed }
procedure WriteAll(AStream: TStream; const ABuf; ACount: Integer);
var
  Code: Integer;
begin
  if AStream.Write(ABuf, ACount) <> ACount then
  begin
    Code := GetLastOSError;
    raise EWriteError.Create(OSErrorText(Code));
  end;
end;

function TDbJournal.Append(const APayload: TBytes): Boolean;
var
  Len, Crc: Cardinal;
begin
  Result := False;
  if FHeld or (Length(APayload) = 0) then Exit;
  if not OpenForAppend then
  begin
    FFailed := True;
    Exit;
  end;
  Len := NtoLE(Cardinal(Length(APayload)));
  Crc := NtoLE(Crc32Of(@APayload[0], Length(APayload)));
  try
    FStream.Position := FStream.Size;
    WriteAll(FStream, Len, 4);
    WriteAll(FStream, Crc, 4);
    WriteAll(FStream, APayload[0], Length(APayload));
    if FBatch > 0 then
      FBatchPending := True
    else
      FlushFileBuffers(FStream.Handle);
    FValidEnd := FStream.Size;
    Result := True;
  except
    { the disk is full or gone: the change stays in memory (dirty), and the
      owner is told (Failed); a partial record is cut off at the next append
      (FValidEnd is the last good one) }
    on E: Exception do
    begin
      FFailed := True;
      FLastError := E.Message;
      FreeAndNil(FStream);
    end;
  end;
end;

procedure TDbJournal.BeginBatch;
begin
  Inc(FBatch);
end;

procedure TDbJournal.EndBatch;
begin
  if FBatch > 0 then Dec(FBatch);
  if (FBatch = 0) and FBatchPending then
  begin
    FBatchPending := False;
    if FStream <> nil then
      FlushFileBuffers(FStream.Handle);
  end;
end;

initialization
  MakeCrcTable;

end.
