unit AuRemoteAccess;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteAccess
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Who may use the remote control. A phone or tablet is let in once with the
  six digit code that Preferences shows; it then gets a long random key (kept
  by its browser as a cookie), and the program keeps only the SHA-256 of that
  key - what the settings file holds cannot be used to get in.

  One object for the server's thread and the main thread: every method takes
  the lock, and calls nothing while it holds it. Version changes with every
  change, so a window can look at it from a timer.
  =============================================================================}

interface

uses
  Classes, SysUtils;

const
  REMOTE_CODE_DIGITS = 6;
  REMOTE_MAX_DEVICES = 16;
  REMOTE_NAME_MAX = 40;          // characters of a device's name
  REMOTE_TRIES = 5;              // wrong codes in a row before a pause
  REMOTE_PAUSE_SEC = 30;
  REMOTE_KEY_HEX = 64;           // the key of a device: 32 random bytes as hex
  { wrong codes are counted for the address they come from, so one device
    cannot keep the others from pairing; this many addresses are remembered }
  REMOTE_PEERS_KEPT = 64;
  { ... and all together: this many wrong codes within REMOTE_ALL_WINDOW_SEC
    pause every address (many addresses trying a few codes each) }
  REMOTE_ALL_TRIES = 50;
  REMOTE_ALL_WINDOW_SEC = 600;

type
  TRemoteDevice = record
    Id: string;                  // short, random; names the device in the lists
    Name: string;
    KeyHash: string;             // SHA-256 of the key, hex
    LastUsed: TDateTime;         // 0: never
    Connections: Integer;        // open now (not stored)
  end;
  TRemoteDevices = array of TRemoteDevice;

  TPairResult = (prOk, prWrongCode, prWait, prFull, prFailed);

  { the wrong codes of one address }
  TRemotePeer = record
    Addr: string;
    Fails: Integer;
    BlockedUntil: QWord;         // tick; 0: not blocked
    LastTick: QWord;
  end;

  TRemoteAccess = class
  private
    FLock: TRTLCriticalSection;
    FDevices: TRemoteDevices;
    FCode: string;
    FPeers: array of TRemotePeer;
    FAllFails: Integer;          // wrong codes of all addresses since FAllSince
    FAllSince: QWord;
    FBlockedUntil: QWord;        // every address; tick; 0: not blocked
    FPauseNote: string;          // the address a pause began for, for the log
    FVersion: Integer;
    function IndexOfId(const AId: string): Integer;
    function PeerIndex(const AAddr: string; ATick: QWord): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    { the stored state: the code and one line per device (DevicesText) }
    procedure LoadText(const ACode, ADevices: string);
    function DevicesText: string;
    function Code: string;
    { a new code; the devices that are let in stay }
    procedure NewCode;
    { A device asks to be let in. ATick: the clock in milliseconds (a pause
      is counted with it), ANow: the time for "last used". prOk: AKey is the
      key for the device. prWait: AWaitSec seconds until the next try. }
    function Pair(const ACode, AName: string; ATick: QWord; ANow: TDateTime;
      out AKey: string; out AWaitSec: Integer; const APeer: string = ''): TPairResult;
    { seconds until a code of this address is looked at again (0: now) }
    function WaitSeconds(ATick: QWord; const APeer: string = ''): Integer;
    { the address a pause began for since the last call ('': none; "all" for
      the pause of every address): the main thread writes it into the log }
    function TakePauseNote: string;
    { the id of the device with this key ('': none) }
    function DeviceOfKey(const AKey: string): string;
    function HasDevice(const AId: string): Boolean;
    { a connection of the device opened (+1) or closed (-1) }
    procedure NoteConnection(const AId: string; ADelta: Integer; ANow: TDateTime);
    procedure Remove(const AId: string);
    function Devices: TRemoteDevices;
    function Version: Integer;
  end;

{ a device's name as it is kept: no control characters, trimmed, at most
  REMOTE_NAME_MAX characters, 'Device' when nothing is left }
function CleanDeviceName(const AName: string): string;
{ six random digits ('' when Windows gives no random bytes) }
function MakeRemoteCode: string;
function IsRemoteCode(const S: string): Boolean;

implementation

uses
  AuRemoteProto;

const
  TIME_FORMAT = 'yyyymmddhhnnss';

function CleanDeviceName(const AName: string): string;
var
  I, Chars: Integer;
begin
  Result := '';
  Chars := 0;
  I := 1;
  while (I <= Length(AName)) and (Chars < REMOTE_NAME_MAX) do
  begin
    if (AName[I] < ' ') or (AName[I] = #127) then
    begin
      Inc(I);
      Continue;
    end;
    { a UTF-8 character is kept whole: its first byte, then the bytes that
      continue it }
    Result := Result + AName[I];
    Inc(I);
    while (I <= Length(AName)) and ((Ord(AName[I]) and $C0) = $80) do
    begin
      Result := Result + AName[I];
      Inc(I);
    end;
    Inc(Chars);
  end;
  Result := Trim(Result);
  if Result = '' then Result := 'Device';
end;

function MakeRemoteCode: string;
var
  Bytes: string;
  I: Integer;
  V: QWord;
begin
  Result := '';
  if not RandomBytes(8, Bytes) then Exit;
  V := 0;
  for I := 1 to 8 do V := (V shl 8) or Ord(Bytes[I]);
  V := V mod 1000000;
  Result := Format('%.6d', [Integer(V)]);
end;

function IsRemoteCode(const S: string): Boolean;
var
  I: Integer;
begin
  Result := Length(S) = REMOTE_CODE_DIGITS;
  if Result then
    for I := 1 to Length(S) do
      if not (S[I] in ['0'..'9']) then Exit(False);
end;

function IsHex(const S: string; ALen: Integer): Boolean;
var
  I: Integer;
begin
  Result := Length(S) = ALen;
  if Result then
    for I := 1 to Length(S) do
      if not (S[I] in ['0'..'9', 'a'..'f']) then Exit(False);
end;

{ the same time for every pair of texts of one length, whatever they hold }
function SameText6(const A, B: string): Boolean;
var
  I, Diff: Integer;
begin
  if Length(A) <> Length(B) then Exit(False);
  Diff := 0;
  for I := 1 to Length(A) do Diff := Diff or (Ord(A[I]) xor Ord(B[I]));
  Result := Diff = 0;
end;

function TimeToText(T: TDateTime): string;
begin
  if T <= 0 then Result := '0' else Result := FormatDateTime(TIME_FORMAT, T);
end;

function TextToTime(const S: string): TDateTime;
var
  Y, M, D, H, N, Sec: Integer;
begin
  Result := 0;
  if Length(S) <> Length(TIME_FORMAT) then Exit;
  Y := StrToIntDef(Copy(S, 1, 4), 0);
  M := StrToIntDef(Copy(S, 5, 2), 0);
  D := StrToIntDef(Copy(S, 7, 2), 0);
  H := StrToIntDef(Copy(S, 9, 2), -1);
  N := StrToIntDef(Copy(S, 11, 2), -1);
  Sec := StrToIntDef(Copy(S, 13, 2), -1);
  if not TryEncodeDate(Y, M, D, Result) then Exit(0);
  if (H < 0) or (H > 23) or (N < 0) or (N > 59) or (Sec < 0) or (Sec > 59) then Exit;
  Result := Result + EncodeTime(H, N, Sec, 0);
end;

{ ---- TRemoteAccess ---- }

constructor TRemoteAccess.Create;
begin
  inherited Create;
  InitCriticalSection(FLock);
  FCode := MakeRemoteCode;
end;

destructor TRemoteAccess.Destroy;
begin
  DoneCriticalSection(FLock);
  inherited Destroy;
end;

function TRemoteAccess.IndexOfId(const AId: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(FDevices) do
    if FDevices[I].Id = AId then Exit(I);
  Result := -1;
end;

procedure TRemoteAccess.LoadText(const ACode, ADevices: string);
var
  Lines: TStringList;
  I, N, P1, P2, P3: Integer;
  L: string;
  D: TRemoteDevice;
  NewList: TRemoteDevices;
begin
  { id;hash;last used;name - the name last, it may hold any character }
  NewList := nil;
  Lines := TStringList.Create;
  try
    Lines.Text := ADevices;
    for I := 0 to Lines.Count - 1 do
    begin
      if Length(NewList) >= REMOTE_MAX_DEVICES then Break;
      L := Lines[I];
      P1 := Pos(';', L);
      if P1 = 0 then Continue;
      P2 := Pos(';', L, P1 + 1);
      if P2 = 0 then Continue;
      P3 := Pos(';', L, P2 + 1);
      if P3 = 0 then Continue;
      D.Id := Copy(L, 1, P1 - 1);
      D.KeyHash := Copy(L, P1 + 1, P2 - P1 - 1);
      D.LastUsed := TextToTime(Copy(L, P2 + 1, P3 - P2 - 1));
      D.Name := CleanDeviceName(Copy(L, P3 + 1, MaxInt));
      D.Connections := 0;
      if not IsHex(D.Id, 8) or not IsHex(D.KeyHash, 64) then Continue;
      N := Length(NewList);
      SetLength(NewList, N + 1);
      NewList[N] := D;
    end;
  finally
    Lines.Free;
  end;
  EnterCriticalSection(FLock);
  try
    FDevices := NewList;
    if IsRemoteCode(ACode) then FCode := ACode;
    Inc(FVersion);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.DevicesText: string;
var
  I: Integer;
begin
  Result := '';
  EnterCriticalSection(FLock);
  try
    for I := 0 to High(FDevices) do
      Result := Result + FDevices[I].Id + ';' + FDevices[I].KeyHash + ';'
        + TimeToText(FDevices[I].LastUsed) + ';' + FDevices[I].Name + LineEnding;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.Code: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FCode;
    UniqueString(Result);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRemoteAccess.NewCode;
var
  C: string;
begin
  C := MakeRemoteCode;
  if C = '' then Exit;
  EnterCriticalSection(FLock);
  try
    FCode := C;
    FPeers := nil;
    FAllFails := 0;
    FBlockedUntil := 0;
    Inc(FVersion);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

{ the place of an address in FPeers; a new one takes the place of the one
  heard of longest ago when the list is full. Called with the lock held. }
function TRemoteAccess.PeerIndex(const AAddr: string; ATick: QWord): Integer;
var
  I, Oldest: Integer;
begin
  Oldest := 0;
  for I := 0 to High(FPeers) do
  begin
    if FPeers[I].Addr = AAddr then
    begin
      FPeers[I].LastTick := ATick;
      Exit(I);
    end;
    if FPeers[I].LastTick < FPeers[Oldest].LastTick then Oldest := I;
  end;
  if Length(FPeers) < REMOTE_PEERS_KEPT then
  begin
    SetLength(FPeers, Length(FPeers) + 1);
    Result := High(FPeers);
  end
  else
    Result := Oldest;
  FPeers[Result].Addr := AAddr;
  FPeers[Result].Fails := 0;
  FPeers[Result].BlockedUntil := 0;
  FPeers[Result].LastTick := ATick;
end;

function TRemoteAccess.WaitSeconds(ATick: QWord; const APeer: string): Integer;
var
  I: Integer;
  Till: QWord;
begin
  EnterCriticalSection(FLock);
  try
    Till := FBlockedUntil;
    for I := 0 to High(FPeers) do
      if (FPeers[I].Addr = APeer) and (FPeers[I].BlockedUntil > Till) then Till := FPeers[I].BlockedUntil;
    if (Till <> 0) and (ATick < Till) then
      Result := Integer((Till - ATick + 999) div 1000)
    else
      Result := 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.TakePauseNote: string;
begin
  EnterCriticalSection(FLock);
  try
    Result := FPauseNote;
    UniqueString(Result);
    FPauseNote := '';
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.Pair(const ACode, AName: string; ATick: QWord; ANow: TDateTime;
  out AKey: string; out AWaitSec: Integer; const APeer: string): TPairResult;
var
  KeyBytes, IdBytes, Hash, Name: string;
  D: TRemoteDevice;
  N, P: Integer;
  Till: QWord;
begin
  AKey := '';
  AWaitSec := 0;
  { made before the lock is taken: nothing is called while it is held }
  if not RandomBytes(32, KeyBytes) or not RandomBytes(4, IdBytes) then Exit(prFailed);
  Hash := HexOf(Sha256Bytes(HexOf(KeyBytes)));
  if Length(Hash) <> 64 then Exit(prFailed);
  Name := CleanDeviceName(AName);

  EnterCriticalSection(FLock);
  try
    { during a pause no code of that address is looked at, not even the
      right one: the pause of the address itself, or the one of all }
    P := PeerIndex(APeer, ATick);
    Till := FBlockedUntil;
    if FPeers[P].BlockedUntil > Till then Till := FPeers[P].BlockedUntil;
    if (Till <> 0) and (ATick < Till) then
    begin
      AWaitSec := Integer((Till - ATick + 999) div 1000);
      Exit(prWait);
    end;
    if (FCode = '') or not IsRemoteCode(ACode) or not SameText6(ACode, FCode) then
    begin
      Inc(FPeers[P].Fails);
      if FPeers[P].Fails >= REMOTE_TRIES then
      begin
        FPeers[P].BlockedUntil := ATick + QWord(REMOTE_PAUSE_SEC) * 1000;
        AWaitSec := REMOTE_PAUSE_SEC;
        if FPauseNote = '' then FPauseNote := APeer;
        if FPauseNote = '' then FPauseNote := '?';
      end;
      { the wrong codes of all addresses, within a while }
      if (FAllSince = 0) or (ATick - FAllSince > QWord(REMOTE_ALL_WINDOW_SEC) * 1000) then
      begin
        FAllSince := ATick;
        FAllFails := 0;
      end;
      Inc(FAllFails);
      if FAllFails >= REMOTE_ALL_TRIES then
      begin
        FBlockedUntil := ATick + QWord(REMOTE_PAUSE_SEC) * 1000;
        AWaitSec := REMOTE_PAUSE_SEC;
        FPauseNote := 'all';
      end;
      Exit(prWrongCode);
    end;
    FPeers[P].Fails := 0;
    FPeers[P].BlockedUntil := 0;
    if Length(FDevices) >= REMOTE_MAX_DEVICES then Exit(prFull);
    D.Id := HexOf(IdBytes);
    while IndexOfId(D.Id) >= 0 do D.Id := HexOf(Copy(Sha256Bytes(D.Id), 1, 4));
    D.Name := Name;
    D.KeyHash := Hash;
    D.LastUsed := ANow;
    D.Connections := 0;
    N := Length(FDevices);
    SetLength(FDevices, N + 1);
    FDevices[N] := D;
    Inc(FVersion);
    AKey := HexOf(KeyBytes);
    Result := prOk;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.DeviceOfKey(const AKey: string): string;
var
  Hash: string;
  I: Integer;
begin
  Result := '';
  if not IsHex(AKey, REMOTE_KEY_HEX) then Exit;
  Hash := HexOf(Sha256Bytes(AKey));
  if Length(Hash) <> 64 then Exit;
  EnterCriticalSection(FLock);
  try
    for I := 0 to High(FDevices) do
      if FDevices[I].KeyHash = Hash then
      begin
        Result := FDevices[I].Id;
        UniqueString(Result);
        Break;
      end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.HasDevice(const AId: string): Boolean;
begin
  EnterCriticalSection(FLock);
  try
    Result := IndexOfId(AId) >= 0;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRemoteAccess.NoteConnection(const AId: string; ADelta: Integer; ANow: TDateTime);
var
  I: Integer;
begin
  EnterCriticalSection(FLock);
  try
    I := IndexOfId(AId);
    if I < 0 then Exit;
    Inc(FDevices[I].Connections, ADelta);
    if FDevices[I].Connections < 0 then FDevices[I].Connections := 0;
    FDevices[I].LastUsed := ANow;
    Inc(FVersion);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

procedure TRemoteAccess.Remove(const AId: string);
var
  I, J: Integer;
begin
  EnterCriticalSection(FLock);
  try
    I := IndexOfId(AId);
    if I < 0 then Exit;
    for J := I to High(FDevices) - 1 do FDevices[J] := FDevices[J + 1];
    SetLength(FDevices, Length(FDevices) - 1);
    Inc(FVersion);
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.Devices: TRemoteDevices;
var
  I: Integer;
begin
  Result := nil;
  EnterCriticalSection(FLock);
  try
    SetLength(Result, Length(FDevices));
    for I := 0 to High(FDevices) do
    begin
      Result[I] := FDevices[I];
      UniqueString(Result[I].Id);
      UniqueString(Result[I].Name);
      UniqueString(Result[I].KeyHash);
    end;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

function TRemoteAccess.Version: Integer;
begin
  EnterCriticalSection(FLock);
  try
    Result := FVersion;
  finally
    LeaveCriticalSection(FLock);
  end;
end;

end.
