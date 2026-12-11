unit AuRemoteServer;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteServer
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The remote control's server: it hands the remote's page (built into the
  program) to browsers on the home network and keeps a WebSocket open to each
  device that was let in.

  TRemoteSite answers a request without a socket (the tests use it that way).
  TRemoteServer is the thread with the sockets: one loop over all connections,
  none of them ever waited for. It accepts only addresses of a private
  network, a request must name this PC as its host, and a device must have
  been let in with the code (AuRemoteAccess) before anything but the page and
  the pairing answers.

  The thread calls nothing of the main thread. What it changes it changes in
  TRemoteAccess, which has its own lock.
  =============================================================================}

interface

uses
  Classes, SysUtils, AuRemoteProto, AuRemoteAccess, AuRemoteLink;

const
  REMOTE_DEFAULT_PORT = 8080;
  REMOTE_MIN_PORT = 1024;
  REMOTE_MAX_PORT = 65535;
  REMOTE_COOKIE = 'aulumic_key';
  REMOTE_MAX_CONNECTIONS = 32;
  { the close code a device gets whose access was taken away }
  WS_CLOSE_REMOVED = 4001;

type
  TRemoteState = (rsOff, rsStarting, rsRunning, rsPortInUse, rsFailed);

  { what a request gets back }
  TSiteAnswer = record
    Data: string;        // the bytes to send
    Upgrade: Boolean;    // the connection is a WebSocket from now on
    DeviceId: string;    // ... of this device
  end;

  TRemoteSite = class
  private
    FAccess: TRemoteAccess;
    FPage: string;
    FPcName: string;
    FLink: TRemoteLink;
    function Json(ACode: Integer; const ABody: string; const AExtra: string = ''): string;
  public
    { the program that answers, for a let-in device: its version and when it
      was built ('' = not said). Set before the first request. }
    AppVersion: string;
    AppBuilt: string;
    { a short mark of the page served: a page that hears another mark than at
      its first greeting was loaded from an earlier program and loads itself
      anew; '' when there is no page or no hash }
    PageMark: string;
    { ALink: the way to the player (nil: a site that only lets devices in) }
    constructor Create(AAccess: TRemoteAccess; const APage, APcName: string; ALink: TRemoteLink = nil);
    { ATick / ANow: the clock (the tests set it); APeer: the address the
      request came from (wrong codes are counted for it) }
    function Handle(const AReq: THttpRequest; ATick: QWord; ANow: TDateTime; const APeer: string = ''): TSiteAnswer;
    { the first message on a new WebSocket }
    function HelloMessage: string;
    { the player's state as a device gets it ('' when there is none yet),
      and the number that changes with it }
    function StateMessage(out AVersion: Integer): string;
    function StateVersion: Integer;
    { a text a let-in device sent over its WebSocket: a command goes on to
      the player, a question with the connection it came on (AConn) for the
      answer; False for anything else }
    function HandleMessage(const AText: string; AConn: Integer = 0): Boolean;
    { the answers the player gave since the last call }
    function TakeReplies: TRemoteReplies;
  end;

  TRemoteServer = class(TThread)
  private
    FPort: Word;
    FAccess: TRemoteAccess;
    FSite: TRemoteSite;
    FState: TRemoteState;
    FError: string;
    FDevices: Integer;
  protected
    procedure Execute; override;
  public
    constructor Create(APort: Word; AAccess: TRemoteAccess; const APage, APcName: string;
      ALink: TRemoteLink = nil);
    { how many devices have their connection open }
    function DeviceCount: Integer;
    destructor Destroy; override;
    { read from the main thread while the server runs }
    function State: TRemoteState;
    function ErrorText: string;
    property Port: Word read FPort;
  end;

{ an address of a private network, of this PC itself, or one a network gives
  itself without a router: the only ones the server talks to }
function IsPrivateIPv4(const AAddr: string): Boolean;
{ the Host header names this PC: an address as above, its name or localhost }
function HostAllowed(const AHost, APcName: string): Boolean;
{ the request comes from the server's own page (or says nothing about it) }
function OriginAllowed(const AReq: THttpRequest): Boolean;

{ this PC's address in the home network ('' when it has none) and its name }
function LocalLanAddress: string;
function ThisPcName: string;

var
  { what a let-in device is told about the program (see TRemoteSite): set
    once, on the main thread, before the server is first started }
  RemoteAppVersion: string = '';
  RemoteAppBuilt: string = '';

{ the address a device types or scans: http://<address>:<port>/ }
function RemoteAddressText(APort: Integer): string;
{ the remote's page as the program holds it ('' when it is not built in) }
function RemotePageBytes: string;

{ ---- the remote as the main thread uses it ---- }

{ who is let in; made at the first call }
function RemoteAccess: TRemoteAccess;
{ commands in, state and cover out; made at the first call }
function RemoteLink: TRemoteLink;
{ devices with an open connection (0 without a server) }
function RemoteDeviceCount: Integer;
{ Starts the server, stops it or moves it to another port, as the settings
  say. Stopping waits for the server's thread (a fraction of a second). }
procedure RemoteApply(AEnabled: Boolean; APort: Integer);
function RemoteState: TRemoteState;
{ why it does not run (rsPortInUse, rsFailed) }
function RemoteError: string;
{ the port of the server that is there (0: none) }
function RemoteServerPort: Integer;
procedure RemoteShutdown;

implementation

uses
  Windows, WinSock2, AuRemoteLists;

const
  CRLF = #13#10;
  JSON_TYPE = 'application/json; charset=utf-8';
  HTML_TYPE = 'text/html; charset=utf-8';
  TEXT_TYPE = 'text/plain; charset=utf-8';
  HTTP_IDLE_MS = 10000;        // a request must be complete by then
  { ... and a connection that is no WebSocket is over this long after it
    began, whatever it sends meanwhile (a byte now and then would keep it) }
  HTTP_TOTAL_MS = 20000;
  { connections of one address that are no WebSocket (a browser opens a few
    at once for the page, the cover and the albums' pictures) }
  HTTP_PER_ADDRESS = 8;
  WS_PING_MS = 20000;
  WS_SILENT_MS = 60000;        // no answer for this long: the connection is gone
  MAX_OUT_BYTES = 1024 * 1024; // waiting to be sent to one connection
  { the longest a new state waits before it goes out to the devices }
  LOOP_WAIT_MS = 50;
  JPEG_TYPE = 'image/jpeg';
  { (less than MAX_OUT_BYTES: a picture must fit a connection's buffer) }
  THUMB_MAX_BYTES = 900 * 1024;

{ a small cover picture of the thumbnail folder ('' when it is not there, is
  no JPEG file or is too large) }
function ReadThumbFile(const AFile: string): string;
var
  F: TFileStream;
begin
  Result := '';
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
    try
      if (F.Size < 4) or (F.Size > THUMB_MAX_BYTES) then Exit;
      SetLength(Result, F.Size);
      F.ReadBuffer(Result[1], F.Size);
    finally
      F.Free;
    end;
  except
    Result := '';
  end;
  if (Length(Result) < 4) or (Result[1] <> #$FF) or (Result[2] <> #$D8) then Result := '';
end;

{ ---- addresses ---- }

function ParseIPv4(const S: string; out A, B, C, D: Integer): Boolean;
var
  Parts: array[0..3] of Integer;
  I, N, V, Digits: Integer;
begin
  Result := False;
  A := 0; B := 0; C := 0; D := 0;
  N := 0;
  V := 0;
  Digits := 0;
  for I := 1 to Length(S) do
    if S[I] in ['0'..'9'] then
    begin
      V := V * 10 + Ord(S[I]) - Ord('0');
      Inc(Digits);
      if (Digits > 3) or (V > 255) then Exit;
    end
    else if S[I] = '.' then
    begin
      if (Digits = 0) or (N >= 3) then Exit;
      Parts[N] := V;
      Inc(N);
      V := 0;
      Digits := 0;
    end
    else
      Exit;
  if (N <> 3) or (Digits = 0) then Exit;
  Parts[3] := V;
  A := Parts[0]; B := Parts[1]; C := Parts[2]; D := Parts[3];
  Result := True;
end;

function IsPrivateIPv4(const AAddr: string): Boolean;
var
  A, B, C, D: Integer;
begin
  Result := False;
  if not ParseIPv4(AAddr, A, B, C, D) then Exit;
  Result := (A = 10) or (A = 127)
    or ((A = 172) and (B >= 16) and (B <= 31))
    or ((A = 192) and (B = 168))
    or ((A = 169) and (B = 254));
end;

function HostAllowed(const AHost, APcName: string): Boolean;
var
  H: string;
  P, I: Integer;
begin
  H := LowerCase(Trim(AHost));
  { without the port }
  P := Pos(':', H);
  if P > 0 then
  begin
    for I := P + 1 to Length(H) do
      if not (H[I] in ['0'..'9']) then Exit(False);
    H := Copy(H, 1, P - 1);
  end;
  if H = '' then Exit(False);
  Result := (H = 'localhost') or IsPrivateIPv4(H)
    or ((APcName <> '') and (H = LowerCase(APcName)));
end;

function OriginAllowed(const AReq: THttpRequest): Boolean;
var
  Origin: string;
begin
  Origin := HttpHeader(AReq, 'origin');
  { a browser names the page a request comes from; a request of another
    site's page is not this server's }
  Result := (Origin = '') or (LowerCase(Origin) = 'http://' + LowerCase(HttpHeader(AReq, 'host')));
end;

function ThisPcName: string;
var
  Buf: array[0..255] of WideChar;
  Len: DWORD;
begin
  Len := Length(Buf);
  if GetComputerNameW(@Buf[0], Len) then Result := UTF8Encode(WideString(PWideChar(@Buf[0])))
  else Result := '';
end;

var
  WinsockStarted: Boolean = False;

function StartWinsock: Boolean;
var
  Data: TWSAData;
begin
  if not WinsockStarted then
    WinsockStarted := WSAStartup($0202, Data) = 0;
  Result := WinsockStarted;
end;

function AddrText(const AAddr: TInAddr): string;
var
  V: Cardinal;
begin
  { the address is kept in the order of the network: its first byte first }
  V := Cardinal(AAddr.S_addr);
  Result := Format('%d.%d.%d.%d', [V and $FF, (V shr 8) and $FF, (V shr 16) and $FF, (V shr 24) and $FF]);
end;

function LocalLanAddress: string;
var
  S: TSocket;
  Addr, Own: TSockAddrIn;
  Len: Integer;
  Name: array[0..255] of AnsiChar;
  Host: PHostEnt;
  P: PPAnsiChar;
  A: TInAddr;
  T: string;
begin
  Result := '';
  if not StartWinsock then Exit;
  { the address Windows would send from: a UDP socket is pointed at an
    address outside (nothing is sent) and asked for its own end }
  S := socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if S <> INVALID_SOCKET then
  begin
    FillChar(Addr, SizeOf(Addr), 0);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(9);
    Addr.sin_addr.S_addr := LongInt($010200C0);   // 192.0.2.1, an address for examples
    if connect(S, PSockAddr(@Addr)^, SizeOf(Addr)) = 0 then
    begin
      Len := SizeOf(Own);
      FillChar(Own, SizeOf(Own), 0);
      if getsockname(S, PSockAddr(@Own)^, Len) = 0 then
      begin
        T := AddrText(Own.sin_addr);
        if IsPrivateIPv4(T) and (Copy(T, 1, 4) <> '127.') then Result := T;
      end;
    end;
    closesocket(S);
  end;
  if Result <> '' then Exit;
  { no way out: the first private address the PC has }
  if gethostname(@Name[0], SizeOf(Name)) <> 0 then Exit;
  Host := gethostbyname(@Name[0]);
  if (Host = nil) or (Host^.h_addrtype <> AF_INET) or (Host^.h_addr_list = nil) then Exit;
  P := PPAnsiChar(Host^.h_addr_list);
  while P^ <> nil do
  begin
    Move(P^^, A, SizeOf(A));
    T := AddrText(A);
    if IsPrivateIPv4(T) and (Copy(T, 1, 4) <> '127.') then Exit(T);
    Inc(P);
  end;
end;

function RemoteAddressText(APort: Integer): string;
var
  A: string;
begin
  A := LocalLanAddress;
  if A = '' then Exit('');
  Result := 'http://' + A + ':' + IntToStr(APort) + '/';
end;

function RemotePageBytes: string;
var
  Res: TResourceStream;
begin
  Result := '';
  if FindResource(HInstance, 'AULUMICNSREMOTE', RT_RCDATA) = 0 then Exit;
  Res := TResourceStream.Create(HInstance, 'AULUMICNSREMOTE', RT_RCDATA);
  try
    SetLength(Result, Res.Size);
    if Res.Size > 0 then Res.ReadBuffer(Result[1], Res.Size);
  finally
    Res.Free;
  end;
end;

{ ---- TRemoteSite ---- }

constructor TRemoteSite.Create(AAccess: TRemoteAccess; const APage, APcName: string; ALink: TRemoteLink);
begin
  inherited Create;
  FAccess := AAccess;
  FPage := APage;
  if APage <> '' then PageMark := Copy(HexOf(Sha256Bytes(APage)), 1, 12);
  FPcName := APcName;
  FLink := ALink;
end;

function TRemoteSite.StateMessage(out AVersion: Integer): string;
begin
  AVersion := 0;
  if FLink = nil then Result := '' else Result := FLink.State(AVersion);
end;

function TRemoteSite.StateVersion: Integer;
begin
  if FLink = nil then Result := 0 else Result := FLink.StateVersion;
end;

function TRemoteSite.HandleMessage(const AText: string; AConn: Integer): Boolean;
var
  Cmd: TRemoteCommand;
begin
  Result := (FLink <> nil) and ParseRemoteCommand(AText, Cmd);
  { a question without a connection to answer on is no question }
  if Result and (Cmd.Kind in [rcQueueRows, rcQueueGroups, rcLists, rcListRows, rcLibOpen, rcLibRows, rcLibUp,
    rcLibFind, rcLibGroups, rcListGroups, rcQueueFind, rcListFind, rcLibGo])
    and (AConn <= 0) then Result := False;
  if not Result then Exit;
  Cmd.Conn := AConn;
  { a full queue drops the command: the player is busy, and the device sees
    from the state that nothing changed (a list asks again) }
  FLink.Push(Cmd);
end;

function TRemoteSite.TakeReplies: TRemoteReplies;
begin
  if FLink = nil then Result := nil else Result := FLink.TakeReplies;
end;

function TRemoteSite.Json(ACode: Integer; const ABody: string; const AExtra: string): string;
begin
  Result := HttpResponse(ACode, JSON_TYPE, ABody, AExtra);
end;

function TRemoteSite.HelloMessage: string;
begin
  Result := '{"t":"hello","pc":' + JsonStr(FPcName);
  if AppVersion <> '' then Result := Result + ',"ver":' + JsonStr(AppVersion);
  if AppBuilt <> '' then Result := Result + ',"built":' + JsonStr(AppBuilt);
  if PageMark <> '' then Result := Result + ',"page":' + JsonStr(PageMark);
  Result := Result + '}';
end;

function TRemoteSite.Handle(const AReq: THttpRequest; ATick: QWord; ANow: TDateTime; const APeer: string): TSiteAnswer;
var
  Device, Key, WsKey, Cover, ThumbName, ThumbDir: string;
  Wait: Integer;
begin
  Result.Data := '';
  Result.Upgrade := False;
  Result.DeviceId := '';
  { a request that does not name this PC was sent here by a page of another
    site that gave its own name this PC's address }
  if not HostAllowed(HttpHeader(AReq, 'host'), FPcName) then
  begin
    Result.Data := HttpResponse(403, TEXT_TYPE, 'Not this address.');
    Exit;
  end;
  Device := FAccess.DeviceOfKey(CookieValue(HttpHeader(AReq, 'cookie'), REMOTE_COOKIE));

  if (AReq.Path = '/') or (AReq.Path = '/index.html') then
  begin
    if AReq.Method <> 'GET' then Result.Data := HttpResponse(405, TEXT_TYPE, 'Not allowed.')
    else if FPage = '' then Result.Data := HttpResponse(503, TEXT_TYPE, 'The page is not there.')
    else Result.Data := HttpResponse(200, HTML_TYPE, FPage);
  end
  else if AReq.Path = '/api/hello' then
  begin
    if AReq.Method <> 'GET' then Result.Data := HttpResponse(405, TEXT_TYPE, 'Not allowed.')
    else if Device <> '' then
      Result.Data := Json(200, '{"paired":true,"pc":' + JsonStr(FPcName) + '}')
    else
      { a device that is not let in learns nothing about this PC }
      Result.Data := Json(200, '{"paired":false,"wait":' + IntToStr(FAccess.WaitSeconds(ATick, APeer)) + '}');
  end
  else if AReq.Path = '/api/pair' then
  begin
    if AReq.Method <> 'POST' then Result.Data := HttpResponse(405, TEXT_TYPE, 'Not allowed.')
    else if not OriginAllowed(AReq) then Result.Data := HttpResponse(403, TEXT_TYPE, 'Not from this page.')
    else
    begin
      Key := '';
      case FAccess.Pair(FormValue(AReq.Body, 'code'), FormValue(AReq.Body, 'name'), ATick, ANow, Key, Wait, APeer) of
        prOk:
          Result.Data := Json(200, '{"ok":true,"pc":' + JsonStr(FPcName) + '}',
            { ten years; not readable by the page's script, never sent to
              another site }
            'Set-Cookie: ' + REMOTE_COOKIE + '=' + Key
            + '; Path=/; Max-Age=315360000; HttpOnly; SameSite=Strict' + CRLF);
        prWrongCode:
          Result.Data := Json(403, '{"ok":false,"wait":' + IntToStr(Wait) + '}');
        prWait:
          Result.Data := Json(429, '{"ok":false,"wait":' + IntToStr(Wait) + '}');
        prFull:
          Result.Data := Json(409, '{"ok":false,"full":true}');
      else
        Result.Data := Json(503, '{"ok":false}');
      end;
    end;
  end
  else if AReq.Path = '/cover' then
  begin
    { the cover of the playing track, for a device that was let in only }
    if AReq.Method <> 'GET' then Result.Data := HttpResponse(405, TEXT_TYPE, 'Not allowed.')
    else if Device = '' then Result.Data := HttpResponse(401, TEXT_TYPE, 'Not connected.')
    else
    begin
      if FLink = nil then Cover := '' else Cover := FLink.Cover;
      if Cover = '' then Result.Data := HttpResponse(404, TEXT_TYPE, 'No cover.')
      else Result.Data := HttpResponse(200, JPEG_TYPE, Cover);
    end;
  end
  else if AReq.Path = '/thumb' then
  begin
    { the small cover picture of an album, by the name the program gives it
      in its thumbnail folder: nothing else of that folder, and no other
      folder, can be asked for }
    if AReq.Method <> 'GET' then Result.Data := HttpResponse(405, TEXT_TYPE, 'Not allowed.')
    else if Device = '' then Result.Data := HttpResponse(401, TEXT_TYPE, 'Not connected.')
    else
    begin
      ThumbName := FormValue(AReq.Query, 'h');
      if FLink = nil then ThumbDir := '' else ThumbDir := FLink.ThumbDir;
      Cover := '';
      if (ThumbDir <> '') and RemoteThumbNameOk(ThumbName) then Cover := ReadThumbFile(ThumbDir + ThumbName + '.jpg');
      if Cover = '' then Result.Data := HttpResponse(404, TEXT_TYPE, 'No cover.')
      else Result.Data := HttpResponse(200, JPEG_TYPE, Cover, 'Cache-Control: private, max-age=3600' + CRLF);
    end;
  end
  else if AReq.Path = '/ws' then
  begin
    WsKey := HttpHeader(AReq, 'sec-websocket-key');
    if AReq.Method <> 'GET' then Result.Data := HttpResponse(405, TEXT_TYPE, 'Not allowed.')
    else if Device = '' then Result.Data := HttpResponse(401, TEXT_TYPE, 'Not connected.')
    else if not OriginAllowed(AReq) then Result.Data := HttpResponse(403, TEXT_TYPE, 'Not from this page.')
    else if (LowerCase(HttpHeader(AReq, 'upgrade')) <> 'websocket')
      or (HttpHeader(AReq, 'sec-websocket-version') <> '13')
      or (Length(WsKey) < 16) or (Length(WsKey) > 64) then
      Result.Data := HttpResponse(400, TEXT_TYPE, 'Not a WebSocket request.')
    else
    begin
      Result.Data := HttpResponse(101, '', '',
        'Upgrade: websocket' + CRLF + 'Connection: Upgrade' + CRLF
        + 'Sec-WebSocket-Accept: ' + WsAcceptKey(WsKey) + CRLF);
      Result.Upgrade := True;
      Result.DeviceId := Device;
    end;
  end
  else
    Result.Data := HttpResponse(404, TEXT_TYPE, 'Not found.');
end;

{ ---- TRemoteServer ---- }

type
  TConn = record
    Id: Integer;            // the number answers are given for (never reused)
    Sock: TSocket;
    Addr: string;           // where it comes from
    Born: QWord;            // tick of the accept
    InBuf, OutBuf: string;
    IsWs: Boolean;
    DeviceId: string;
    LastHeard: QWord;       // tick of the last bytes received
    LastPing: QWord;
    CloseWhenSent: Boolean;
    Dead: Boolean;
  end;

constructor TRemoteServer.Create(APort: Word; AAccess: TRemoteAccess; const APage, APcName: string;
  ALink: TRemoteLink);
begin
  FPort := APort;
  FAccess := AAccess;
  FSite := TRemoteSite.Create(AAccess, APage, APcName, ALink);
  FSite.AppVersion := RemoteAppVersion;
  FSite.AppBuilt := RemoteAppBuilt;
  FState := rsStarting;
  FreeOnTerminate := False;
  inherited Create(False);
end;

destructor TRemoteServer.Destroy;
begin
  inherited Destroy;
  FSite.Free;
end;

function TRemoteServer.State: TRemoteState;
begin
  { one value of the size of a register: read as it is }
  Result := FState;
end;

function TRemoteServer.DeviceCount: Integer;
begin
  Result := FDevices;
end;

function TRemoteServer.ErrorText: string;
begin
  if FState in [rsPortInUse, rsFailed] then Result := FError else Result := '';
end;

procedure TRemoteServer.Execute;
var
  Listener: TSocket;
  Conns: array of TConn;
  Addr: TSockAddrIn;
  Mode: Cardinal;
  One, Len, I, N, Got, Sent, Used, Op: Integer;
  ReadSet, WriteSet: TFDSet;
  Wait: TTimeVal;
  Buf: array[0..4095] of Byte;
  Chunk, Payload: string;
  Tick: QWord;
  Req: THttpRequest;
  Answer: TSiteAnswer;
  S: TSocket;
  SeenVersion, Ver, SeenState, StateVer, NextId, J: Integer;
  StateText: string;
  Replies: TRemoteReplies;

  procedure Fail(AState: TRemoteState; const AText: string);
  begin
    FError := AText;
    FState := AState;
  end;

  procedure Queue(var C: TConn; const AData: string);
  begin
    if C.Dead then Exit;
    if Length(C.OutBuf) + Length(AData) > MAX_OUT_BYTES then C.Dead := True
    else C.OutBuf := C.OutBuf + AData;
  end;

  procedure Drop(var C: TConn);
  begin
    if C.Sock <> INVALID_SOCKET then closesocket(C.Sock);
    C.Sock := INVALID_SOCKET;
    if C.IsWs and (C.DeviceId <> '') then FAccess.NoteConnection(C.DeviceId, -1, Now);
    C.IsWs := False;
    C.DeviceId := '';
  end;

  { what the bytes received so far ask for }
  procedure Process(var C: TConn);
  begin
    while not C.Dead and not C.CloseWhenSent and (C.InBuf <> '') do
      if C.IsWs then
      begin
        case WsParseFrame(C.InBuf, Op, Payload, Used) of
          wpNeedMore: Exit;
          wpOk:
            begin
              Delete(C.InBuf, 1, Used);
              case Op of
                { what is no command is passed over }
                WS_OP_TEXT: if C.IsWs then FSite.HandleMessage(Payload, C.Id);
                WS_OP_PING: Queue(C, WsFrame(WS_OP_PONG, Payload));
                WS_OP_CLOSE:
                  begin
                    Queue(C, WsFrame(WS_OP_CLOSE, Copy(Payload, 1, 2)));
                    C.CloseWhenSent := True;
                  end;
              end;
            end;
        else
          C.Dead := True;
        end;
      end
      else
        case ParseHttpRequest(C.InBuf, Req, Used) of
          hpNeedMore: Exit;
          hpOk:
            begin
              Delete(C.InBuf, 1, Used);
              Answer := FSite.Handle(Req, Tick, Now, C.Addr);
              Queue(C, Answer.Data);
              if Answer.Upgrade then
              begin
                C.IsWs := True;
                C.DeviceId := Answer.DeviceId;
                C.LastPing := Tick;
                FAccess.NoteConnection(C.DeviceId, 1, Now);
                Queue(C, WsFrame(WS_OP_TEXT, FSite.HelloMessage));
                { and what plays now }
                StateText := FSite.StateMessage(StateVer);
                if StateText <> '' then Queue(C, WsFrame(WS_OP_TEXT, StateText));
              end
              else
                C.CloseWhenSent := True;
            end;
          hpTooLarge:
            begin
              Queue(C, HttpResponse(413, TEXT_TYPE, 'Too large.'));
              C.CloseWhenSent := True;
            end;
        else
          begin
            Queue(C, HttpResponse(400, TEXT_TYPE, 'Not understood.'));
            C.CloseWhenSent := True;
          end;
        end;
  end;

begin
  Conns := nil;
  NextId := 0;
  Listener := INVALID_SOCKET;
  if not StartWinsock then
  begin
    Fail(rsFailed, 'Windows gave no network access.');
    Exit;
  end;
  Listener := socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if Listener = INVALID_SOCKET then
  begin
    Fail(rsFailed, 'No socket: error ' + IntToStr(WSAGetLastError));
    Exit;
  end;
  try
    { the port for this program alone }
    One := 1;
    setsockopt(Listener, SOL_SOCKET, Integer(SO_EXCLUSIVEADDRUSE), @One, SizeOf(One));
    FillChar(Addr, SizeOf(Addr), 0);
    Addr.sin_family := AF_INET;
    Addr.sin_port := htons(FPort);
    Addr.sin_addr.S_addr := 0;
    if bind(Listener, PSockAddr(@Addr)^, SizeOf(Addr)) <> 0 then
    begin
      I := WSAGetLastError;
      if (I = WSAEADDRINUSE) or (I = WSAEACCES) then
        Fail(rsPortInUse, 'Port ' + IntToStr(FPort) + ' is used by another program.')
      else
        Fail(rsFailed, 'The port could not be opened: error ' + IntToStr(I));
      Exit;
    end;
    if listen(Listener, 16) <> 0 then
    begin
      Fail(rsFailed, 'The port could not be opened: error ' + IntToStr(WSAGetLastError));
      Exit;
    end;
    Mode := 1;
    ioctlsocket(Listener, LongInt(FIONBIO), @Mode);
    FState := rsRunning;
    SeenVersion := FAccess.Version;
    SeenState := FSite.StateVersion;

    while not Terminated do
    begin
      FD_ZERO(ReadSet);
      FD_ZERO(WriteSet);
      FD_SET(Listener, ReadSet);
      for I := 0 to High(Conns) do
      begin
        FD_SET(Conns[I].Sock, ReadSet);
        if Conns[I].OutBuf <> '' then FD_SET(Conns[I].Sock, WriteSet);
      end;
      Wait.tv_sec := 0;
      Wait.tv_usec := LOOP_WAIT_MS * 1000;
      N := select(0, @ReadSet, @WriteSet, nil, @Wait);
      if Terminated then Break;
      Tick := GetTickCount64;
      if N = SOCKET_ERROR then
      begin
        Sleep(LOOP_WAIT_MS);
        Continue;
      end;

      { new connections }
      if FD_ISSET(Listener, ReadSet) then
      begin
        Len := SizeOf(Addr);
        FillChar(Addr, SizeOf(Addr), 0);
        S := accept(Listener, PSockAddr(@Addr), @Len);
        if S <> INVALID_SOCKET then
        begin
          Chunk := AddrText(Addr.sin_addr);
          { one address cannot take every place: its connections that are no
            WebSocket are counted }
          Got := 0;
          for I := 0 to High(Conns) do
            if (not Conns[I].IsWs) and (Conns[I].Addr = Chunk) then Inc(Got);
          if (Length(Conns) >= REMOTE_MAX_CONNECTIONS) or (Got >= HTTP_PER_ADDRESS) or not IsPrivateIPv4(Chunk) then
            closesocket(S)
          else
          begin
            Mode := 1;
            ioctlsocket(S, LongInt(FIONBIO), @Mode);
            N := Length(Conns);
            SetLength(Conns, N + 1);
            Inc(NextId);
            Conns[N].Id := NextId;
            Conns[N].Sock := S;
            Conns[N].Addr := Chunk;
            Conns[N].Born := Tick;
            Conns[N].InBuf := '';
            Conns[N].OutBuf := '';
            Conns[N].IsWs := False;
            Conns[N].DeviceId := '';
            Conns[N].LastHeard := Tick;
            Conns[N].LastPing := Tick;
            Conns[N].CloseWhenSent := False;
            Conns[N].Dead := False;
          end;
        end;
      end;

      { a device whose access was taken away loses its connection at once }
      Ver := FAccess.Version;
      if Ver <> SeenVersion then
      begin
        SeenVersion := Ver;
        for I := 0 to High(Conns) do
          if Conns[I].IsWs and not Conns[I].CloseWhenSent and not FAccess.HasDevice(Conns[I].DeviceId) then
          begin
            Queue(Conns[I], WsFrame(WS_OP_CLOSE, Chr(WS_CLOSE_REMOVED shr 8) + Chr(WS_CLOSE_REMOVED and $FF)));
            Conns[I].CloseWhenSent := True;
          end;
      end;

      { a new state of the player goes to every device }
      if FSite.StateVersion <> SeenState then
      begin
        StateText := FSite.StateMessage(SeenState);
        if StateText <> '' then
        begin
          StateText := WsFrame(WS_OP_TEXT, StateText);
          for I := 0 to High(Conns) do
            if Conns[I].IsWs and not Conns[I].CloseWhenSent then Queue(Conns[I], StateText);
        end;
      end;

      { the answers to a device's questions go to that device alone (one that
        went away meanwhile gets nothing) }
      Replies := FSite.TakeReplies;
      for J := 0 to High(Replies) do
        for I := 0 to High(Conns) do
          if (Conns[I].Id = Replies[J].Conn) and Conns[I].IsWs and not Conns[I].CloseWhenSent then
          begin
            Queue(Conns[I], WsFrame(WS_OP_TEXT, Replies[J].Text));
            Break;
          end;

      for I := 0 to High(Conns) do
      begin
        if FD_ISSET(Conns[I].Sock, ReadSet) then
        begin
          Got := recv(Conns[I].Sock, @Buf[0], SizeOf(Buf), 0);
          if Got > 0 then
          begin
            SetLength(Chunk, Got);
            Move(Buf[0], Chunk[1], Got);
            Conns[I].LastHeard := Tick;
            { more than any request or frame may hold: not a browser }
            if Length(Conns[I].InBuf) + Got > HTTP_MAX_HEAD + HTTP_MAX_BODY + WS_MAX_PAYLOAD then
              Conns[I].Dead := True
            else
            begin
              Conns[I].InBuf := Conns[I].InBuf + Chunk;
              Process(Conns[I]);
            end;
          end
          else if (Got = 0) or (WSAGetLastError <> WSAEWOULDBLOCK) then
            Conns[I].Dead := True;
        end;

        { the times: a request that does not come, a device that went away }
        if not Conns[I].Dead then
        begin
          if Conns[I].IsWs then
          begin
            if Tick - Conns[I].LastHeard > WS_SILENT_MS then Conns[I].Dead := True
            else if Tick - Conns[I].LastPing > WS_PING_MS then
            begin
              Conns[I].LastPing := Tick;
              Queue(Conns[I], WsFrame(WS_OP_PING, ''));
            end;
          end
          else if (Tick - Conns[I].LastHeard > HTTP_IDLE_MS) or (Tick - Conns[I].Born > HTTP_TOTAL_MS) then
            Conns[I].Dead := True;
        end;

        if not Conns[I].Dead and (Conns[I].OutBuf <> '') then
        begin
          Sent := send(Conns[I].Sock, @Conns[I].OutBuf[1], Length(Conns[I].OutBuf), 0);
          if Sent > 0 then Delete(Conns[I].OutBuf, 1, Sent)
          else if (Sent = SOCKET_ERROR) and (WSAGetLastError <> WSAEWOULDBLOCK) then
            Conns[I].Dead := True;
        end;
        if Conns[I].CloseWhenSent and (Conns[I].OutBuf = '') then Conns[I].Dead := True;
      end;

      { the connections that ended leave the list }
      N := 0;
      for I := 0 to High(Conns) do
        if Conns[I].Dead then Drop(Conns[I])
        else
        begin
          if N <> I then Conns[N] := Conns[I];
          Inc(N);
        end;
      SetLength(Conns, N);
      N := 0;
      for I := 0 to High(Conns) do
        if Conns[I].IsWs then Inc(N);
      FDevices := N;
    end;
  finally
    FDevices := 0;
    for I := 0 to High(Conns) do Drop(Conns[I]);
    Conns := nil;
    if Listener <> INVALID_SOCKET then closesocket(Listener);
    if FState = rsRunning then FState := rsOff;
  end;
end;

{ ---- the remote as the main thread uses it ---- }

var
  GAccess: TRemoteAccess = nil;
  GServer: TRemoteServer = nil;
  GLink: TRemoteLink = nil;

function RemoteAccess: TRemoteAccess;
begin
  if GAccess = nil then GAccess := TRemoteAccess.Create;
  Result := GAccess;
end;

function RemoteLink: TRemoteLink;
begin
  if GLink = nil then GLink := TRemoteLink.Create;
  Result := GLink;
end;

function RemoteDeviceCount: Integer;
begin
  if GServer = nil then Result := 0 else Result := GServer.DeviceCount;
end;

procedure StopServer;
begin
  if GServer = nil then Exit;
  GServer.Terminate;
  GServer.WaitFor;
  FreeAndNil(GServer);
end;

procedure RemoteApply(AEnabled: Boolean; APort: Integer);
begin
  if (APort < REMOTE_MIN_PORT) or (APort > REMOTE_MAX_PORT) then APort := REMOTE_DEFAULT_PORT;
  if (GServer <> nil) and ((not AEnabled) or (GServer.Port <> APort)
    or (GServer.State in [rsOff, rsPortInUse, rsFailed])) then StopServer;
  if AEnabled and (GServer = nil) then
    GServer := TRemoteServer.Create(Word(APort), RemoteAccess, RemotePageBytes, ThisPcName, RemoteLink);
end;

function RemoteState: TRemoteState;
begin
  if GServer = nil then Result := rsOff else Result := GServer.State;
end;

function RemoteError: string;
begin
  if GServer = nil then Result := '' else Result := GServer.ErrorText;
end;

function RemoteServerPort: Integer;
begin
  if GServer = nil then Result := 0 else Result := GServer.Port;
end;

procedure RemoteShutdown;
begin
  StopServer;
end;

finalization
  StopServer;
  FreeAndNil(GAccess);
  FreeAndNil(GLink);

end.
