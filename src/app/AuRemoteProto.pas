unit AuRemoteProto;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteProto
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What the remote control's server reads and writes, without a socket: an
  HTTP request taken from the bytes received, the answers, the frames of a
  WebSocket, and the hashes and random bytes they need (from Windows).

  Everything here comes from the network and is taken for hostile: every
  length has a limit, and a request that breaks a rule is refused as a whole.
  Texts are bytes (UTF-8 where they are text at all); nothing converts them.
  =============================================================================}

interface

uses
  Classes, SysUtils;

const
  HTTP_MAX_HEAD = 8192;        // the request line and the headers
  HTTP_MAX_BODY = 4096;
  HTTP_MAX_HEADERS = 48;
  HTTP_MAX_TARGET = 1024;
  WS_MAX_PAYLOAD = 16384;      // of a frame from a client
  { a text in an answer is cut to this many bytes (between two characters),
    with JSON_TEXT_CUT behind it }
  JSON_TEXT_MAX = 600;
  JSON_TEXT_CUT = #$E2#$80#$A6;

  WS_OP_TEXT = 1;
  WS_OP_CLOSE = 8;
  WS_OP_PING = 9;
  WS_OP_PONG = 10;

type
  THttpParse = (hpNeedMore, hpOk, hpBad, hpTooLarge);

  THttpRequest = record
    Method: string;                 // GET, POST ... (capitals)
    Path: string;                   // without the query
    Query: string;
    Names, Values: array of string; // the headers; names in small letters
    Body: string;
  end;

  TWsParse = (wpNeedMore, wpOk, wpBad, wpTooLarge);

{ Takes one request from the start of ABuf. hpOk: AReq is filled and AUsed
  bytes belong to it. hpNeedMore: wait for more bytes. hpBad / hpTooLarge:
  the connection is to be closed. }
function ParseHttpRequest(const ABuf: string; out AReq: THttpRequest; out AUsed: Integer): THttpParse;
{ the value of a header ('' when it is not there); AName in small letters }
function HttpHeader(const AReq: THttpRequest; const AName: string): string;
{ a complete answer; the connection is closed after it. AExtra: further
  header lines, each ending with CR LF }
function HttpResponse(ACode: Integer; const AType, ABody: string; const AExtra: string = ''): string;
{ a field of a body in the form a=b&c=d, decoded ('' when it is not there) }
function FormValue(const ABody, AName: string): string;
{ a cookie of the Cookie header }
function CookieValue(const AHeader, AName: string): string;
{ a text as a JSON string, quotes included }
function JsonStr(const S: string): string;

{ the answer to the key of a WebSocket request }
function WsAcceptKey(const AKey: string): string;
{ Takes one frame of a client from the start of ABuf: it must be whole (no
  parts), masked, and no longer than WS_MAX_PAYLOAD }
function WsParseFrame(const ABuf: string; out AOp: Integer; out APayload: string; out AUsed: Integer): TWsParse;
{ a frame as the server sends it }
function WsFrame(AOp: Integer; const APayload: string): string;

{ hashes of bytes, as bytes; '' when Windows gives none }
function Sha1Bytes(const S: string): string;
function Sha256Bytes(const S: string): string;
function HexOf(const ABytes: string): string;
function Base64Of(const ABytes: string): string;
{ ACount bytes from the random generator of Windows; False when it gives none }
function RandomBytes(ACount: Integer; out ABytes: string): Boolean;

implementation

uses
  Windows;

const
  CRLF = #13#10;

{ ---- hashes and random bytes ---- }

const
  PROV_RSA_AES = 24;
  CRYPT_VERIFYCONTEXT = $F0000000;
  CALG_SHA1 = $8004;
  CALG_SHA_256 = $800C;
  HP_HASHVAL = 2;

function CryptAcquireContextW(out phProv: PtrUInt; pszContainer, pszProvider: PWideChar;
  dwProvType, dwFlags: DWORD): BOOL; stdcall; external 'advapi32.dll';
function CryptReleaseContext(hProv: PtrUInt; dwFlags: DWORD): BOOL; stdcall; external 'advapi32.dll';
function CryptCreateHash(hProv: PtrUInt; Algid: DWORD; hKey: PtrUInt; dwFlags: DWORD;
  out phHash: PtrUInt): BOOL; stdcall; external 'advapi32.dll';
function CryptHashData(hHash: PtrUInt; pbData: Pointer; dwDataLen, dwFlags: DWORD): BOOL;
  stdcall; external 'advapi32.dll';
function CryptGetHashParam(hHash: PtrUInt; dwParam: DWORD; pbData: Pointer; var pdwDataLen: DWORD;
  dwFlags: DWORD): BOOL; stdcall; external 'advapi32.dll';
function CryptDestroyHash(hHash: PtrUInt): BOOL; stdcall; external 'advapi32.dll';
function CryptGenRandom(hProv: PtrUInt; dwLen: DWORD; pbBuffer: Pointer): BOOL;
  stdcall; external 'advapi32.dll';

function HashBytes(const S: string; AAlg: DWORD; ASize: Integer): string;
var
  Prov, Hash: PtrUInt;
  Len: DWORD;
begin
  Result := '';
  if not CryptAcquireContextW(Prov, nil, nil, PROV_RSA_AES, CRYPT_VERIFYCONTEXT) then Exit;
  try
    if not CryptCreateHash(Prov, AAlg, 0, 0, Hash) then Exit;
    try
      if (S <> '') and not CryptHashData(Hash, @S[1], DWORD(Length(S)), 0) then Exit;
      SetLength(Result, ASize);
      Len := DWORD(ASize);
      if (not CryptGetHashParam(Hash, HP_HASHVAL, @Result[1], Len, 0)) or (Len <> DWORD(ASize)) then
        Result := '';
    finally
      CryptDestroyHash(Hash);
    end;
  finally
    CryptReleaseContext(Prov, 0);
  end;
end;

function Sha1Bytes(const S: string): string;
begin
  Result := HashBytes(S, CALG_SHA1, 20);
end;

function Sha256Bytes(const S: string): string;
begin
  Result := HashBytes(S, CALG_SHA_256, 32);
end;

function RandomBytes(ACount: Integer; out ABytes: string): Boolean;
var
  Prov: PtrUInt;
begin
  Result := False;
  ABytes := '';
  if ACount < 1 then Exit;
  if not CryptAcquireContextW(Prov, nil, nil, PROV_RSA_AES, CRYPT_VERIFYCONTEXT) then Exit;
  try
    SetLength(ABytes, ACount);
    Result := CryptGenRandom(Prov, DWORD(ACount), @ABytes[1]);
    if not Result then ABytes := '';
  finally
    CryptReleaseContext(Prov, 0);
  end;
end;

function HexOf(const ABytes: string): string;
const
  DIGITS: array[0..15] of Char = '0123456789abcdef';
var
  I: Integer;
begin
  SetLength(Result, Length(ABytes) * 2);
  for I := 1 to Length(ABytes) do
  begin
    Result[I * 2 - 1] := DIGITS[Ord(ABytes[I]) shr 4];
    Result[I * 2] := DIGITS[Ord(ABytes[I]) and 15];
  end;
end;

function Base64Of(const ABytes: string): string;
const
  CHARS: array[0..63] of Char = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
var
  I, N, V: Integer;
begin
  Result := '';
  I := 1;
  N := Length(ABytes);
  while I <= N do
  begin
    V := Ord(ABytes[I]) shl 16;
    if I + 1 <= N then V := V or (Ord(ABytes[I + 1]) shl 8);
    if I + 2 <= N then V := V or Ord(ABytes[I + 2]);
    Result := Result + CHARS[(V shr 18) and 63] + CHARS[(V shr 12) and 63];
    if I + 1 <= N then Result := Result + CHARS[(V shr 6) and 63] else Result := Result + '=';
    if I + 2 <= N then Result := Result + CHARS[V and 63] else Result := Result + '=';
    Inc(I, 3);
  end;
end;

{ ---- HTTP ---- }

function IsTokenChar(C: Char): Boolean;
begin
  Result := C in ['A'..'Z', 'a'..'z', '0'..'9', '-', '_', '.', '!', '#', '$', '%', '&', '''', '*', '+', '^', '`', '|', '~'];
end;

function ParseHttpRequest(const ABuf: string; out AReq: THttpRequest; out AUsed: Integer): THttpParse;
var
  HeadEnd, P, LineEnd, I, Colon, N, BodyLen, Q: Integer;
  Line, Target, Name, Value, Version: string;
  FirstLine, HasLength: Boolean;
begin
  AReq.Method := '';
  AReq.Path := '';
  AReq.Query := '';
  AReq.Names := nil;
  AReq.Values := nil;
  AReq.Body := '';
  AUsed := 0;
  HeadEnd := Pos(CRLF + CRLF, ABuf);
  if HeadEnd = 0 then
  begin
    if Length(ABuf) >= HTTP_MAX_HEAD then Exit(hpTooLarge);
    Exit(hpNeedMore);
  end;
  if HeadEnd + 3 > HTTP_MAX_HEAD then Exit(hpTooLarge);

  P := 1;
  FirstLine := True;
  HasLength := False;
  BodyLen := 0;
  N := 0;
  while P <= HeadEnd do
  begin
    LineEnd := P;
    while (LineEnd <= HeadEnd + 1) and not ((ABuf[LineEnd] = #13) and (ABuf[LineEnd + 1] = #10)) do
      Inc(LineEnd);
    Line := Copy(ABuf, P, LineEnd - P);
    P := LineEnd + 2;
    for I := 1 to Length(Line) do
      if (Line[I] < ' ') and (Line[I] <> #9) or (Line[I] = #127) then Exit(hpBad);
    if FirstLine then
    begin
      FirstLine := False;
      { METHOD SP target SP HTTP/1.x }
      I := Pos(' ', Line);
      if (I < 2) or (I > 9) then Exit(hpBad);
      AReq.Method := Copy(Line, 1, I - 1);
      for Q := 1 to Length(AReq.Method) do
        if not (AReq.Method[Q] in ['A'..'Z']) then Exit(hpBad);
      Delete(Line, 1, I);
      I := Pos(' ', Line);
      if I < 2 then Exit(hpBad);
      Target := Copy(Line, 1, I - 1);
      Version := Copy(Line, I + 1, MaxInt);
      if (Version <> 'HTTP/1.1') and (Version <> 'HTTP/1.0') then Exit(hpBad);
      if (Target[1] <> '/') or (Length(Target) > HTTP_MAX_TARGET) then Exit(hpBad);
      for Q := 1 to Length(Target) do
        if (Target[Q] <= ' ') or (Target[Q] >= #127) then Exit(hpBad);
      Q := Pos('?', Target);
      if Q > 0 then
      begin
        AReq.Path := Copy(Target, 1, Q - 1);
        AReq.Query := Copy(Target, Q + 1, MaxInt);
      end
      else
        AReq.Path := Target;
      Continue;
    end;
    { Name: value. A line that continues the one before is not accepted. }
    Colon := Pos(':', Line);
    if Colon < 2 then Exit(hpBad);
    Name := Copy(Line, 1, Colon - 1);
    for I := 1 to Length(Name) do
      if not IsTokenChar(Name[I]) then Exit(hpBad);
    Name := LowerCase(Name);
    Value := Trim(Copy(Line, Colon + 1, MaxInt));
    if N >= HTTP_MAX_HEADERS then Exit(hpBad);
    SetLength(AReq.Names, N + 1);
    SetLength(AReq.Values, N + 1);
    AReq.Names[N] := Name;
    AReq.Values[N] := Value;
    Inc(N);
    if Name = 'transfer-encoding' then Exit(hpBad);
    if Name = 'content-length' then
    begin
      { one length, digits only }
      if HasLength or (Value = '') or (Length(Value) > 6) then Exit(hpBad);
      for I := 1 to Length(Value) do
        if not (Value[I] in ['0'..'9']) then Exit(hpBad);
      HasLength := True;
      BodyLen := StrToInt(Value);
      if BodyLen > HTTP_MAX_BODY then Exit(hpTooLarge);
    end;
  end;
  if FirstLine then Exit(hpBad);
  if Length(ABuf) < HeadEnd + 3 + BodyLen then Exit(hpNeedMore);
  AReq.Body := Copy(ABuf, HeadEnd + 4, BodyLen);
  AUsed := HeadEnd + 3 + BodyLen;
  Result := hpOk;
end;

function HttpHeader(const AReq: THttpRequest; const AName: string): string;
var
  I: Integer;
begin
  for I := 0 to High(AReq.Names) do
    if AReq.Names[I] = AName then Exit(AReq.Values[I]);
  Result := '';
end;

function HttpResponse(ACode: Integer; const AType, ABody: string; const AExtra: string): string;
var
  Reason: string;
begin
  case ACode of
    101: Reason := 'Switching Protocols';
    200: Reason := 'OK';
    400: Reason := 'Bad Request';
    401: Reason := 'Unauthorized';
    403: Reason := 'Forbidden';
    404: Reason := 'Not Found';
    405: Reason := 'Method Not Allowed';
    409: Reason := 'Conflict';
    413: Reason := 'Payload Too Large';
    429: Reason := 'Too Many Requests';
    503: Reason := 'Service Unavailable';
  else
    Reason := 'Error';
  end;
  Result := 'HTTP/1.1 ' + IntToStr(ACode) + ' ' + Reason + CRLF;
  if ACode = 101 then
  begin
    { the connection stays open: only the lines of the upgrade }
    Result := Result + AExtra + CRLF;
    Exit;
  end;
  Result := Result
    + 'Content-Type: ' + AType + CRLF
    + 'Content-Length: ' + IntToStr(Length(ABody)) + CRLF
    + 'Connection: close' + CRLF;
  { nothing is kept by the browser, unless the answer says how long itself }
  if Pos('Cache-Control:', AExtra) = 0 then Result := Result + 'Cache-Control: no-store' + CRLF;
  Result := Result
    + 'X-Content-Type-Options: nosniff' + CRLF
    + 'X-Frame-Options: DENY' + CRLF
    + 'Referrer-Policy: no-referrer' + CRLF
    { the page brings its own style and script and talks to this server only }
    + 'Content-Security-Policy: default-src ''none''; script-src ''unsafe-inline''; '
    + 'style-src ''unsafe-inline''; img-src ''self'' data:; connect-src ''self''; '
    + 'base-uri ''none''; form-action ''none''' + CRLF
    + AExtra + CRLF + ABody;
end;

function HexDigit(C: Char): Integer;
begin
  case C of
    '0'..'9': Result := Ord(C) - Ord('0');
    'a'..'f': Result := Ord(C) - Ord('a') + 10;
    'A'..'F': Result := Ord(C) - Ord('A') + 10;
  else
    Result := -1;
  end;
end;

function FormDecode(const S: string): string;
var
  I, A, B: Integer;
begin
  Result := '';
  I := 1;
  while I <= Length(S) do
  begin
    if S[I] = '+' then Result := Result + ' '
    else if (S[I] = '%') and (I + 2 <= Length(S)) then
    begin
      A := HexDigit(S[I + 1]);
      B := HexDigit(S[I + 2]);
      if (A >= 0) and (B >= 0) then
      begin
        Result := Result + Chr(A * 16 + B);
        Inc(I, 2);
      end
      else
        Result := Result + '%';
    end
    else
      Result := Result + S[I];
    Inc(I);
  end;
end;

function FormValue(const ABody, AName: string): string;
var
  P, E, Q: Integer;
  Part: string;
begin
  Result := '';
  P := 1;
  while P <= Length(ABody) do
  begin
    E := P;
    while (E <= Length(ABody)) and (ABody[E] <> '&') do Inc(E);
    Part := Copy(ABody, P, E - P);
    Q := Pos('=', Part);
    if (Q > 0) and (Copy(Part, 1, Q - 1) = AName) then
      Exit(FormDecode(Copy(Part, Q + 1, MaxInt)));
    P := E + 1;
  end;
end;

function CookieValue(const AHeader, AName: string): string;
var
  P, E, Q: Integer;
  Part: string;
begin
  Result := '';
  P := 1;
  while P <= Length(AHeader) do
  begin
    E := P;
    while (E <= Length(AHeader)) and (AHeader[E] <> ';') do Inc(E);
    Part := Trim(Copy(AHeader, P, E - P));
    Q := Pos('=', Part);
    if (Q > 0) and (Copy(Part, 1, Q - 1) = AName) then
      Exit(Copy(Part, Q + 1, MaxInt));
    P := E + 1;
  end;
end;

{ how many bytes the UTF-8 character at S[I] has; 0 when the bytes there are
  no well-formed character (a byte that begins none, one cut off, a form that
  is longer than it need be, half of a surrogate pair, past the last one) }
function Utf8CharLen(const S: string; I: Integer): Integer;
var
  B, B2: Byte;
  N, K: Integer;
begin
  Result := 0;
  B := Ord(S[I]);
  if B < $80 then Exit(1);
  if (B >= $C2) and (B <= $DF) then N := 2
  else if (B >= $E0) and (B <= $EF) then N := 3
  else if (B >= $F0) and (B <= $F4) then N := 4
  else Exit;
  if I + N - 1 > Length(S) then Exit;
  for K := 1 to N - 1 do
    if (Ord(S[I + K]) and $C0) <> $80 then Exit;
  B2 := Ord(S[I + 1]);
  if (B = $E0) and (B2 < $A0) then Exit;
  if (B = $ED) and (B2 > $9F) then Exit;
  if (B = $F0) and (B2 < $90) then Exit;
  if (B = $F4) and (B2 > $8F) then Exit;
  Result := N;
end;

function JsonStr(const S: string): string;
const
  NO_CHARACTER = #$EF#$BF#$BD;     // U+FFFD stands for bytes that are no text
var
  I, N, Taken: Integer;
begin
  Result := '"';
  I := 1;
  Taken := 0;
  while I <= Length(S) do
  begin
    { a browser closes a connection that brings a text that is not UTF-8,
      and a text without end would fill the connection's buffer }
    if Taken >= JSON_TEXT_MAX then
    begin
      Result := Result + JSON_TEXT_CUT;
      Break;
    end;
    N := Utf8CharLen(S, I);
    if N = 0 then
    begin
      Result := Result + NO_CHARACTER;
      Inc(I);
      Inc(Taken, 3);
      Continue;
    end;
    if N > 1 then Result := Result + Copy(S, I, N)
    else
      case S[I] of
        '"': Result := Result + '\"';
        '\': Result := Result + '\\';
        { a text never ends a script block or starts a tag }
        '<': Result := Result + '\u003c';
        '>': Result := Result + '\u003e';
        '&': Result := Result + '\u0026';
        #0..#31, #127: Result := Result + '\u00' + LowerCase(IntToHex(Ord(S[I]), 2));
      else
        Result := Result + S[I];
      end;
    Inc(I, N);
    Inc(Taken, N);
  end;
  Result := Result + '"';
end;

{ ---- WebSocket ---- }

function WsAcceptKey(const AKey: string): string;
begin
  Result := Base64Of(Sha1Bytes(AKey + '258EAFA5-E914-47DA-95CA-C5AB0DC85B11'));
end;

function WsParseFrame(const ABuf: string; out AOp: Integer; out APayload: string; out AUsed: Integer): TWsParse;
var
  B0, B1, Len, Head, I: Integer;
  Mask: array[0..3] of Byte;
begin
  AOp := 0;
  APayload := '';
  AUsed := 0;
  if Length(ABuf) < 2 then Exit(wpNeedMore);
  B0 := Ord(ABuf[1]);
  B1 := Ord(ABuf[2]);
  { a whole message in one frame, no extension bits, masked as every frame
    of a client must be }
  if (B0 and $80) = 0 then Exit(wpBad);
  if (B0 and $70) <> 0 then Exit(wpBad);
  if (B1 and $80) = 0 then Exit(wpBad);
  AOp := B0 and $0F;
  if not (AOp in [WS_OP_TEXT, WS_OP_CLOSE, WS_OP_PING, WS_OP_PONG]) then Exit(wpBad);
  Len := B1 and $7F;
  Head := 2;
  if Len = 126 then
  begin
    if AOp >= 8 then Exit(wpBad);          // a control frame is short
    if Length(ABuf) < 4 then Exit(wpNeedMore);
    Len := (Ord(ABuf[3]) shl 8) or Ord(ABuf[4]);
    Head := 4;
  end
  else if Len = 127 then
    Exit(wpTooLarge);
  if Len > WS_MAX_PAYLOAD then Exit(wpTooLarge);
  if Length(ABuf) < Head + 4 + Len then Exit(wpNeedMore);
  for I := 0 to 3 do Mask[I] := Ord(ABuf[Head + 1 + I]);
  SetLength(APayload, Len);
  for I := 1 to Len do
    APayload[I] := Chr(Ord(ABuf[Head + 4 + I]) xor Mask[(I - 1) and 3]);
  AUsed := Head + 4 + Len;
  Result := wpOk;
end;

function WsFrame(AOp: Integer; const APayload: string): string;
var
  Len: Integer;
begin
  Len := Length(APayload);
  Result := Chr($80 or (AOp and $0F));
  if Len < 126 then
    Result := Result + Chr(Len)
  else if Len < 65536 then
    Result := Result + Chr(126) + Chr(Len shr 8) + Chr(Len and $FF)
  else
    Result := Result + Chr(127) + #0#0#0#0 + Chr((Len shr 24) and $FF) + Chr((Len shr 16) and $FF)
      + Chr((Len shr 8) and $FF) + Chr(Len and $FF);
  Result := Result + APayload;
end;

end.
