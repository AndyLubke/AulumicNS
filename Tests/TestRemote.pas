unit TestRemote;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestRemote
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Tests for the remote control without a network: the QR code of its address,
  what the server reads from a connection (requests, WebSocket frames, also
  damaged ones), who is let in (the code, the pause after wrong codes, the
  stored devices) and what a request gets back (TRemoteSite).
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, AuRemoteQr, AuRemoteProto, AuRemoteAccess, AuRemoteLink, AuRemoteLists, AuRemoteServer;

type
  TTestRemoteQr = class(TTestCase)
  published
    procedure TheErrorWordsOfAKnownCode;
    procedure TheFormatBitsOfLevelM;
    procedure TheSizeFollowsTheText;
    procedure TheFixedPatternsAreThere;
  end;

  TTestRemoteProto = class(TTestCase)
  private
    function Parse(const ABuf: string): THttpParse;
  published
    procedure APlainRequestIsRead;
    procedure ARequestThatIsNotCompleteWaits;
    procedure ABodyIsReadByItsLength;
    procedure WhatBreaksARuleIsRefused;
    procedure WhatIsTooLargeIsRefused;
    procedure FormFieldsAndCookiesAreRead;
    procedure ATextIsSafeAsJson;
    procedure TheHashesAreThoseOfTheStandards;
    procedure AFrameOfAClientIsRead;
    procedure AFrameThatBreaksARuleIsRefused;
    procedure AFrameOfTheServer;
    procedure DamagedBytesRaiseNothing;
    procedure AnAnswerSaysItselfHowLongItIsKept;
    procedure ATextCannotStartATag;
    procedure ATextIsAlwaysGoodUtf8AndNotEndless;
  end;

  TTestRemoteAccess = class(TTestCase)
  private
    FAccess: TRemoteAccess;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheCodeLetsADeviceIn;
    procedure WrongCodesLeadToAPause;
    procedure TheStoredTextHoldsNoKey;
    procedure ARemovedDeviceIsOut;
    procedure ANewCodeKeepsTheDevices;
    procedure ADeviceNameIsCleaned;
    procedure NoMoreDevicesThanTheLimit;
    procedure OneAddressCannotLockTheOthersOut;
    procedure ManyAddressesPauseAll;
  end;

  TTestRemoteSite = class(TTestCase)
  private
    FAccess: TRemoteAccess;
    FSite: TRemoteSite;
    FLink: TRemoteLink;
    function Ask(const ARequest: string): TSiteAnswer;
    function PairedCookie: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure OnlyPrivateAddressesCount;
    procedure ThePageIsHandedOut;
    procedure ARequestForAnotherHostIsRefused;
    procedure ADeviceThatIsNotLetInGetsNoSocket;
    procedure PairingSetsACookieTheScriptCannotRead;
    procedure PairingFromAnotherSitesPageIsRefused;
    procedure ALetInDeviceGetsItsSocket;
    procedure TheHelloNamesTheProgram;
    procedure ARemovedDeviceGetsNoSocket;
    procedure ACommandOfADeviceReachesTheLink;
    procedure TheCoverIsForLetInDevicesOnly;
    procedure TheStateIsHandedOutAsItWasSet;
    procedure AQuestionNeedsAConnection;
    procedure ACoverPictureIsOnlyGivenByItsName;
  end;

  TTestRemoteLink = class(TTestCase)
  published
    procedure TheCommandsAreAFewFixedWords;
    procedure WhatIsNoCommandIsRefused;
    procedure DamagedCommandsRaiseNothing;
    procedure TheStateIsSafeJson;
    procedure ADraggedSliderLeavesOneCommand;
    procedure TheQueueHasALimit;
    procedure TheVersionCountsOnlyChanges;
    procedure EveryCoverHasItsOwnNumber;
    procedure AQuestionIsAskedOnce;
    procedure AnswersGoToTheirConnection;
    procedure TheLibraryCommands;
    procedure ASearchKeepsItsLastText;
    procedure AFindInAListIsParsed;
    procedure TheWayToAnAlbumAndOneTrackAreParsed;
    procedure RowsForAPlaylistAreParsed;
    procedure TheSettingsCommands;
    procedure TheStateCarriesTheSettings;
    procedure TheEqIsChosenFromItsList;
    procedure SeveralRowsInOneCommand;
    procedure SeveralRowsKeepTheirLimits;
    procedure AllOfAListButSomeRows;
  end;

  TTestRemoteLists = class(TTestCase)
  private
    function Rows(N: Integer): TRemoteRows;
  published
    procedure TheLineUnderATitle;
    procedure TheLengthOfAList;
    procedure TheQueueGoesOutInPieces;
    procedure ThePlaylistsAndOnePlaylist;
    procedure TheTextsAreSafeJson;
    procedure AViewIsOneNumber;
    procedure ALibraryListGoesOutInPieces;
    procedure ACoverNameIsNoPath;
    procedure OneCommandAddsNoMoreThanItsLimit;
    procedure TheEntriesThatLeaveWithQueueItems;
    procedure ATrackInTwoRowsGoesInOnce;
    procedure TheQueueHasItsAlbums;
    procedure AQueueOfSingleTracksHasNoAlbums;
    procedure TheAlbumsGoOutInPieces;
    procedure ATrackUnderAHeadingHasItsNumber;
    procedure TheSameQueueIsKnownAgain;
    procedure AFoundListIsOrderedByAlbum;
    procedure AnAlbumWithoutANameShowsItsFolder;
    procedure TheAlbumsOfAFoundListGoOut;
    procedure APlaylistHasItsAlbums;
    procedure RowsOfAPlaylistAreChosen;
    procedure PlayNowNeverReplacesThePlaylistChosenFrom;
    procedure ATextIsFoundInTheRowsOfAList;
  end;

implementation

const
  CRLF = #13#10;
  PAGE = '<!DOCTYPE html><title>test page</title>';
  HOST = 'Host: 192.168.1.20:8080' + CRLF;

function BytesOf(const AValues: array of Byte): string;
var
  I: Integer;
begin
  SetLength(Result, Length(AValues));
  for I := 0 to High(AValues) do Result[I + 1] := Chr(AValues[I]);
end;

{ ---- TTestRemoteQr ---- }

procedure TTestRemoteQr.TheErrorWordsOfAKnownCode;
const
  DATA: array[0..15] of Byte = (32, 91, 11, 120, 209, 114, 220, 77, 67, 64, 236, 17, 236, 17, 236, 17);
  WANT: array[0..9] of Byte = (196, 35, 39, 119, 235, 215, 231, 226, 93, 23);
var
  Got: TQrBytes;
  I: Integer;
begin
  { "HELLO WORLD" as a version 1 code of level M: the published example }
  Got := QrErrorWords(DATA, 10);
  AssertEquals(10, Length(Got));
  for I := 0 to 9 do AssertEquals('word ' + IntToStr(I), WANT[I], Got[I]);
end;

procedure TTestRemoteQr.TheFormatBitsOfLevelM;
begin
  AssertEquals(%101010000010010, QrFormatBits(0));
  AssertEquals(%101000100100101, QrFormatBits(1));
  AssertEquals(%100010111111001, QrFormatBits(4));
  AssertEquals(%100101010100000, QrFormatBits(7));
end;

procedure TTestRemoteQr.TheSizeFollowsTheText;
begin
  AssertEquals(21, MakeQrCode('http://a.b/').Size);                    // up to 14 bytes: version 1
  AssertEquals(25, MakeQrCode('http://192.168.1.20:8080/').Size);      // up to 26: version 2
  AssertEquals(29, MakeQrCode('http://192.168.100.100:65535/').Size);  // up to 42: version 3
  AssertEquals(41, MakeQrCode(StringOfChar('x', 106)).Size);           // the most there is
  AssertEquals(0, MakeQrCode(StringOfChar('x', 107)).Size);
end;

procedure TTestRemoteQr.TheFixedPatternsAreThere;
var
  M: TQrMatrix;
  I, Dark: Integer;
begin
  M := MakeQrCode('http://192.168.1.20:8080/');
  { the three finders: a dark frame, a light ring, a dark middle }
  AssertTrue(QrDark(M, 0, 0));
  AssertTrue(QrDark(M, 6, 6));
  AssertFalse(QrDark(M, 1, 1));
  AssertTrue(QrDark(M, 3, 3));
  AssertTrue(QrDark(M, M.Size - 1, 0));
  AssertTrue(QrDark(M, 0, M.Size - 1));
  AssertFalse(QrDark(M, 7, 7));                      // the light line around a finder
  { the timing lines between them }
  AssertTrue(QrDark(M, 8, 6));
  AssertFalse(QrDark(M, 9, 6));
  AssertTrue(QrDark(M, 6, 10));
  { the one module that is always dark, and the middle of the alignment pattern }
  AssertTrue(QrDark(M, 8, M.Size - 8));
  AssertTrue(QrDark(M, M.Size - 7, M.Size - 7));
  AssertFalse(QrDark(M, M.Size - 6, M.Size - 7));
  { neither nearly empty nor nearly full }
  Dark := 0;
  for I := 0 to High(M.Dark) do
    if M.Dark[I] then Inc(Dark);
  AssertTrue(Dark * 100 div Length(M.Dark) > 35);
  AssertTrue(Dark * 100 div Length(M.Dark) < 65);
  { another text, another code }
  AssertFalse(CompareMem(@M.Dark[0], @MakeQrCode('http://192.168.1.21:8080/').Dark[0], Length(M.Dark)));
end;

{ ---- TTestRemoteProto ---- }

function TTestRemoteProto.Parse(const ABuf: string): THttpParse;
var
  R: THttpRequest;
  Used: Integer;
begin
  Result := ParseHttpRequest(ABuf, R, Used);
end;

procedure TTestRemoteProto.APlainRequestIsRead;
var
  R: THttpRequest;
  Used: Integer;
  Buf: string;
begin
  Buf := 'GET /api/hello?x=1 HTTP/1.1' + CRLF + 'Host: nuc:8080' + CRLF + 'COOKIE:  a=b ' + CRLF + CRLF + 'next';
  AssertTrue(ParseHttpRequest(Buf, R, Used) = hpOk);
  AssertEquals('GET', R.Method);
  AssertEquals('/api/hello', R.Path);
  AssertEquals('x=1', R.Query);
  AssertEquals('nuc:8080', HttpHeader(R, 'host'));
  AssertEquals('a=b', HttpHeader(R, 'cookie'));
  AssertEquals('', HttpHeader(R, 'origin'));
  AssertEquals(Length(Buf) - 4, Used);
end;

procedure TTestRemoteProto.ARequestThatIsNotCompleteWaits;
begin
  AssertTrue(Parse('') = hpNeedMore);
  AssertTrue(Parse('GET / HTTP/1.1' + CRLF + 'Host: a') = hpNeedMore);
  AssertTrue(Parse('POST /api/pair HTTP/1.1' + CRLF + 'Content-Length: 10' + CRLF + CRLF + '12345') = hpNeedMore);
end;

procedure TTestRemoteProto.ABodyIsReadByItsLength;
var
  R: THttpRequest;
  Used: Integer;
  Buf: string;
begin
  Buf := 'POST /api/pair HTTP/1.1' + CRLF + 'Content-Length: 11' + CRLF + CRLF + 'code=123456GET /';
  AssertTrue(ParseHttpRequest(Buf, R, Used) = hpOk);
  AssertEquals('code=123456', R.Body);
  AssertEquals(Length(Buf) - 5, Used);
end;

procedure TTestRemoteProto.WhatBreaksARuleIsRefused;
begin
  AssertTrue('no version', Parse('GET /' + CRLF + CRLF) = hpBad);
  AssertTrue('another protocol', Parse('GET / HTTP/2.0' + CRLF + CRLF) = hpBad);
  AssertTrue('no path', Parse('GET example.com HTTP/1.1' + CRLF + CRLF) = hpBad);
  AssertTrue('small letters', Parse('get / HTTP/1.1' + CRLF + CRLF) = hpBad);
  AssertTrue('a header without a name', Parse('GET / HTTP/1.1' + CRLF + ': x' + CRLF + CRLF) = hpBad);
  AssertTrue('a continued line', Parse('GET / HTTP/1.1' + CRLF + 'A: b' + CRLF + ' c' + CRLF + CRLF) = hpBad);
  AssertTrue('a space in a name', Parse('GET / HTTP/1.1' + CRLF + 'Content Length: 1' + CRLF + CRLF) = hpBad);
  AssertTrue('two lengths', Parse('POST / HTTP/1.1' + CRLF + 'Content-Length: 1' + CRLF + 'Content-Length: 2' + CRLF + CRLF + 'ab') = hpBad);
  AssertTrue('a length that is no number', Parse('POST / HTTP/1.1' + CRLF + 'Content-Length: -1' + CRLF + CRLF) = hpBad);
  AssertTrue('chunks', Parse('POST / HTTP/1.1' + CRLF + 'Transfer-Encoding: chunked' + CRLF + CRLF) = hpBad);
  AssertTrue('a control character', Parse('GET /a'#1'b HTTP/1.1' + CRLF + CRLF) = hpBad);
  AssertTrue('a lone line feed', Parse('GET / HTTP/1.1'#10'Host: a' + CRLF + CRLF) = hpBad);
  AssertTrue('nothing at all', Parse(CRLF + CRLF) = hpBad);
end;

procedure TTestRemoteProto.WhatIsTooLargeIsRefused;
var
  S: string;
  I: Integer;
begin
  AssertTrue(Parse('GET / HTTP/1.1' + CRLF + 'A: ' + StringOfChar('x', HTTP_MAX_HEAD)) = hpTooLarge);
  AssertTrue(Parse('GET / HTTP/1.1' + CRLF + 'A: ' + StringOfChar('x', HTTP_MAX_HEAD) + CRLF + CRLF) = hpTooLarge);
  AssertTrue(Parse('POST / HTTP/1.1' + CRLF + 'Content-Length: ' + IntToStr(HTTP_MAX_BODY + 1) + CRLF + CRLF) = hpTooLarge);
  AssertTrue(Parse('GET /' + StringOfChar('a', HTTP_MAX_TARGET) + ' HTTP/1.1' + CRLF + CRLF) = hpBad);
  S := 'GET / HTTP/1.1' + CRLF;
  for I := 0 to HTTP_MAX_HEADERS do S := S + 'H' + IntToStr(I) + ': 1' + CRLF;
  AssertTrue(Parse(S + CRLF) = hpBad);
end;

procedure TTestRemoteProto.FormFieldsAndCookiesAreRead;
begin
  AssertEquals('123456', FormValue('code=123456&name=My+phone%21', 'code'));
  AssertEquals('My phone!', FormValue('code=123456&name=My+phone%21', 'name'));
  AssertEquals('', FormValue('code=123456', 'name'));
  AssertEquals('50%', FormValue('a=50%', 'a'));
  AssertEquals('%zz', FormValue('a=%zz', 'a'));
  AssertEquals('k1', CookieValue('other=x; aulumic_key=k1; last=y', 'aulumic_key'));
  AssertEquals('', CookieValue('xaulumic_key=k1', 'aulumic_key'));
  AssertEquals('', CookieValue('', 'aulumic_key'));
end;

procedure TTestRemoteProto.ATextIsSafeAsJson;
begin
  AssertEquals('"a\"b\\c"', JsonStr('a"b\c'));
  AssertEquals('"\u003c/script\u003e\u0026"', JsonStr('</script>&'));
  AssertEquals('"a\u000ab\u0000"', JsonStr('a'#10'b'#0));
  AssertEquals('"Zoë"', JsonStr('Zoë'));
end;

procedure TTestRemoteProto.TheHashesAreThoseOfTheStandards;
begin
  AssertEquals('ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad', HexOf(Sha256Bytes('abc')));
  AssertEquals('a9993e364706816aba3e25717850c26c9cd0d89d', HexOf(Sha1Bytes('abc')));
  AssertEquals('e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855', HexOf(Sha256Bytes('')));
  { the example of the WebSocket standard }
  AssertEquals('s3pPLMBiTxaQ9kYGzzhZRbK+xOo=', WsAcceptKey('dGhlIHNhbXBsZSBub25jZQ=='));
  AssertEquals('TWFu', Base64Of('Man'));
  AssertEquals('TWE=', Base64Of('Ma'));
  AssertEquals('TQ==', Base64Of('M'));
end;

procedure TTestRemoteProto.AFrameOfAClientIsRead;
var
  Op, Used: Integer;
  Payload, Buf: string;
begin
  { "Hello", masked: the example of the standard }
  Buf := BytesOf([$81, $85, $37, $FA, $21, $3D, $7F, $9F, $4D, $51, $58]);
  AssertTrue(WsParseFrame(Buf + 'rest', Op, Payload, Used) = wpOk);
  AssertEquals(WS_OP_TEXT, Op);
  AssertEquals('Hello', Payload);
  AssertEquals(11, Used);
  AssertTrue(WsParseFrame(Copy(Buf, 1, 10), Op, Payload, Used) = wpNeedMore);
  AssertTrue(WsParseFrame(Copy(Buf, 1, 1), Op, Payload, Used) = wpNeedMore);
  { a length in two bytes }
  Buf := BytesOf([$81, $FE, $00, $C8, 1, 2, 3, 4]) + StringOfChar(#0, 200);
  AssertTrue(WsParseFrame(Buf, Op, Payload, Used) = wpOk);
  AssertEquals(200, Length(Payload));
  AssertEquals(#1#2#3#4, Copy(Payload, 1, 4));
  AssertEquals(208, Used);
end;

procedure TTestRemoteProto.AFrameThatBreaksARuleIsRefused;
var
  Op, Used: Integer;
  Payload: string;
begin
  AssertTrue('not masked', WsParseFrame(BytesOf([$81, $05]) + 'Hello', Op, Payload, Used) = wpBad);
  AssertTrue('a part of a message', WsParseFrame(BytesOf([$01, $85, 1, 2, 3, 4]) + 'Hello', Op, Payload, Used) = wpBad);
  AssertTrue('an extension bit', WsParseFrame(BytesOf([$C1, $85, 1, 2, 3, 4]) + 'Hello', Op, Payload, Used) = wpBad);
  AssertTrue('binary', WsParseFrame(BytesOf([$82, $85, 1, 2, 3, 4]) + 'Hello', Op, Payload, Used) = wpBad);
  AssertTrue('a long ping', WsParseFrame(BytesOf([$89, $FE, $00, $C8, 1, 2, 3, 4]), Op, Payload, Used) = wpBad);
  AssertTrue('eight length bytes', WsParseFrame(BytesOf([$81, $FF, 0, 0, 0, 0, 0, 0, 0, 1]), Op, Payload, Used) = wpTooLarge);
  AssertTrue('over the limit', WsParseFrame(BytesOf([$81, $FE, $40, $01, 1, 2, 3, 4]), Op, Payload, Used) = wpTooLarge);
end;

procedure TTestRemoteProto.AFrameOfTheServer;
var
  F: string;
begin
  AssertEquals(BytesOf([$81, $05]) + 'Hello', WsFrame(WS_OP_TEXT, 'Hello'));
  F := WsFrame(WS_OP_TEXT, StringOfChar('a', 300));
  AssertEquals(BytesOf([$81, 126, 1, 44]), Copy(F, 1, 4));
  AssertEquals(304, Length(F));
  F := WsFrame(WS_OP_TEXT, StringOfChar('a', 70000));
  AssertEquals(BytesOf([$81, 127, 0, 0, 0, 0, 0, 1, $11, $70]), Copy(F, 1, 10));
  AssertEquals(BytesOf([$89, 0]), WsFrame(WS_OP_PING, ''));
end;

procedure TTestRemoteProto.DamagedBytesRaiseNothing;
const
  GOOD_HTTP = 'POST /api/pair HTTP/1.1' + CRLF + 'Host: 192.168.1.20:8080' + CRLF
    + 'Content-Length: 11' + CRLF + 'Cookie: aulumic_key=abc' + CRLF + CRLF + 'code=123456';
var
  Seed: Cardinal;
  Round, I, N, Used, Op: Integer;
  Buf, Payload, GoodFrame: string;
  R: THttpRequest;

  function Next(AMax: Integer): Integer;
  begin
    { the same damage at every run }
    Seed := Cardinal((QWord(Seed) * 1103515245 + 12345) and $FFFFFFFF);
    Result := Integer((Seed shr 16) mod Cardinal(AMax));
  end;

begin
  Seed := 20261204;
  GoodFrame := BytesOf([$81, $85, $37, $FA, $21, $3D, $7F, $9F, $4D, $51, $58]);
  for Round := 1 to 4000 do
  begin
    { a good request with a few bytes changed, cut off, or bytes at random }
    case Next(3) of
      0: begin
           Buf := GOOD_HTTP;
           for I := 1 to 1 + Next(4) do Buf[1 + Next(Length(Buf))] := Chr(Next(256));
         end;
      1: Buf := Copy(GOOD_HTTP, 1, Next(Length(GOOD_HTTP) + 1));
    else
      begin
        N := Next(300);
        SetLength(Buf, N);
        for I := 1 to N do Buf[I] := Chr(Next(256));
      end;
    end;
    ParseHttpRequest(Buf, R, Used);
    AssertTrue(Used <= Length(Buf));
    FormValue(Buf, 'code');
    CookieValue(Buf, 'aulumic_key');
    JsonStr(Buf);

    case Next(3) of
      0: begin
           Buf := GoodFrame;
           Buf[1 + Next(Length(Buf))] := Chr(Next(256));
         end;
      1: Buf := Copy(GoodFrame, 1, Next(Length(GoodFrame) + 1));
    end;
    WsParseFrame(Buf, Op, Payload, Used);
    AssertTrue(Used <= Length(Buf));
  end;
end;

{ ---- TTestRemoteAccess ---- }

procedure TTestRemoteAccess.SetUp;
begin
  FAccess := TRemoteAccess.Create;
  FAccess.LoadText('135790', '');
end;

procedure TTestRemoteAccess.TearDown;
begin
  FreeAndNil(FAccess);
end;

procedure TTestRemoteAccess.TheCodeLetsADeviceIn;
var
  Key, Id: string;
  Wait: Integer;
  List: TRemoteDevices;
begin
  AssertEquals('135790', FAccess.Code);
  AssertTrue(FAccess.Pair('135790', 'My phone', 1000, EncodeDate(2026, 12, 4), Key, Wait) = prOk);
  AssertEquals(REMOTE_KEY_HEX, Length(Key));
  Id := FAccess.DeviceOfKey(Key);
  AssertTrue(Id <> '');
  List := FAccess.Devices;
  AssertEquals(1, Length(List));
  AssertEquals('My phone', List[0].Name);
  AssertEquals(Id, List[0].Id);
  { another key, a key of another shape, no key }
  AssertEquals('', FAccess.DeviceOfKey(StringOfChar('0', REMOTE_KEY_HEX)));
  AssertEquals('', FAccess.DeviceOfKey(UpperCase(Key) + 'x'));
  AssertEquals('', FAccess.DeviceOfKey(''));
  { open connections are counted }
  FAccess.NoteConnection(Id, 1, Now);
  AssertEquals(1, FAccess.Devices[0].Connections);
  FAccess.NoteConnection(Id, -1, Now);
  FAccess.NoteConnection(Id, -1, Now);
  AssertEquals(0, FAccess.Devices[0].Connections);
end;

procedure TTestRemoteAccess.WrongCodesLeadToAPause;
var
  Key: string;
  Wait, I: Integer;
begin
  for I := 1 to REMOTE_TRIES - 1 do
  begin
    AssertTrue(FAccess.Pair('000000', 'x', 1000, Now, Key, Wait) = prWrongCode);
    AssertEquals(0, Wait);
  end;
  AssertTrue(FAccess.Pair('13579', 'x', 1000, Now, Key, Wait) = prWrongCode);
  AssertEquals(REMOTE_PAUSE_SEC, Wait);
  { during the pause the right code is not looked at either }
  AssertTrue(FAccess.Pair('135790', 'x', 2000, Now, Key, Wait) = prWait);
  AssertEquals(REMOTE_PAUSE_SEC - 1, Wait);
  AssertEquals('', Key);
  AssertEquals(REMOTE_PAUSE_SEC - 1, FAccess.WaitSeconds(2000));
  AssertEquals(0, Length(FAccess.Devices));
  { after it: one wrong code is a new pause, the right one gets in }
  AssertEquals(0, FAccess.WaitSeconds(1000 + REMOTE_PAUSE_SEC * 1000));
  AssertTrue(FAccess.Pair('000000', 'x', 1000 + REMOTE_PAUSE_SEC * 1000, Now, Key, Wait) = prWrongCode);
  AssertEquals(REMOTE_PAUSE_SEC, Wait);
  AssertTrue(FAccess.Pair('135790', 'x', 1000 + 2 * REMOTE_PAUSE_SEC * 1000, Now, Key, Wait) = prOk);
  { and the count starts anew }
  AssertTrue(FAccess.Pair('000000', 'x', 1000 + 2 * REMOTE_PAUSE_SEC * 1000, Now, Key, Wait) = prWrongCode);
  AssertEquals(0, Wait);
end;

procedure TTestRemoteAccess.TheStoredTextHoldsNoKey;
var
  Key, Text, Id: string;
  Wait: Integer;
  Other: TRemoteAccess;
begin
  AssertTrue(FAccess.Pair('135790', 'Tablet; the big one', 0, EncodeDate(2026, 12, 4) + EncodeTime(13, 30, 5, 0), Key, Wait) = prOk);
  Id := FAccess.DeviceOfKey(Key);
  Text := FAccess.DevicesText;
  AssertEquals(0, Pos(Key, Text));
  AssertTrue(Pos(';20261204133005;Tablet; the big one', Text) > 0);
  { another start: the device is known by its key, as before }
  Other := TRemoteAccess.Create;
  try
    Other.LoadText('135790', Text + 'not a device' + LineEnding + 'zz;yy;0;bad id' + LineEnding);
    AssertEquals(1, Length(Other.Devices));
    AssertEquals(Id, Other.DeviceOfKey(Key));
    AssertEquals('Tablet; the big one', Other.Devices[0].Name);
    AssertEquals(Text, Other.DevicesText);
    { a code that is none leaves the one there is }
    Other.LoadText('12ab', '');
    AssertEquals('135790', Other.Code);
  finally
    Other.Free;
  end;
end;

procedure TTestRemoteAccess.ARemovedDeviceIsOut;
var
  Key, Id: string;
  Wait, V: Integer;
begin
  AssertTrue(FAccess.Pair('135790', 'a', 0, Now, Key, Wait) = prOk);
  Id := FAccess.DeviceOfKey(Key);
  AssertTrue(FAccess.HasDevice(Id));
  V := FAccess.Version;
  FAccess.Remove(Id);
  AssertTrue(FAccess.Version <> V);
  AssertFalse(FAccess.HasDevice(Id));
  AssertEquals('', FAccess.DeviceOfKey(Key));
  AssertEquals('', FAccess.DevicesText);
end;

procedure TTestRemoteAccess.ANewCodeKeepsTheDevices;
var
  Key, Key2: string;
  Wait: Integer;
begin
  AssertTrue(FAccess.Pair('135790', 'a', 0, Now, Key, Wait) = prOk);
  FAccess.NewCode;
  AssertTrue(IsRemoteCode(FAccess.Code));
  AssertTrue(FAccess.DeviceOfKey(Key) <> '');
  if FAccess.Code <> '135790' then
    AssertTrue(FAccess.Pair('135790', 'b', 0, Now, Key2, Wait) = prWrongCode);
  AssertTrue(FAccess.Pair(FAccess.Code, 'b', 0, Now, Key2, Wait) = prOk);
  AssertEquals(2, Length(FAccess.Devices));
end;

procedure TTestRemoteAccess.ADeviceNameIsCleaned;
begin
  AssertEquals('Device', CleanDeviceName(''));
  AssertEquals('Device', CleanDeviceName('  '#9#13#10));
  AssertEquals('My phone', CleanDeviceName(' My'#10' phone'#0' '));
  AssertEquals(StringOfChar('a', REMOTE_NAME_MAX), CleanDeviceName(StringOfChar('a', 200)));
  { whole characters, never half of one }
  AssertEquals(40 * Length('é'), Length(CleanDeviceName(StringOfChar('x', 0) + 'éééééééééééééééééééééééééééééééééééééééééééééééééé')));
end;

procedure TTestRemoteAccess.NoMoreDevicesThanTheLimit;
var
  Key: string;
  Wait, I: Integer;
begin
  for I := 1 to REMOTE_MAX_DEVICES do
    AssertTrue(FAccess.Pair('135790', 'd' + IntToStr(I), 0, Now, Key, Wait) = prOk);
  AssertTrue(FAccess.Pair('135790', 'one more', 0, Now, Key, Wait) = prFull);
  AssertEquals(REMOTE_MAX_DEVICES, Length(FAccess.Devices));
end;

procedure TTestRemoteAccess.OneAddressCannotLockTheOthersOut;
var
  Key: string;
  Wait, I: Integer;
begin
  for I := 1 to REMOTE_TRIES do
    AssertTrue(FAccess.Pair('000000', 'X', 1000, 0, Key, Wait, '192.168.1.66') = prWrongCode);
  { that address waits, with the right code too ... }
  AssertTrue(FAccess.Pair(FAccess.Code, 'X', 2000, 0, Key, Wait, '192.168.1.66') = prWait);
  AssertTrue(Wait > 0);
  AssertTrue(FAccess.WaitSeconds(2000, '192.168.1.66') > 0);
  AssertEquals('192.168.1.66', FAccess.TakePauseNote);
  AssertEquals('said once', '', FAccess.TakePauseNote);
  { ... and goes on trying; another address is let in at once }
  AssertEquals(0, FAccess.WaitSeconds(2000, '192.168.1.20'));
  AssertTrue(FAccess.Pair(FAccess.Code, 'Phone', 2000, 0, Key, Wait, '192.168.1.20') = prOk);
  AssertEquals(1, Length(FAccess.Devices));
  { its own wrong codes are forgotten with a right one }
  for I := 1 to REMOTE_TRIES - 1 do
    AssertTrue(FAccess.Pair('000000', 'X', 3000, 0, Key, Wait, '192.168.1.21') = prWrongCode);
  AssertTrue(FAccess.Pair(FAccess.Code, 'Tablet', 3000, 0, Key, Wait, '192.168.1.21') = prOk);
  AssertTrue(FAccess.Pair('000000', 'X', 3000, 0, Key, Wait, '192.168.1.21') = prWrongCode);
  AssertEquals(0, FAccess.WaitSeconds(3000, '192.168.1.21'));
end;

procedure TTestRemoteAccess.ManyAddressesPauseAll;
var
  Key: string;
  Wait, I: Integer;
begin
  { a few wrong codes each from many addresses: no address reaches its own
    pause, all together do }
  for I := 1 to REMOTE_ALL_TRIES - 1 do
    AssertTrue(FAccess.Pair('000000', 'X', 1000, 0, Key, Wait, '10.0.0.' + IntToStr(I)) = prWrongCode);
  AssertEquals(0, FAccess.WaitSeconds(1000, '192.168.1.20'));
  AssertTrue(FAccess.Pair('000000', 'X', 1000, 0, Key, Wait, '10.0.1.1') = prWrongCode);
  AssertTrue(FAccess.WaitSeconds(1000, '192.168.1.20') > 0);
  AssertTrue(FAccess.Pair(FAccess.Code, 'Phone', 1500, 0, Key, Wait, '192.168.1.20') = prWait);
  AssertEquals('all', FAccess.TakePauseNote);
  { after the pause the right code is taken again }
  AssertTrue(FAccess.Pair(FAccess.Code, 'Phone', 1000 + QWord(REMOTE_PAUSE_SEC) * 1000 + 1, 0, Key, Wait,
    '192.168.1.20') = prOk);
  { a new code forgets every count }
  FAccess.NewCode;
  AssertEquals(0, FAccess.WaitSeconds(1500, '10.0.1.1'));
end;

{ ---- TTestRemoteSite ---- }

procedure TTestRemoteSite.SetUp;
begin
  FAccess := TRemoteAccess.Create;
  FAccess.LoadText('135790', '');
  FLink := TRemoteLink.Create;
  FSite := TRemoteSite.Create(FAccess, PAGE, 'MUSICPC', FLink);
end;

procedure TTestRemoteSite.TearDown;
begin
  FreeAndNil(FSite);
  FreeAndNil(FLink);
  FreeAndNil(FAccess);
end;

function TTestRemoteSite.Ask(const ARequest: string): TSiteAnswer;
var
  R: THttpRequest;
  Used: Integer;
begin
  AssertTrue('the test''s request is a good one', ParseHttpRequest(ARequest, R, Used) = hpOk);
  Result := FSite.Handle(R, 1000, EncodeDate(2026, 12, 4));
end;

{ lets a device in and gives the Cookie line a browser would send from then on }
function TTestRemoteSite.PairedCookie: string;
var
  A: TSiteAnswer;
  P, E: Integer;
begin
  A := Ask('POST /api/pair HTTP/1.1' + CRLF + HOST + 'Origin: http://192.168.1.20:8080' + CRLF
    + 'Content-Length: 22' + CRLF + CRLF + 'code=135790&name=Phone');
  P := Pos('Set-Cookie: ', A.Data);
  AssertTrue(P > 0);
  Inc(P, Length('Set-Cookie: '));
  E := Pos(';', A.Data, P);
  Result := 'Cookie: ' + Copy(A.Data, P, E - P) + CRLF;
end;

procedure TTestRemoteSite.OnlyPrivateAddressesCount;
begin
  AssertTrue(IsPrivateIPv4('192.168.1.20'));
  AssertTrue(IsPrivateIPv4('10.0.0.5'));
  AssertTrue(IsPrivateIPv4('172.16.0.1'));
  AssertTrue(IsPrivateIPv4('172.31.255.255'));
  AssertTrue(IsPrivateIPv4('127.0.0.1'));
  AssertTrue(IsPrivateIPv4('169.254.3.4'));
  AssertFalse(IsPrivateIPv4('172.32.0.1'));
  AssertFalse(IsPrivateIPv4('192.169.1.1'));
  AssertFalse(IsPrivateIPv4('8.8.8.8'));
  AssertFalse(IsPrivateIPv4('192.168.1'));
  AssertFalse(IsPrivateIPv4('192.168.1.256'));
  AssertFalse(IsPrivateIPv4('192.168.1.20.'));
  AssertFalse(IsPrivateIPv4(''));
  AssertTrue(HostAllowed('192.168.1.20:8080', 'MUSICPC'));
  AssertTrue(HostAllowed('musicpc:8080', 'MUSICPC'));
  AssertTrue(HostAllowed('localhost', ''));
  AssertFalse(HostAllowed('example.com', 'MUSICPC'));
  AssertFalse(HostAllowed('192.168.1.20.example.com:8080', 'MUSICPC'));
  AssertFalse(HostAllowed('192.168.1.20:80x', 'MUSICPC'));
  AssertFalse(HostAllowed('', ''));
end;

procedure TTestRemoteSite.ThePageIsHandedOut;
var
  A: TSiteAnswer;
begin
  A := Ask('GET / HTTP/1.1' + CRLF + HOST + CRLF);
  AssertEquals('HTTP/1.1 200 OK', Copy(A.Data, 1, 15));
  AssertTrue(Pos(CRLF + CRLF + PAGE, A.Data) > 0);
  AssertTrue(Pos('Content-Length: ' + IntToStr(Length(PAGE)) + CRLF, A.Data) > 0);
  AssertTrue(Pos('X-Frame-Options: DENY', A.Data) > 0);
  AssertTrue(Pos('Content-Security-Policy: default-src ''none''', A.Data) > 0);
  AssertFalse(A.Upgrade);
  { nothing else is there, and nothing of the PC's files }
  AssertEquals('HTTP/1.1 404', Copy(Ask('GET /../AulumicNS.ini HTTP/1.1' + CRLF + HOST + CRLF).Data, 1, 12));
  AssertEquals('HTTP/1.1 404', Copy(Ask('GET /favicon.ico HTTP/1.1' + CRLF + HOST + CRLF).Data, 1, 12));
  AssertEquals('HTTP/1.1 405', Copy(Ask('DELETE / HTTP/1.1' + CRLF + HOST + CRLF).Data, 1, 12));
  { a device that is not let in is not told the PC's name }
  A := Ask('GET /api/hello HTTP/1.1' + CRLF + HOST + CRLF);
  AssertTrue(Pos('{"paired":false,"wait":0}', A.Data) > 0);
  AssertEquals(0, Pos('MUSICPC', A.Data));
end;

procedure TTestRemoteSite.ARequestForAnotherHostIsRefused;
begin
  AssertEquals('HTTP/1.1 403', Copy(Ask('GET / HTTP/1.1' + CRLF + 'Host: evil.example' + CRLF + CRLF).Data, 1, 12));
  AssertEquals('HTTP/1.1 403', Copy(Ask('GET / HTTP/1.1' + CRLF + CRLF).Data, 1, 12));
  AssertEquals('HTTP/1.1 403', Copy(Ask('POST /api/pair HTTP/1.1' + CRLF + 'Host: evil.example' + CRLF
    + 'Content-Length: 11' + CRLF + CRLF + 'code=135790').Data, 1, 12));
  AssertEquals(0, Length(FAccess.Devices));
end;

procedure TTestRemoteSite.ADeviceThatIsNotLetInGetsNoSocket;
var
  A: TSiteAnswer;
begin
  A := Ask('GET /ws HTTP/1.1' + CRLF + HOST + 'Upgrade: websocket' + CRLF + 'Sec-WebSocket-Version: 13' + CRLF
    + 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' + CRLF + CRLF);
  AssertEquals('HTTP/1.1 401', Copy(A.Data, 1, 12));
  AssertFalse(A.Upgrade);
  A := Ask('GET /ws HTTP/1.1' + CRLF + HOST + 'Cookie: aulumic_key=' + StringOfChar('a', 64) + CRLF
    + 'Upgrade: websocket' + CRLF + 'Sec-WebSocket-Version: 13' + CRLF
    + 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' + CRLF + CRLF);
  AssertEquals('HTTP/1.1 401', Copy(A.Data, 1, 12));
end;

procedure TTestRemoteSite.PairingSetsACookieTheScriptCannotRead;
var
  A: TSiteAnswer;
begin
  A := Ask('POST /api/pair HTTP/1.1' + CRLF + HOST + 'Content-Length: 11' + CRLF + CRLF + 'code=000000');
  AssertEquals('HTTP/1.1 403', Copy(A.Data, 1, 12));
  AssertEquals(0, Pos('Set-Cookie', A.Data));
  A := Ask('POST /api/pair HTTP/1.1' + CRLF + HOST + 'Content-Length: 31' + CRLF + CRLF + 'code=135790&name=%3Cb%3EPhone+1');
  AssertEquals('HTTP/1.1 200', Copy(A.Data, 1, 12));
  AssertTrue(Pos('Set-Cookie: aulumic_key=', A.Data) > 0);
  AssertTrue(Pos('; HttpOnly; SameSite=Strict', A.Data) > 0);
  AssertTrue(Pos('{"ok":true,"pc":"MUSICPC"}', A.Data) > 0);
  AssertEquals(1, Length(FAccess.Devices));
  AssertEquals('<b>Phone 1', FAccess.Devices[0].Name);
  { asking is not pairing }
  AssertEquals('HTTP/1.1 405', Copy(Ask('GET /api/pair?code=135790 HTTP/1.1' + CRLF + HOST + CRLF).Data, 1, 12));
  AssertEquals(1, Length(FAccess.Devices));
end;

procedure TTestRemoteSite.PairingFromAnotherSitesPageIsRefused;
var
  A: TSiteAnswer;
begin
  A := Ask('POST /api/pair HTTP/1.1' + CRLF + HOST + 'Origin: http://evil.example' + CRLF
    + 'Content-Length: 11' + CRLF + CRLF + 'code=135790');
  AssertEquals('HTTP/1.1 403', Copy(A.Data, 1, 12));
  AssertEquals(0, Length(FAccess.Devices));
end;

procedure TTestRemoteSite.ALetInDeviceGetsItsSocket;
var
  A: TSiteAnswer;
  Cookie: string;
begin
  Cookie := PairedCookie;
  A := Ask('GET /api/hello HTTP/1.1' + CRLF + HOST + Cookie + CRLF);
  AssertTrue(Pos('{"paired":true,"pc":"MUSICPC"}', A.Data) > 0);
  A := Ask('GET /ws HTTP/1.1' + CRLF + HOST + Cookie + 'Origin: http://192.168.1.20:8080' + CRLF
    + 'Upgrade: websocket' + CRLF + 'Connection: Upgrade' + CRLF + 'Sec-WebSocket-Version: 13' + CRLF
    + 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' + CRLF + CRLF);
  AssertEquals('HTTP/1.1 101 Switching Protocols' + CRLF, Copy(A.Data, 1, 34));
  AssertTrue(Pos('Sec-WebSocket-Accept: s3pPLMBiTxaQ9kYGzzhZRbK+xOo=' + CRLF + CRLF, A.Data) > 0);
  AssertTrue(A.Upgrade);
  AssertEquals(FAccess.Devices[0].Id, A.DeviceId);
  AssertEquals('{"t":"hello","pc":"MUSICPC","page":"' + FSite.PageMark + '"}', FSite.HelloMessage);
  { not from another site's page, and not without the lines of a WebSocket }
  A := Ask('GET /ws HTTP/1.1' + CRLF + HOST + Cookie + 'Origin: http://evil.example' + CRLF
    + 'Upgrade: websocket' + CRLF + 'Sec-WebSocket-Version: 13' + CRLF
    + 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' + CRLF + CRLF);
  AssertEquals('HTTP/1.1 403', Copy(A.Data, 1, 12));
  A := Ask('GET /ws HTTP/1.1' + CRLF + HOST + Cookie + CRLF);
  AssertEquals('HTTP/1.1 400', Copy(A.Data, 1, 12));
  AssertFalse(A.Upgrade);
end;

{ a let-in device hears which program answers: its version and when it was
  built, each only when it is known }
procedure TTestRemoteSite.TheHelloNamesTheProgram;
var
  Other: TRemoteSite;
begin
  AssertEquals('{"t":"hello","pc":"MUSICPC","page":"' + FSite.PageMark + '"}', FSite.HelloMessage);
  FSite.AppVersion := '1.2.3.4';
  AssertEquals('{"t":"hello","pc":"MUSICPC","ver":"1.2.3.4","page":"' + FSite.PageMark + '"}', FSite.HelloMessage);
  FSite.AppBuilt := '2026-01-02 03:04';
  AssertEquals('{"t":"hello","pc":"MUSICPC","ver":"1.2.3.4","built":"2026-01-02 03:04","page":"' + FSite.PageMark + '"}', FSite.HelloMessage);
  { a text is given as JSON, whatever it holds }
  FSite.AppVersion := 'a"b';
  FSite.AppBuilt := '';
  AssertEquals('{"t":"hello","pc":"MUSICPC","ver":"a\"b","page":"' + FSite.PageMark + '"}', FSite.HelloMessage);
  { the page's mark: twelve hex digits, the same for the same page, another
    for another page }
  AssertEquals(12, Length(FSite.PageMark));
  Other := TRemoteSite.Create(FAccess, PAGE, 'MUSICPC');
  try
    AssertEquals(FSite.PageMark, Other.PageMark);
  finally
    Other.Free;
  end;
  Other := TRemoteSite.Create(FAccess, PAGE + ' ', 'MUSICPC');
  try
    AssertTrue(Other.PageMark <> FSite.PageMark);
  finally
    Other.Free;
  end;
  Other := TRemoteSite.Create(FAccess, '', 'MUSICPC');
  try
    AssertEquals('{"t":"hello","pc":"MUSICPC"}', Other.HelloMessage);
  finally
    Other.Free;
  end;
end;

procedure TTestRemoteSite.ARemovedDeviceGetsNoSocket;
var
  A: TSiteAnswer;
  Cookie: string;
begin
  Cookie := PairedCookie;
  FAccess.Remove(FAccess.Devices[0].Id);
  A := Ask('GET /ws HTTP/1.1' + CRLF + HOST + Cookie + 'Upgrade: websocket' + CRLF + 'Sec-WebSocket-Version: 13' + CRLF
    + 'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==' + CRLF + CRLF);
  AssertEquals('HTTP/1.1 401', Copy(A.Data, 1, 12));
  A := Ask('GET /api/hello HTTP/1.1' + CRLF + HOST + Cookie + CRLF);
  AssertTrue(Pos('"paired":false', A.Data) > 0);
end;

procedure TTestRemoteSite.ACommandOfADeviceReachesTheLink;
var
  Cmds: TRemoteCommands;
  S: string;
  I: Integer;
begin
  AssertTrue(FSite.HandleMessage('next'));
  AssertTrue(FSite.HandleMessage('volume 250'));
  AssertFalse(FSite.HandleMessage('quit'));
  AssertFalse(FSite.HandleMessage(''));
  AssertFalse(FSite.HandleMessage('{"t":"next"}'));
  Cmds := FLink.Take;
  AssertEquals(2, Length(Cmds));
  AssertTrue(Cmds[0].Kind = rcNext);
  AssertTrue(Cmds[1].Kind = rcVolume);
  AssertEquals(250, Cmds[1].Value);
  { the longest command, a selection of as many rows as there may be }
  S := 'lsel 2 999999999 23 999999999';
  for I := 1 to REMOTE_SELECT_MAX do S := S + ' ' + IntToStr(REMOTE_NUMBER_MAX - REMOTE_SELECT_MAX + I);
  AssertTrue('a frame takes it', Length(S) <= WS_MAX_PAYLOAD);
  AssertTrue(FSite.HandleMessage(S, 3));
  AssertFalse(FSite.HandleMessage(S + ' 5', 3));
  Cmds := FLink.Take;
  AssertEquals(1, Length(Cmds));
  AssertTrue(Cmds[0].Kind = rcLibSome);
  AssertEquals(REMOTE_SELECT_MAX, Length(Cmds[0].Rows));
  AssertEquals(3, Cmds[0].Conn);
end;

procedure TTestRemoteSite.TheCoverIsForLetInDevicesOnly;
const
  JPEG = #$FF#$D8'made-up picture'#$FF#$D9;
var
  A: TSiteAnswer;
  Cookie: string;
begin
  FLink.SetCover(JPEG);
  AssertEquals('HTTP/1.1 401', Copy(Ask('GET /cover?id=1 HTTP/1.1' + CRLF + HOST + CRLF).Data, 1, 12));
  AssertEquals('HTTP/1.1 401', Copy(Ask('GET /cover HTTP/1.1' + CRLF + HOST + 'Cookie: aulumic_key='
    + StringOfChar('a', 64) + CRLF + CRLF).Data, 1, 12));
  Cookie := PairedCookie;
  A := Ask('GET /cover?id=1 HTTP/1.1' + CRLF + HOST + Cookie + CRLF);
  AssertEquals('HTTP/1.1 200', Copy(A.Data, 1, 12));
  AssertTrue(Pos('Content-Type: image/jpeg' + CRLF, A.Data) > 0);
  AssertTrue(Pos(CRLF + CRLF + JPEG, A.Data) > 0);
  AssertFalse(A.Upgrade);
  { no picture: nothing to hand out }
  FLink.SetCover('');
  AssertEquals('HTTP/1.1 404', Copy(Ask('GET /cover?id=1 HTTP/1.1' + CRLF + HOST + Cookie + CRLF).Data, 1, 12));
  { a removed device gets none }
  FLink.SetCover(JPEG);
  FAccess.Remove(FAccess.Devices[0].Id);
  AssertEquals('HTTP/1.1 401', Copy(Ask('GET /cover?id=2 HTTP/1.1' + CRLF + HOST + Cookie + CRLF).Data, 1, 12));
end;

procedure TTestRemoteSite.TheStateIsHandedOutAsItWasSet;
var
  V, V2: Integer;
  N: TRemoteNow;
  Site: TRemoteSite;
begin
  AssertEquals('', FSite.StateMessage(V));
  AssertEquals(0, FSite.StateVersion);
  N := Default(TRemoteNow);
  N.HasTrack := True;
  N.Title := 'Blue Hour';
  FLink.SetState(RemoteStateJson(N));
  AssertEquals(RemoteStateJson(N), FSite.StateMessage(V));
  AssertEquals(V, FSite.StateVersion);
  N.Playing := True;
  FLink.SetState(RemoteStateJson(N));
  AssertTrue(Pos('"playing":true', FSite.StateMessage(V2)) > 0);
  AssertTrue(V2 <> V);
  { a site without a player takes no command and has no state }
  Site := TRemoteSite.Create(FAccess, PAGE, 'MUSICPC');
  try
    AssertFalse(Site.HandleMessage('next'));
    AssertEquals('', Site.StateMessage(V));
  finally
    Site.Free;
  end;
end;

{ ---- TTestRemoteLink ---- }

procedure TTestRemoteLink.TheCommandsAreAFewFixedWords;
var
  C: TRemoteCommand;
begin
  AssertTrue(ParseRemoteCommand('playpause', C)); AssertTrue(C.Kind = rcPlayPause);
  AssertTrue(ParseRemoteCommand('next', C)); AssertTrue(C.Kind = rcNext);
  AssertTrue(ParseRemoteCommand('prev', C)); AssertTrue(C.Kind = rcPrev);
  AssertTrue(ParseRemoteCommand('heart', C)); AssertTrue(C.Kind = rcHeart);
  AssertTrue(ParseRemoteCommand('seek 0', C)); AssertTrue(C.Kind = rcSeek); AssertEquals(0, C.Value);
  AssertTrue(ParseRemoteCommand('seek 1000', C)); AssertEquals(1000, C.Value);
  AssertTrue(ParseRemoteCommand('volume 620', C)); AssertTrue(C.Kind = rcVolume); AssertEquals(620, C.Value);
  AssertTrue(ParseRemoteCommand('rate 5', C)); AssertTrue(C.Kind = rcRate); AssertEquals(5, C.Value);
  AssertTrue(ParseRemoteCommand('rate 0', C)); AssertEquals(0, C.Value);
  AssertTrue(ParseRemoteCommand('rate 0005', C)); AssertEquals(5, C.Value);
  { the lists }
  AssertTrue(ParseRemoteCommand('queue 0', C)); AssertTrue(C.Kind = rcQueueRows); AssertEquals(0, C.Value);
  AssertTrue(ParseRemoteCommand('queue 44900', C)); AssertEquals(44900, C.Value);
  AssertTrue(ParseRemoteCommand('lists', C)); AssertTrue(C.Kind = rcLists);
  AssertTrue(ParseRemoteCommand('pl 3 2 100', C)); AssertTrue(C.Kind = rcListRows);
  AssertEquals(3, C.Value); AssertEquals(2, C.Value2); AssertEquals(100, C.Value3);
  AssertTrue(ParseRemoteCommand('qplay 123456789', C)); AssertTrue(C.Kind = rcQueuePlay); AssertEquals(123456789, C.Value);
  AssertTrue(ParseRemoteCommand('qremove 7', C)); AssertTrue(C.Kind = rcQueueRemove); AssertEquals(7, C.Value);
  AssertTrue(ParseRemoteCommand('pplay 999999999 999999999 999999999', C)); AssertTrue(C.Kind = rcListPlay);
  AssertEquals(REMOTE_NUMBER_MAX, C.Value3);
  AssertEquals(0, C.Conn);
end;

procedure TTestRemoteLink.WhatIsNoCommandIsRefused;
const
  BAD: array[0..21] of string = ('', ' ', 'Next', 'next ', 'next 1', ' next', 'stop', 'seek', 'seek ', 'seek 1001',
    'seek -1', 'seek +1', 'seek 1.5', 'seek 1 2', 'seek  1', 'volume 1001', 'volume 00620', 'rate 6', 'rate x',
    'rate 5 ', 'heart 1', 'playpause playpause');
  BAD_LISTS: array[0..11] of string = ('queue', 'queue -1', 'queue 1234567890', 'lists 1', 'lists ', 'pl 1 2',
    'pl 1 2 3 4', 'pl 1  2 3', 'qplay', 'qremove x', 'pplay 1 2', 'Queue 0');
var
  C: TRemoteCommand;
  I: Integer;
begin
  for I := Low(BAD) to High(BAD) do
    AssertFalse('"' + BAD[I] + '"', ParseRemoteCommand(BAD[I], C));
  for I := Low(BAD_LISTS) to High(BAD_LISTS) do
    AssertFalse('"' + BAD_LISTS[I] + '"', ParseRemoteCommand(BAD_LISTS[I], C));
  AssertFalse(ParseRemoteCommand('seek 1' + StringOfChar(' ', REMOTE_COMMAND_MAX), C));
  AssertFalse(ParseRemoteCommand(StringOfChar('9', 100000), C));
  AssertFalse(ParseRemoteCommand('volume 99999999999999999999', C));
  AssertFalse(ParseRemoteCommand('next'#0, C));
end;

procedure TTestRemoteLink.DamagedCommandsRaiseNothing;
const
  GOOD: array[0..11] of string = ('playpause', 'seek 500', 'volume 1000', 'rate 3', 'pl 12 3 400', 'qremove 99',
    'lfind 5 tide and more', 'lrows 12 9 300', 'preset 3 2', 'shuffle 2', 'lsel 2 12 1 9 3 5 8 13 21', 'qsel 4 7 19 23');
var
  Seed: Cardinal;
  Round, I, N: Integer;
  Buf: string;
  C: TRemoteCommand;
  Link: TRemoteLink;

  function Next(AMax: Integer): Integer;
  begin
    { the same damage at every run }
    Seed := Cardinal((QWord(Seed) * 1103515245 + 12345) and $FFFFFFFF);
    Result := Integer((Seed shr 16) mod Cardinal(AMax));
  end;

begin
  Seed := 4122026;
  Link := TRemoteLink.Create;
  try
    for Round := 1 to 4000 do
    begin
      if Next(2) = 0 then
      begin
        Buf := GOOD[Next(12)];
        for I := 1 to 1 + Next(3) do Buf[1 + Next(Length(Buf))] := Chr(Next(256));
      end
      else
      begin
        N := Next(60);
        SetLength(Buf, N);
        for I := 1 to N do Buf[I] := Chr(Next(256));
      end;
      if ParseRemoteCommand(Buf, C) then
      begin
        AssertTrue(Length(Buf) <= REMOTE_COMMAND_MAX + REMOTE_SEARCH_MAX);
        AssertTrue(Length(C.Text) <= REMOTE_SEARCH_MAX);
        AssertTrue((C.Value >= 0) and (C.Value <= REMOTE_NUMBER_MAX));
        AssertTrue((C.Value2 >= 0) and (C.Value2 <= REMOTE_NUMBER_MAX));
        AssertTrue((C.Value3 >= 0) and (C.Value3 <= REMOTE_NUMBER_MAX));
        if C.Kind in [rcSeek, rcVolume] then AssertTrue(C.Value <= 1000);
        if C.Kind in [rcReplayGain, rcShuffle, rcRepeat] then AssertTrue(C.Value <= 2);
        if C.Kind in [rcTone, rcStopAfter] then AssertTrue(C.Value <= 1);
        if C.Kind = rcRate then AssertTrue(C.Value <= REMOTE_RATING_MAX);
        { rows only with the two commands that take them: a few, each a
          place or an entry, each larger than the one before }
        if C.Kind in [rcLibSome, rcQueueRemoveSome] then
          AssertTrue((Length(C.Rows) >= 1) and (Length(C.Rows) <= REMOTE_SELECT_MAX))
        else
          AssertEquals(0, Length(C.Rows));
        for I := 0 to High(C.Rows) do
        begin
          AssertTrue((C.Rows[I] >= 0) and (C.Rows[I] <= REMOTE_NUMBER_MAX));
          if I > 0 then AssertTrue(C.Rows[I] > C.Rows[I - 1]);
        end;
        if C.Kind = rcLibSome then AssertTrue(C.Value3 <= REMOTE_SELECT_ADD);
        Link.Push(C);
      end;
    end;
    AssertTrue(Length(Link.Take) <= REMOTE_QUEUE_MAX);
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.TheStateIsSafeJson;
var
  N: TRemoteNow;
  S: string;
begin
  N := Default(TRemoteNow);
  AssertEquals('{"t":"state","track":false,"playing":false,"title":"","artist":"","album":"","source":"","path":"",'
    + '"signal":0,"rating":0,"fav":false,"pos":0,"dur":0,"vol":0,"muted":false,"volfixed":false,"cover":0,'
    + '"qver":0,"qpos":0,"qnext":0,"qcount":0,"qsec":0,"qname":"","qauto":false,"lver":0,'
    + '"libver":0,"canadd":false,"cannext":false,"tone":false,"tonedsd":false,"preset":"","presets":[],"pver":0,"eq":0,"eqname":"","eqver":0,'
    + '"rg":0,"shuffle":0,"repeat":0,"stopafter":false}',
    RemoteStateJson(N));
  N.HasTrack := True;
  N.Playing := True;
  N.Title := 'Concerto "Tide"\</script>' + #10 + 'x';
  N.Artist := 'A';
  N.Album := 'B';
  N.Source := 'DSD  •  DSD64';
  N.SignalLine := 'DSD to PCM: 705.6 kHz';
  N.Signal := REMOTE_SIGNAL_CHANGED;
  N.Rating := 4;
  N.Favourite := True;
  N.PosSec := 61;
  N.DurSec := 400;
  N.Volume := 620;
  N.VolumeFixed := True;
  N.CoverId := 7;
  S := RemoteStateJson(N);
  AssertTrue(Pos('"title":' + JsonStr(N.Title) + ',', S) > 0);
  AssertEquals(0, Pos(#10, S));
  AssertTrue(Pos('"source":' + JsonStr(N.Source) + ',"path":"DSD to PCM: 705.6 kHz","signal":2,', S) > 0);
  AssertTrue(Pos('"signal":2,"rating":4,"fav":true,"pos":61,"dur":400,"vol":620,"muted":false,"volfixed":true,"cover":7,', S) > 0);
end;

procedure TTestRemoteLink.ADraggedSliderLeavesOneCommand;
var
  Link: TRemoteLink;
  C: TRemoteCommand;
  Cmds: TRemoteCommands;
  I: Integer;
begin
  Link := TRemoteLink.Create;
  try
    C.Kind := rcNext; C.Value := 0;
    AssertTrue(Link.Push(C));
    for I := 1 to 500 do
    begin
      C.Kind := rcVolume; C.Value := I;
      AssertTrue(Link.Push(C));
      C.Kind := rcSeek; C.Value := 1000 - I;
      AssertTrue(Link.Push(C));
    end;
    C.Kind := rcNext; C.Value := 0;
    AssertTrue(Link.Push(C));
    Cmds := Link.Take;
    AssertEquals(4, Length(Cmds));
    AssertTrue(Cmds[0].Kind = rcNext);
    AssertTrue(Cmds[1].Kind = rcVolume); AssertEquals(500, Cmds[1].Value);
    AssertTrue(Cmds[2].Kind = rcSeek); AssertEquals(500, Cmds[2].Value);
    AssertTrue(Cmds[3].Kind = rcNext);
    AssertEquals(0, Length(Link.Take));
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.TheQueueHasALimit;
var
  Link: TRemoteLink;
  C: TRemoteCommand;
  I: Integer;
begin
  Link := TRemoteLink.Create;
  try
    C.Kind := rcNext; C.Value := 0;
    for I := 1 to REMOTE_QUEUE_MAX do AssertTrue(Link.Push(C));
    AssertFalse(Link.Push(C));
    { a slider's value still finds its place when one of its kind waits, and none when the queue is full }
    C.Kind := rcVolume; C.Value := 10;
    AssertFalse(Link.Push(C));
    AssertEquals(REMOTE_QUEUE_MAX, Length(Link.Take));
    AssertTrue(Link.Push(C));
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.TheVersionCountsOnlyChanges;
var
  Link: TRemoteLink;
  V: Integer;
begin
  Link := TRemoteLink.Create;
  try
    AssertEquals('', Link.State(V));
    AssertEquals(0, V);
    AssertTrue(Link.SetState('{"a":1}'));
    AssertFalse(Link.SetState('{"a":1}'));
    AssertEquals(1, Link.StateVersion);
    AssertTrue(Link.SetState('{"a":2}'));
    AssertEquals('{"a":2}', Link.State(V));
    AssertEquals(2, V);
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.EveryCoverHasItsOwnNumber;
var
  Link: TRemoteLink;
  A, B: Integer;
begin
  Link := TRemoteLink.Create;
  try
    AssertEquals(0, Link.CoverId);
    AssertEquals('', Link.Cover);
    A := Link.SetCover('one');
    AssertTrue(A > 0);
    AssertEquals(A, Link.CoverId);
    AssertEquals(0, Link.SetCover(''));
    AssertEquals('', Link.Cover);
    B := Link.SetCover('two');
    AssertTrue((B > 0) and (B <> A));
    AssertEquals('two', Link.Cover);
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.AQuestionIsAskedOnce;
var
  Link: TRemoteLink;
  C: TRemoteCommand;
  Cmds: TRemoteCommands;
begin
  Link := TRemoteLink.Create;
  try
    C := Default(TRemoteCommand);
    C.Kind := rcQueueRows;
    C.Conn := 1;
    AssertTrue(Link.Push(C));
    AssertTrue(Link.Push(C));            // the same again: one
    C.Value := 100;
    AssertTrue(Link.Push(C));            // another piece
    C.Conn := 2;
    AssertTrue(Link.Push(C));            // another device
    C.Kind := rcListRows;
    C.Value := 1; C.Value2 := 0; C.Value3 := 0;
    AssertTrue(Link.Push(C));
    C.Value3 := 100;
    AssertTrue(Link.Push(C));
    AssertTrue(Link.Push(C));
    Cmds := Link.Take;
    AssertEquals(5, Length(Cmds));
    AssertEquals(1, Cmds[0].Conn);
    AssertEquals(100, Cmds[1].Value);
    AssertEquals(2, Cmds[2].Conn);
    AssertEquals(100, Cmds[4].Value3);
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.AnswersGoToTheirConnection;
var
  Link: TRemoteLink;
  R: TRemoteReplies;
  I: Integer;
begin
  Link := TRemoteLink.Create;
  try
    AssertEquals(0, Length(Link.TakeReplies));
    AssertFalse('no connection, no answer', Link.Reply(0, 'x'));
    AssertTrue(Link.Reply(5, 'five'));
    AssertTrue(Link.Reply(3, 'three'));
    R := Link.TakeReplies;
    AssertEquals(2, Length(R));
    AssertEquals(5, R[0].Conn);
    AssertEquals('five', R[0].Text);
    AssertEquals(3, R[1].Conn);
    AssertEquals(0, Length(Link.TakeReplies));
    for I := 1 to REMOTE_REPLIES_MAX do AssertTrue(Link.Reply(1, 'r'));
    AssertFalse(Link.Reply(1, 'one too many'));
    AssertEquals(REMOTE_REPLIES_MAX, Length(Link.TakeReplies));
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteSite.AQuestionNeedsAConnection;
var
  Cmds: TRemoteCommands;
begin
  AssertFalse('a question with nowhere to answer', FSite.HandleMessage('lists'));
  AssertFalse(FSite.HandleMessage('queue 0', 0));
  AssertTrue(FSite.HandleMessage('lists', 3));
  AssertTrue(FSite.HandleMessage('pl 2 1 0', 4));
  AssertTrue('a command needs none', FSite.HandleMessage('qremove 12'));
  Cmds := FLink.Take;
  AssertEquals(3, Length(Cmds));
  AssertTrue(Cmds[0].Kind = rcLists);
  AssertEquals(3, Cmds[0].Conn);
  AssertEquals(4, Cmds[1].Conn);
  AssertTrue(Cmds[2].Kind = rcQueueRemove);
  AssertEquals(12, Cmds[2].Value);
  { the answers come back to the site's server, in their order }
  FLink.Reply(4, 'b');
  FLink.Reply(3, 'a');
  AssertEquals(2, Length(FSite.TakeReplies));
end;

{ ---- TTestRemoteLists ---- }

function TTestRemoteLists.Rows(N: Integer): TRemoteRows;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, N);
  for I := 0 to N - 1 do
  begin
    Result[I].Id := 1000 + I;
    Result[I].Title := 'T' + IntToStr(I);
    Result[I].Sub := 'S' + IntToStr(I);
    Result[I].Seconds := I;
    Result[I].Path := 'C:\never\sent\' + IntToStr(I) + '.flac';
  end;
end;

{ rows of albums: ASizes tracks each, album I by "Artist I" }
function AlbumRows(const ASizes: array of Integer): TRemoteRows;
var
  A, I, N: Integer;
begin
  Result := nil;
  N := 0;
  for A := 0 to High(ASizes) do
    for I := 1 to ASizes[A] do
    begin
      SetLength(Result, N + 1);
      Result[N] := Default(TRemoteRow);
      Result[N].Id := N + 1;
      Result[N].Title := 'T' + IntToStr(N);
      Result[N].Artist := 'Artist ' + IntToStr(A);
      Result[N].AlbumArtist := 'Artist ' + IntToStr(A);
      Result[N].Album := 'Album ' + IntToStr(A);
      Result[N].Sub := RemoteSubText(Result[N].Artist, Result[N].Album);
      Result[N].AlbumKey := 'key' + IntToStr(A);
      Result[N].Hash := 'unknown_album';
      Inc(N);
    end;
end;

procedure TTestRemoteLists.TheQueueHasItsAlbums;
var
  R: TRemoteRows;
  G: TRemoteGroups;
  S: string;
begin
  R := AlbumRows([3, 1, 4]);
  R[5].Artist := 'A guest';                 // one track of the last album by someone else
  R[4].Hash := '..\..\secret';              // no name of a cover: never sent
  G := RemoteMarkGroups(R);
  AssertEquals(3, Length(G));
  AssertEquals(0, G[0].Start);
  AssertEquals(3, G[1].Start);
  AssertEquals(4, G[2].Start);
  AssertEquals('Album 2', G[2].Album);
  AssertEquals('Artist 2', G[2].Artist);
  AssertEquals('unknown_album', G[0].Hash);
  AssertEquals('', G[2].Hash);
  { under a heading a row names its artist only when the heading does not }
  AssertEquals('', R[0].Under);
  AssertEquals('', R[4].Under);
  AssertEquals('A guest', R[5].Under);
  S := RemoteQueueJson(1, 0, R);
  AssertTrue(Pos('[1,"T0",' + JsonStr(R[0].Sub) + ',0,"","01"]', S) > 0);
  AssertTrue(Pos('[6,"T5",' + JsonStr(R[5].Sub) + ',0,"A guest","02"]', S) > 0);
  { the same album again later is a group of its own }
  R := AlbumRows([2, 2, 2]);
  R[4].AlbumKey := 'key0';
  R[5].AlbumKey := 'key0';
  AssertEquals(3, Length(RemoteMarkGroups(R)));
  { a row without an album key never joins its neighbour }
  R := AlbumRows([6, 6]);
  R[1].AlbumKey := '';
  R[2].AlbumKey := '';
  G := RemoteMarkGroups(R);
  AssertEquals(5, Length(G));
  AssertEquals(2, G[2].Start);
  { no album artist: the artist all tracks share, else none - and then every
    row names its own }
  R := AlbumRows([3]);
  R[0].AlbumArtist := ''; R[1].AlbumArtist := ''; R[2].AlbumArtist := '';
  G := RemoteMarkGroups(R);
  AssertEquals('Artist 0', G[0].Artist);
  R[1].Artist := 'Another';
  G := RemoteMarkGroups(R);
  AssertEquals('', G[0].Artist);
  AssertEquals('Artist 0', R[0].Under);
  AssertEquals('Another', R[1].Under);
end;

procedure TTestRemoteLists.AQueueOfSingleTracksHasNoAlbums;
var
  R: TRemoteRows;
begin
  R := nil;
  AssertEquals(0, Length(RemoteMarkGroups(R)));
  { more headings than half the tracks: a flat list }
  R := AlbumRows([1, 1, 1, 2]);
  R[4].Artist := 'A guest';
  AssertEquals(0, Length(RemoteMarkGroups(R)));
  AssertEquals('', R[4].Under);
  R := AlbumRows([1]);
  AssertEquals(0, Length(RemoteMarkGroups(R)));
  { exactly two tracks to a heading still has them }
  R := AlbumRows([1, 3]);
  AssertEquals(2, Length(RemoteMarkGroups(R)));
  { a mark of an earlier grouping does not stay }
  R := AlbumRows([2, 2]);
  R[1].Artist := 'A guest';
  RemoteMarkGroups(R);
  AssertEquals('A guest', R[1].Under);
  R[1].AlbumKey := '';
  R[2].AlbumKey := 'x';
  R[3].AlbumKey := 'y';
  AssertEquals(0, Length(RemoteMarkGroups(R)));
  AssertEquals('', R[1].Under);
end;

procedure TTestRemoteLists.TheAlbumsGoOutInPieces;
var
  Sizes: array of Integer;
  R: TRemoteRows;
  G: TRemoteGroups;
  S: string;
  I: Integer;
  C: TRemoteCommand;
begin
  R := AlbumRows([2, 3]);
  G := RemoteMarkGroups(R);
  AssertEquals('{"t":"qgroups","ver":7,"from":0,"count":2,"rows":5,"groups":[[0,"Album 0","Artist 0","unknown_album"],'
    + '[2,"Album 1","Artist 1","unknown_album"]]}', RemoteGroupsJson(7, 0, 5, G));
  AssertEquals('{"t":"qgroups","ver":7,"from":0,"count":0,"rows":4,"groups":[]}', RemoteGroupsJson(7, 0, 4, nil));
  Sizes := nil;
  SetLength(Sizes, REMOTE_GROUPS_PAGE + 20);
  for I := 0 to High(Sizes) do Sizes[I] := 2;
  R := AlbumRows(Sizes);
  R[0].Album := 'Concerto "Tide"\</script>';
  G := RemoteMarkGroups(R);
  AssertEquals(REMOTE_GROUPS_PAGE + 20, Length(G));
  S := RemoteGroupsJson(3, 0, Length(R), G);
  AssertTrue(Pos('"count":' + IntToStr(REMOTE_GROUPS_PAGE + 20) + ',', S) > 0);
  AssertTrue(Pos(JsonStr(R[0].Album), S) > 0);
  AssertTrue(Pos('"Album ' + IntToStr(REMOTE_GROUPS_PAGE - 1) + '"', S) > 0);
  AssertEquals(0, Pos('"Album ' + IntToStr(REMOTE_GROUPS_PAGE) + '"', S));
  S := RemoteGroupsJson(3, REMOTE_GROUPS_PAGE, Length(R), G);
  AssertTrue(Pos('"from":' + IntToStr(REMOTE_GROUPS_PAGE) + ',', S) > 0);
  AssertTrue(Pos('[[' + IntToStr(REMOTE_GROUPS_PAGE * 2) + ',"Album ' + IntToStr(REMOTE_GROUPS_PAGE) + '"', S) > 0);
  AssertTrue(Pos('"groups":[]', RemoteGroupsJson(3, REMOTE_GROUPS_PAGE * 5, Length(R), G)) > 0);
  AssertTrue(Pos('"from":0,', RemoteGroupsJson(3, -9, Length(R), G)) > 0);
  { the question }
  AssertTrue(ParseRemoteCommand('qgroups 0', C));
  AssertTrue(C.Kind = rcQueueGroups);
  AssertTrue(ParseRemoteCommand('qgroups 1500', C));
  AssertEquals(1500, C.Value);
  AssertFalse(ParseRemoteCommand('qgroups', C));
  AssertFalse(ParseRemoteCommand('qgroups -1', C));
  AssertFalse(ParseRemoteCommand('qgroups 1 2', C));
  AssertFalse(ParseRemoteCommand('qgroups 1234567890', C));
end;
procedure TTestRemoteLists.ATrackUnderAHeadingHasItsNumber;
var
  R: TRemoteRows;
  S: string;
begin
  { the number of the tags, with the disc in front in an album of several
    discs; a track without one gets its place under the heading }
  R := AlbumRows([4, 3]);
  R[0].TrackNum := 3;
  R[1].TrackNum := 12; R[1].DiscNum := 2;
  R[2].TrackNum := 104;
  R[5].TrackNum := 7;
  AssertEquals(2, Length(RemoteMarkGroups(R)));
  AssertEquals('03', R[0].No);
  AssertEquals('2-12', R[1].No);
  AssertEquals('104', R[2].No);
  AssertEquals('04', R[3].No);        // no number: the fourth under its heading
  AssertEquals('01', R[4].No);
  AssertEquals('07', R[5].No);
  AssertEquals('03', R[6].No);
  S := RemoteQueueJson(1, 0, R);
  AssertTrue(Pos(',0,"","2-12"]', S) > 0);
  { an album of one disc shows no disc }
  R := AlbumRows([3]);
  R[0].TrackNum := 1; R[0].DiscNum := 1;
  R[1].TrackNum := 2; R[1].DiscNum := 1;
  R[2].TrackNum := 3; R[2].DiscNum := 1;
  RemoteMarkGroups(R);
  AssertEquals('02', R[1].No);
  R[2].DiscNum := 2;
  RemoteMarkGroups(R);
  AssertEquals('1-02', R[1].No);
  AssertEquals('2-03', R[2].No);
  { a plain list has no such numbers, and its rows are as short as before }
  R := AlbumRows([1, 1, 1]);
  R[0].TrackNum := 5;
  AssertEquals(0, Length(RemoteMarkGroups(R)));
  AssertEquals('', R[0].No);
  S := RemoteQueueJson(1, 0, R);
  AssertTrue(Pos('[1,"T0",' + JsonStr(R[0].Sub) + ',0]', S) > 0);
  { a number of an earlier grouping does not stay }
  R := AlbumRows([2, 2]);
  RemoteMarkGroups(R);
  AssertEquals('02', R[1].No);
  R[0].AlbumKey := ''; R[1].AlbumKey := ''; R[2].AlbumKey := 'x';
  AssertEquals(0, Length(RemoteMarkGroups(R)));
  AssertEquals('', R[1].No);
end;
procedure TTestRemoteLists.TheSameQueueIsKnownAgain;
var
  R: TRemoteRows;
  Ids: array of Integer;
  Paths: array of string;
  I: Integer;
begin
  R := Rows(5);
  Ids := nil;
  Paths := nil;
  SetLength(Ids, 5);
  SetLength(Paths, 5);
  for I := 0 to 4 do
  begin
    Ids[I] := R[I].Id;
    Paths[I] := R[I].Path;
  end;
  { the play order built again with the same tracks in the same places }
  AssertTrue(RemoteSameQueue(Ids, Paths, R));
  { another order (a shuffle) }
  Ids[1] := R[2].Id; Paths[1] := R[2].Path;
  Ids[2] := R[1].Id; Paths[2] := R[1].Path;
  AssertFalse(RemoteSameQueue(Ids, Paths, R));
  Ids[1] := R[1].Id; Paths[1] := R[1].Path;
  Ids[2] := R[2].Id; Paths[2] := R[2].Path;
  AssertTrue(RemoteSameQueue(Ids, Paths, R));
  { the same file under another entry, another file under the same entry }
  Ids[3] := 77;
  AssertFalse(RemoteSameQueue(Ids, Paths, R));
  Ids[3] := R[3].Id;
  Paths[3] := 'C:\other.flac';
  AssertFalse(RemoteSameQueue(Ids, Paths, R));
  Paths[3] := R[3].Path;
  { a track more, a track less, lists that do not fit each other }
  SetLength(Ids, 4);
  SetLength(Paths, 4);
  AssertFalse(RemoteSameQueue(Ids, Paths, R));
  SetLength(Ids, 5);
  Ids[4] := R[4].Id;
  AssertFalse(RemoteSameQueue(Ids, Paths, R));
  SetLength(Paths, 5);
  Paths[4] := R[4].Path;
  AssertTrue(RemoteSameQueue(Ids, Paths, R));
  AssertFalse(RemoteSameQueue(Ids, Paths, nil));
  AssertTrue(RemoteSameQueue([], [], nil));
end;
procedure TTestRemoteLists.AFoundListIsOrderedByAlbum;
var
  R, M: TRemoteRows;
  I: Integer;
  S: string;
begin
  { album 0: T0 (track 2), T1 (track 1); album 1: T2 (3), T3 (disc 2, track 1), T4 (2) }
  R := AlbumRows([2, 3]);
  for I := 0 to 4 do R[I].Path := 'p' + IntToStr(I);
  R[0].TrackNum := 2;
  R[1].TrackNum := 1;
  R[2].TrackNum := 3;
  R[3].TrackNum := 1; R[3].DiscNum := 2;
  R[4].TrackNum := 2;
  { as a search finds them: in any order }
  M := nil;
  SetLength(M, 5);
  M[0] := R[4]; M[1] := R[1]; M[2] := R[2]; M[3] := R[0]; M[4] := R[3];
  RemoteSortFound(M);
  S := '';
  for I := 0 to 4 do S := S + M[I].Title + ' ';
  AssertEquals('T1 T0 T4 T2 T3 ', S);
  AssertEquals(2, Length(RemoteMarkGroups(M)));
  { tracks without a number: by their files }
  R := AlbumRows([3]);
  R[0].Path := 'c.flac'; R[1].Path := 'a.flac'; R[2].Path := 'b.flac';
  RemoteSortFound(R);
  AssertEquals('a.flac', R[0].Path);
  AssertEquals('c.flac', R[2].Path);
  { nothing, and one }
  M := nil;
  RemoteSortFound(M);
  AssertEquals(0, Length(M));
  R := AlbumRows([1]);
  RemoteSortFound(R);
  AssertEquals('T0', R[0].Title);
end;

procedure TTestRemoteLists.AnAlbumWithoutANameShowsItsFolder;
begin
  AssertEquals('Real', RemoteAlbumShown('Real', 'C:\Music\Tapes\', 'Unknown Album'));
  AssertEquals('Tapes', RemoteAlbumShown('', 'C:\Music\Tapes\', 'Unknown Album'));
  AssertEquals('Tapes', RemoteAlbumShown('  ', 'C:\Music\Tapes', 'Unknown Album'));
  AssertEquals('Tapes', RemoteAlbumShown('unknown album', 'C:\Music\Tapes\', 'Unknown Album'));
  AssertEquals('', RemoteAlbumShown('', '', 'Unknown Album'));
  AssertEquals('', RemoteAlbumShown('', 'C:\', 'Unknown Album'));
end;

procedure TTestRemoteLists.TheAlbumsOfAFoundListGoOut;
var
  R: TRemoteRows;
  G: TRemoteGroups;
  L: TRemoteLibRows;
  S: string;
  C: TRemoteCommand;
begin
  R := AlbumRows([2, 3]);
  G := RemoteMarkGroups(R);
  AssertEquals('{"t":"lgroups","lid":12,"view":4,"ver":7,"from":0,"count":2,"rows":5,"groups":[[0,"Album 0","Artist 0","unknown_album"],'
    + '[2,"Album 1","Artist 1","unknown_album"]]}', RemoteLibGroupsJson(12, 4, 7, 0, 5, G));
  AssertEquals('{"t":"lgroups","lid":3,"view":0,"ver":1,"from":0,"count":0,"rows":9,"groups":[]}',
    RemoteLibGroupsJson(3, 0, 1, 0, 9, nil));
  { a found track brings what it shows under a heading, only when there is something }
  L := nil;
  SetLength(L, 2);
  L[0].Kind := REMOTE_LIB_TRACK; L[0].Caption := 'T'; L[0].Sub := 'S'; L[0].Count := 1;
  L[1] := L[0];
  L[1].Under := 'A guest'; L[1].No := '03';
  S := RemoteLibJson(12, 0, 7, 0, 2, nil, 'tide', L);
  AssertTrue(Pos('[5,"T","S",0,1],[5,"T","S",0,1,"A guest","03"]', S) > 0);
  L[1].Under := '';
  AssertTrue(Pos('[5,"T","S",0,1,"","03"]', RemoteLibJson(12, 0, 7, 0, 2, nil, 'tide', L)) > 0);
  { the question: the list, the view, the first album }
  AssertTrue(ParseRemoteCommand('lgroups 12 0 500', C));
  AssertTrue(C.Kind = rcLibGroups);
  AssertEquals(12, C.Value);
  AssertEquals(0, C.Value2);
  AssertEquals(500, C.Value3);
  AssertFalse(ParseRemoteCommand('lgroups', C));
  AssertFalse(ParseRemoteCommand('lgroups 1 2', C));
  AssertFalse(ParseRemoteCommand('lgroups 1 2 3 4', C));
  AssertFalse(ParseRemoteCommand('lgroups 1 2 x', C));
end;
procedure TTestRemoteLists.APlaylistHasItsAlbums;
var
  R: TRemoteRows;
  G: TRemoteGroups;
  Item: TRemoteListItem;
  S: string;
  C: TRemoteCommand;
begin
  R := AlbumRows([2, 3]);
  R[3].Artist := 'A guest';
  R[4].TrackNum := 7;
  G := RemoteMarkGroups(R);
  AssertEquals('{"t":"pgroups","ver":4,"n":1,"from":0,"count":2,"rows":5,"groups":[[0,"Album 0","Artist 0","unknown_album"],'
    + '[2,"Album 1","Artist 1","unknown_album"]]}', RemoteListGroupsJson(4, 1, 0, 5, G));
  AssertEquals('{"t":"pgroups","ver":4,"n":1,"from":0,"count":0,"rows":3,"groups":[]}', RemoteListGroupsJson(4, 1, 0, 3, nil));
  { a playlist's rows bring what they show under a heading, as the queue's }
  Item := Default(TRemoteListItem);
  Item.Name := 'Jazz';
  S := RemoteListJson(4, 1, 0, Item, 0, R);
  AssertTrue(Pos('["T0",' + JsonStr(R[0].Sub) + ',0,"","01"]', S) > 0);
  AssertTrue(Pos('["T3",' + JsonStr(R[3].Sub) + ',0,"A guest","02"]', S) > 0);
  AssertTrue(Pos('["T4",' + JsonStr(R[4].Sub) + ',0,"","07"]', S) > 0);
  { the question: the version of the list of playlists, the playlist, the first album }
  AssertTrue(ParseRemoteCommand('pgroups 4 1 500', C));
  AssertTrue(C.Kind = rcListGroups);
  AssertEquals(4, C.Value);
  AssertEquals(1, C.Value2);
  AssertEquals(500, C.Value3);
  AssertFalse(ParseRemoteCommand('pgroups', C));
  AssertFalse(ParseRemoteCommand('pgroups 4 1', C));
  AssertFalse(ParseRemoteCommand('pgroups 4 1 2 3', C));
end;

procedure TTestRemoteLists.RowsOfAPlaylistAreChosen;
var
  C: TRemoteCommand;
  F: TRemoteFlags;
  S: string;
  I: Integer;
begin
  { several rows: what is done, the version, the playlist, the rows }
  AssertTrue(ParseRemoteCommand('psel 2 4 1 3 5 8', C));
  AssertTrue(C.Kind = rcListSome);
  AssertEquals(REMOTE_SELECT_ADD, C.Value3);
  AssertEquals(4, C.Value);
  AssertEquals(1, C.Value2);
  AssertEquals(3, Length(C.Rows));
  AssertEquals(8, C.Rows[2]);
  AssertFalse(RemoteAllBut(C));
  AssertFalse(ParseRemoteCommand('psel 3 4 1 3', C));        // no such action
  AssertFalse(ParseRemoteCommand('psel 0 4 1', C));          // no rows
  AssertFalse(ParseRemoteCommand('psel 0 4 1 5 3', C));      // not rising
  AssertFalse(ParseRemoteCommand('psel 0 4 1 5 5', C));
  AssertFalse(ParseRemoteCommand('psel', C));
  AssertFalse(ParseRemoteCommand('psel 0 4', C));
  S := 'psel 0 4 1';
  for I := 1 to REMOTE_SELECT_MAX + 1 do S := S + ' ' + IntToStr(I);
  AssertFalse(ParseRemoteCommand(S, C));                     // more than the limit
  { all of a playlist but some rows, or but none }
  AssertTrue(ParseRemoteCommand('pall 1 4 1', C));
  AssertTrue(C.Kind = rcListAll);
  AssertEquals(REMOTE_SELECT_NEXT, C.Value3);
  AssertEquals(0, Length(C.Rows));
  AssertTrue(RemoteAllBut(C));
  AssertTrue(ParseRemoteCommand('pall 0 4 1 2 9', C));
  AssertEquals(2, Length(C.Rows));
  AssertFalse(ParseRemoteCommand('pall 0 4', C));
  { which rows that names }
  AssertTrue(RemotePickRows(5, [1, 3], False, F));
  AssertEquals(5, Length(F));
  AssertTrue(F[1] and F[3] and not F[0] and not F[2] and not F[4]);
  AssertTrue(RemotePickRows(5, [1, 3], True, F));
  AssertTrue(F[0] and F[2] and F[4] and not F[1] and not F[3]);
  AssertTrue(RemotePickRows(3, [], True, F));
  AssertTrue(F[0] and F[1] and F[2]);
  AssertFalse(RemotePickRows(5, [1, 5], False, F));          // a row the list has not
  AssertFalse(RemotePickRows(5, [], False, F));              // nothing named
  AssertFalse(RemotePickRows(0, [], True, F));               // an empty list
  AssertFalse(RemotePickRows(3, [0, 1, 2], True, F));        // all but all
end;
procedure TTestRemoteLists.ATextIsFoundInTheRowsOfAList;
var
  Tr: TRemoteRows;
  Found: TRemoteFound;
  N, I: Integer;

  procedure Put(AIndex: Integer; const ATitle, AArtist, AAlbum, AAlbumArtist: string);
  begin
    Tr[AIndex] := Default(TRemoteRow);
    Tr[AIndex].Title := ATitle;
    Tr[AIndex].Sub := RemoteSubText(AArtist, AAlbum);
    Tr[AIndex].AlbumArtist := AAlbumArtist;
  end;

  function Hits(const AText: string): string;
  var
    J: Integer;
  begin
    Found := RemoteFindRows(Tr, AText, N);
    Result := IntToStr(N) + ':';
    for J := 0 to High(Found) do Result := Result + ' ' + IntToStr(Found[J]);
  end;

begin
  Tr := nil;
  SetLength(Tr, 5);
  Put(0, 'Blue Hour', 'Mira Vale', 'First Light', '');
  Put(1, 'Sonata Op. 27 No. 2', 'J.S. Bach', 'Works', 'Various');
  Put(2, 'Caf' + #$C3#$A9 + ' del Mar', 'The Blue Notes', 'Evening', '');
  Put(3, #$D0#$9C#$D0#$98#$D0#$A0, 'Someone', 'Songs', '');
  Put(4, 'First Light', 'Mira Vale', 'First Light', '');
  { in the title, the artist or the album, whatever the capitals }
  AssertEquals('2: 0 2', Hits('blue'));
  AssertEquals('2: 0 4', Hits('FIRST LIGHT'));
  AssertEquals('1: 1', Hits('various'));
  { every word must be there, in any order and any field }
  AssertEquals('1: 0', Hits('vale hour'));
  AssertEquals('0:', Hits('vale evening'));
  { accents, full stops and commas do not count, on either side }
  AssertEquals('1: 2', Hits('cafe'));
  AssertEquals('1: 1', Hits('op 27'));
  AssertEquals('1: 1', Hits('op. 27'));
  AssertEquals('1: 1', Hits('js bach'));
  { another alphabet, small letters for capitals }
  AssertEquals('1: 3', Hits(#$D0#$BC#$D0#$B8#$D1#$80));
  { nothing to look for finds nothing }
  AssertEquals('0:', Hits('. ,'));
  AssertEquals('0:', Hits('zzz'));
  { more hits than the answer names: the count is of all, the rows the first }
  SetLength(Tr, REMOTE_FIND_MAX + 40);
  for I := 0 to High(Tr) do Put(I, 'Track ' + IntToStr(I), 'Artist', 'Album', '');
  Found := RemoteFindRows(Tr, 'track', N);
  AssertEquals(REMOTE_FIND_MAX + 40, N);
  AssertEquals(REMOTE_FIND_MAX, Length(Found));
  AssertEquals(0, Found[0]);
  AssertEquals(REMOTE_FIND_MAX - 1, Found[High(Found)]);
  { the answers }
  SetLength(Found, 3);
  Found[0] := 2; Found[1] := 9; Found[2] := 40;
  AssertEquals('{"t":"qfound","ver":7,"q":"a \"b\"","count":12,"rows":[2,9,40]}', RemoteQueueFoundJson(7, 'a "b"', 12, Found));
  AssertEquals('{"t":"pfound","ver":4,"n":2,"q":"blue","count":3,"rows":[2,9,40]}', RemoteListFoundJson(4, 2, 'blue', 3, Found));
  AssertEquals('{"t":"qfound","ver":7,"q":"blue","count":0,"rows":[]}', RemoteQueueFoundJson(7, 'blue', 0, nil));
  AssertEquals('{"t":"qfound","ver":6,"q":"blue","gone":1}', RemoteQueueFoundGoneJson(6, 'blue'));
end;

procedure TTestRemoteLists.PlayNowNeverReplacesThePlaylistChosenFrom;
var
  Items: TRemoteListItems;
begin
  Items := nil;
  SetLength(Items, 2);
  Items[0].Name := 'Default PlayList';
  Items[0].Count := 12;
  Items[0].PlayTarget := True;
  Items[1].Name := 'Jazz';
  Items[1].Count := 20;
  { the playlist Play now fills says so; the others are as short as before }
  AssertEquals('{"t":"lists","ver":4,"items":[["Default PlayList",12,0,0,1],["Jazz",20,0,0]]}', RemoteListsJson(4, Items));
  { a selection made in it may go next or be added, never be played now }
  AssertFalse(RemoteSelectionAllowed(Items[0], REMOTE_SELECT_PLAY));
  AssertTrue(RemoteSelectionAllowed(Items[0], REMOTE_SELECT_NEXT));
  AssertTrue(RemoteSelectionAllowed(Items[0], REMOTE_SELECT_ADD));
  AssertTrue(RemoteSelectionAllowed(Items[1], REMOTE_SELECT_PLAY));
  AssertTrue(RemoteSelectionAllowed(Items[1], REMOTE_SELECT_ADD));
end;

procedure TTestRemoteLists.TheLineUnderATitle;
begin
  AssertEquals('Artist  ·  Album', RemoteSubText('Artist', 'Album'));
  AssertEquals('Artist', RemoteSubText('Artist', ''));
  AssertEquals('Album', RemoteSubText('', 'Album'));
  AssertEquals('', RemoteSubText('', ''));
end;

procedure TTestRemoteLists.TheLengthOfAList;
var
  R: TRemoteRows;
begin
  AssertEquals(0, RemoteRowsSeconds(nil));
  R := Rows(4);                         // 0 + 1 + 2 + 3
  R[1].Seconds := -5;                   // a length not known counts nothing
  AssertEquals(5, RemoteRowsSeconds(R));
  R[0].Seconds := High(Integer);
  R[2].Seconds := High(Integer);
  AssertEquals(High(Integer), RemoteRowsSeconds(R));
end;

procedure TTestRemoteLists.TheQueueGoesOutInPieces;
var
  R: TRemoteRows;
  S: string;
begin
  R := Rows(250);
  S := RemoteQueueJson(7, 0, R);
  AssertEquals('{"t":"queue","ver":7,"from":0,"count":250,"rows":[[1000,"T0","S0",0],[1001,"T1","S1",1]',
    Copy(S, 1, Length('{"t":"queue","ver":7,"from":0,"count":250,"rows":[[1000,"T0","S0",0],[1001,"T1","S1",1]')));
  AssertTrue(Pos('[1099,"T99","S99",99]]}', S) > 0);
  AssertEquals(0, Pos('T100"', S));
  S := RemoteQueueJson(7, 200, R);
  AssertTrue(Pos('"from":200', S) > 0);
  AssertTrue(Pos('[1200,"T200"', S) > 0);
  AssertTrue(Pos('[1249,"T249","S249",249]]}', S) > 0);
  { past the end, and a place before the start }
  AssertEquals('{"t":"queue","ver":7,"from":300,"count":250,"rows":[]}', RemoteQueueJson(7, 300, R));
  AssertTrue(Pos('"from":0,', RemoteQueueJson(7, -4, R)) > 0);
  AssertEquals('{"t":"queue","ver":1,"from":0,"count":0,"rows":[]}', RemoteQueueJson(1, 0, nil));
  { the files are never sent }
  AssertEquals(0, Pos('never', RemoteQueueJson(7, 0, R)));
end;

procedure TTestRemoteLists.ThePlaylistsAndOnePlaylist;
var
  Items: TRemoteListItems;
  S: string;
begin
  Items := nil;
  SetLength(Items, 2);
  Items[0].Name := 'Default PlayList';
  Items[0].Count := 12;
  Items[0].Playing := True;
  Items[1].Name := 'Jazz';
  Items[1].Count := 20;
  Items[1].Auto := True;
  AssertEquals('{"t":"lists","ver":4,"items":[["Default PlayList",12,0,1],["Jazz",20,1,0]]}',
    RemoteListsJson(4, Items));
  AssertEquals('{"t":"lists","ver":1,"items":[]}', RemoteListsJson(1, nil));
  S := RemoteListJson(4, 1, 100, Items[1], 3600, Rows(150));
  AssertTrue(Pos('{"t":"pl","ver":4,"n":1,"name":"Jazz","auto":1,"playing":0,"sec":3600,"from":100,"count":150,"rows":[["T100","S100",100]', S) = 1);
  AssertTrue(Pos('["T149","S149",149]]}', S) > 0);
  AssertEquals(0, Pos('1100', S));       // no entry numbers in a playlist's rows
  AssertEquals('{"t":"pl","gone":1,"n":2}', RemoteListGoneJson(2));
end;

procedure TTestRemoteLists.TheTextsAreSafeJson;
var
  R: TRemoteRows;
  Items: TRemoteListItems;
  S: string;
begin
  R := Rows(1);
  R[0].Title := 'Concerto "Tide"\</script>' + #10 + 'x';
  R[0].Sub := 'A' + #9 + 'B';
  S := RemoteQueueJson(1, 0, R);
  AssertTrue(Pos(JsonStr(R[0].Title), S) > 0);
  AssertEquals(0, Pos(#10, S));
  AssertEquals(0, Pos(#9, S));
  Items := nil;
  SetLength(Items, 1);
  Items[0].Name := 'Mine "best" \ ' + #13;
  S := RemoteListsJson(1, Items);
  AssertTrue(Pos(JsonStr(Items[0].Name), S) > 0);
  AssertEquals(0, Pos(#13, S));
end;

procedure TTestRemoteProto.AnAnswerSaysItselfHowLongItIsKept;
var
  S: string;
begin
  S := HttpResponse(200, 'text/plain', 'x');
  AssertTrue(Pos('Cache-Control: no-store' + CRLF, S) > 0);
  S := HttpResponse(200, 'image/jpeg', 'x', 'Cache-Control: private, max-age=3600' + CRLF);
  AssertEquals(0, Pos('no-store', S));
  AssertTrue(Pos('Cache-Control: private, max-age=3600' + CRLF, S) > 0);
  AssertTrue(Pos('X-Content-Type-Options: nosniff' + CRLF, S) > 0);
  AssertTrue(Pos(CRLF + CRLF + 'x', S) > 0);
end;

procedure TTestRemoteProto.ATextCannotStartATag;
begin
  AssertEquals('"\u003c/script\u003e \u0026 \u003cb\u003e"', JsonStr('</script> & <b>'));
  AssertEquals(0, Pos('<', JsonStr('a<b')));
  AssertEquals(0, Pos('>', JsonStr('a>b')));
  AssertEquals(0, Pos('&', JsonStr('a&b')));
end;

procedure TTestRemoteProto.ATextIsAlwaysGoodUtf8AndNotEndless;
const
  BAD_MARK = #$EF#$BF#$BD;      // U+FFFD
var
  S: string;
  I: Integer;
begin
  { good text of every length of character stays as it is }
  S := 'a' + #$C3#$A9 + #$E2#$82#$AC + #$F0#$9F#$8E#$B5 + 'z';
  AssertEquals('"' + S + '"', JsonStr(S));
  { a byte that begins nothing, a character cut off, a byte too many }
  AssertEquals('"a' + BAD_MARK + 'b"', JsonStr('a' + #$FF + 'b'));
  AssertEquals('"a' + BAD_MARK + 'b"', JsonStr('a' + #$E9 + 'b'));           // Latin-1 "e acute"
  AssertEquals('"a' + BAD_MARK + BAD_MARK + '"', JsonStr('a' + #$E2#$82));   // a mark per byte
  AssertEquals('"' + BAD_MARK + 'a"', JsonStr(#$80 + 'a'));
  { forms that are not allowed: too long a form, a surrogate, above the last character }
  AssertEquals(0, Pos(#$C0#$AF, JsonStr(#$C0#$AF)));
  AssertEquals(0, Pos(#$ED#$A0#$80, JsonStr(#$ED#$A0#$80)));
  AssertEquals(0, Pos(#$F5, JsonStr(#$F5#$80#$80#$80)));
  { a text of any length goes out short, cut between two characters }
  S := '';
  for I := 1 to 100000 do S := S + #$C3#$A9;
  S := JsonStr(S);
  AssertTrue('short: ' + IntToStr(Length(S)), Length(S) <= JSON_TEXT_MAX + 8);
  AssertEquals('"', S[Length(S)]);
  AssertEquals('whole characters', 0, (Length(S) - 2 - Length(JSON_TEXT_CUT)) mod 2);
end;

procedure TTestRemoteLink.TheLibraryCommands;
const
  BAD: array[0..17] of string = ('lopen 1 2', 'lopen 1 2 3', 'lopen 1 2 3 4 5', 'lrows', 'lup 1 x 3', 'lplay 1 2', 'lplay 1 2 3', 'lnext', 'ladd 1',
    'lfind', 'lfind ', 'lfind 5', 'lfind 5 ', 'lfind x tide', 'lfind  5 tide', 'lfind 5 a'#9'b', 'lfind 5 a'#0,
    'Lfind 5 tide');
var
  C: TRemoteCommand;
  I: Integer;
begin
  AssertTrue(ParseRemoteCommand('lopen 0 0 5 7', C)); AssertTrue(C.Kind = rcLibOpen); AssertEquals(5, C.Value3);
  AssertEquals('the version of the library', 7, C.Value4);
  AssertTrue(ParseRemoteCommand('lrows 12 9 300', C)); AssertTrue(C.Kind = rcLibRows);
  AssertEquals(12, C.Value); AssertEquals(9, C.Value2); AssertEquals(300, C.Value3);
  AssertTrue(ParseRemoteCommand('lup 12 2 1', C)); AssertTrue(C.Kind = rcLibUp); AssertEquals(2, C.Value2);
  AssertTrue(ParseRemoteCommand('lplay 12 1 44 9', C)); AssertTrue(C.Kind = rcLibPlay); AssertEquals(44, C.Value3);
  AssertEquals(9, C.Value4);
  AssertTrue(ParseRemoteCommand('lnext 12 1 44 9', C)); AssertTrue(C.Kind = rcLibNext);
  AssertTrue(ParseRemoteCommand('ladd 999999999 23 999999999 999999999', C)); AssertTrue(C.Kind = rcLibAdd);
  AssertEquals(REMOTE_NUMBER_MAX, C.Value4);
  { a search: the view, then the text as it was typed - spaces, quotes and
    letters of every alphabet included }
  AssertTrue(ParseRemoteCommand('lfind 5 tide', C)); AssertTrue(C.Kind = rcLibFind);
  AssertEquals(5, C.Value); AssertEquals('tide', C.Text);
  AssertTrue(ParseRemoteCommand('lfind 0 no. 2 "Tide"  ' + #$D0#$9C#$D0#$B8#$D1#$80, C));
  AssertEquals('no. 2 "Tide"  ' + #$D0#$9C#$D0#$B8#$D1#$80, C.Text);
  AssertTrue(ParseRemoteCommand('lfind 5 ' + StringOfChar('a', REMOTE_SEARCH_MAX), C));
  AssertEquals(REMOTE_SEARCH_MAX, Length(C.Text));
  AssertFalse(ParseRemoteCommand('lfind 5 ' + StringOfChar('a', REMOTE_SEARCH_MAX + 1), C));
  AssertFalse(ParseRemoteCommand('lfind 5 ' + StringOfChar('a', 100000), C));
  for I := Low(BAD) to High(BAD) do
    AssertFalse('"' + BAD[I] + '"', ParseRemoteCommand(BAD[I], C));
  { one letter would find most of the library; one character of three bytes
    (Chinese, Japanese) is a word }
  AssertFalse(ParseRemoteCommand('lfind 5 a', C));
  AssertTrue(ParseRemoteCommand('lfind 5 ab', C));
  AssertTrue(ParseRemoteCommand('lfind 5 ' + #$E6#$9C#$88, C));
  { no other command takes a text }
  AssertFalse(ParseRemoteCommand('next tide', C));
  AssertFalse(ParseRemoteCommand('lrows 1 2 tide', C));
end;

procedure TTestRemoteLink.AFindInAListIsParsed;
const
  BAD: array[0..13] of string = ('qfind', 'qfind ', 'qfind 4', 'qfind 4 ', 'qfind x ab', 'qfind  4 ab', 'qfind 4 a',
    'qfind 4 a'#9'b', 'pfind 4 ab', 'pfind 4 1', 'pfind 4 1 ', 'pfind 4 1 a', 'pfind 4 x ab', 'pfind 4 1 a'#0'b');
var
  C: TRemoteCommand;
  L: TRemoteLink;
  Cmds: TRemoteCommands;
  I: Integer;
begin
  { the queue: its version, then the text as it is }
  AssertTrue(ParseRemoteCommand('qfind 7 blue hour', C));
  AssertTrue(C.Kind = rcQueueFind);
  AssertEquals(7, C.Value);
  AssertEquals('blue hour', C.Text);
  { a playlist: the version of the list of playlists, the playlist, the text
    (which may begin with a digit) }
  AssertTrue(ParseRemoteCommand('pfind 4 2 no. 2 "Tide"', C));
  AssertTrue(C.Kind = rcListFind);
  AssertEquals(4, C.Value);
  AssertEquals(2, C.Value2);
  AssertEquals('no. 2 "Tide"', C.Text);
  AssertTrue(ParseRemoteCommand('pfind 4 2 12', C));
  AssertEquals('12', C.Text);
  { the limits of a search }
  AssertTrue(ParseRemoteCommand('qfind 7 ' + StringOfChar('a', REMOTE_SEARCH_MAX), C));
  AssertFalse(ParseRemoteCommand('qfind 7 ' + StringOfChar('a', REMOTE_SEARCH_MAX + 1), C));
  AssertFalse(ParseRemoteCommand('pfind 4 2 ' + StringOfChar('a', 100000), C));
  AssertFalse(ParseRemoteCommand('qfind 1234567890 ab', C));
  for I := Low(BAD) to High(BAD) do
    AssertFalse(BAD[I], ParseRemoteCommand(BAD[I], C));
  { typed on: only the last text of a device and a kind waits }
  L := TRemoteLink.Create;
  try
    AssertTrue(ParseRemoteCommand('qfind 7 bl', C)); C.Conn := 3; AssertTrue(L.Push(C));
    AssertTrue(ParseRemoteCommand('pfind 4 2 ti', C)); C.Conn := 3; AssertTrue(L.Push(C));
    AssertTrue(ParseRemoteCommand('qfind 7 blue', C)); C.Conn := 3; AssertTrue(L.Push(C));
    AssertTrue(ParseRemoteCommand('qfind 7 other', C)); C.Conn := 5; AssertTrue(L.Push(C));
    Cmds := L.Take;
    AssertEquals(3, Length(Cmds));
    AssertEquals('blue', Cmds[0].Text);
    AssertEquals('ti', Cmds[1].Text);
    AssertEquals('other', Cmds[2].Text);
  finally
    L.Free;
  end;
end;

procedure TTestRemoteLink.TheWayToAnAlbumAndOneTrackAreParsed;
const
  BAD: array[0..15] of string = ('lgo', 'lgo 0', 'lgo 2 5', 'lgo 0 5 1', 'lgo x 5', 'qtrk', 'qtrk 0', 'qtrk 2 7',
    'qtrk 9 7', 'qtrk 16 7', 'qtrk 0 7 1', 'ptrk 0 4 2', 'ptrk 3 4 2 17', 'ltrk 0 9 3', 'ltrk 16 9 3 5', 'ltrk 0 9 3 5 1');
var
  C: TRemoteCommand;
  I: Integer;
begin
  { from the playing track to its album or its artist, in a view }
  AssertTrue(ParseRemoteCommand('lgo 0 5', C));
  AssertTrue(C.Kind = rcLibGo);
  AssertEquals(REMOTE_GO_ALBUM, C.Value);
  AssertEquals(5, C.Value2);
  AssertTrue(ParseRemoteCommand('lgo 1 0', C));
  AssertEquals(REMOTE_GO_ARTIST, C.Value);
  { one track: asked about, its heart turned, its rating set }
  AssertTrue(ParseRemoteCommand('qtrk 0 7', C));
  AssertTrue(C.Kind = rcQueueTrack);
  AssertEquals(REMOTE_TRACK_ASK, C.Value);
  AssertEquals('q 7', RemoteTrackOf(C));
  AssertTrue(ParseRemoteCommand('ptrk 1 4 2 17', C));
  AssertTrue(C.Kind = rcListTrack);
  AssertEquals(REMOTE_TRACK_HEART, C.Value);
  AssertEquals('p 4 2 17', RemoteTrackOf(C));
  AssertTrue(ParseRemoteCommand('ltrk 13 9 3 5', C));
  AssertTrue(C.Kind = rcLibTrack);
  AssertEquals(REMOTE_TRACK_RATE + 3, C.Value);
  AssertEquals('l 9 3 5', RemoteTrackOf(C));
  AssertTrue(ParseRemoteCommand('qtrk 10 7', C));
  AssertTrue(ParseRemoteCommand('qtrk 15 7', C));
  { the same for the whole album of that track: 20 more }
  AssertTrue(ParseRemoteCommand('qtrk 20 7', C));
  AssertEquals(REMOTE_TRACK_ALBUM + REMOTE_TRACK_ASK, C.Value);
  AssertEquals('aq 7', RemoteTrackOf(C));
  AssertTrue(ParseRemoteCommand('ptrk 21 4 2 17', C));
  AssertEquals('ap 4 2 17', RemoteTrackOf(C));
  AssertTrue(ParseRemoteCommand('ltrk 35 9 3 5', C));
  AssertEquals(REMOTE_TRACK_ALBUM + REMOTE_TRACK_RATE + 5, C.Value);
  AssertEquals('al 9 3 5', RemoteTrackOf(C));
  AssertFalse(ParseRemoteCommand('qtrk 19 7', C));
  AssertFalse(ParseRemoteCommand('qtrk 22 7', C));
  AssertFalse(ParseRemoteCommand('qtrk 29 7', C));
  AssertFalse(ParseRemoteCommand('qtrk 36 7', C));
  AssertEquals('{"t":"trk","of":"aq 7","known":1,"rating":4,"fav":1,"mixed":0,"tracks":12}', RemoteAlbumJson('aq 7', 12, 4, False, True));
  AssertEquals('{"t":"trk","of":"ap 4 2 17","known":1,"rating":0,"fav":0,"mixed":1,"tracks":9}', RemoteAlbumJson('ap 4 2 17', 9, 0, True, False));
  for I := Low(BAD) to High(BAD) do
    AssertFalse(BAD[I], ParseRemoteCommand(BAD[I], C));
  { the answer names the track as the device did }
  AssertEquals('{"t":"trk","of":"q 7","known":1,"rating":4,"fav":1}', RemoteTrackJson('q 7', True, 4, True));
  AssertEquals('{"t":"trk","of":"p 4 2 17","known":1,"rating":0,"fav":0}', RemoteTrackJson('p 4 2 17', True, 0, False));
  AssertEquals('{"t":"trk","of":"l 9 3 5","known":0}', RemoteTrackJson('l 9 3 5', False, 3, True));
end;

procedure TTestRemoteLink.RowsForAPlaylistAreParsed;
const
  BAD: array[0..11] of string = ('lto', 'lto 12 1 9 4 2', 'lto 12 1 9 4 2 ', 'lto 12 1 9 4 3 5 5', 'lto 12 1 9 4 3 8 5',
    'lto 12 1 9 4 x 3', 'lto 12 1 9 4', 'ltoall 12 1 9 4', 'pto 4 1', 'pto 4 1 3', 'pto 4 1 3 9 9', 'ptoall 4 1');
var
  C: TRemoteCommand;
  Items: TRemoteListItems;
  S: string;
  I: Integer;
begin
  { rows of the library: the list, the view, the library's version, the
    version of the list of playlists, the playlist they go to, the rows }
  AssertTrue(ParseRemoteCommand('lto 12 1 9 4 2 3 5 8', C));
  AssertTrue(C.Kind = rcLibSomeTo);
  AssertEquals(12, C.Value);
  AssertEquals(1, C.Value2);
  AssertEquals(9, C.Value4);
  AssertEquals(4, C.Value3);
  AssertEquals(2, C.Value5);
  AssertEquals(3, Length(C.Rows));
  AssertEquals(8, C.Rows[2]);
  AssertFalse(RemoteAllBut(C));
  { all rows, with and without rows left out }
  AssertTrue(ParseRemoteCommand('ltoall 12 1 9 4 2', C));
  AssertTrue(C.Kind = rcLibAllTo);
  AssertEquals(0, Length(C.Rows));
  AssertTrue(RemoteAllBut(C));
  AssertTrue(ParseRemoteCommand('ltoall 12 1 9 4 2 7', C));
  AssertEquals(1, Length(C.Rows));
  { rows of a playlist: the version, the playlist, the one they go to }
  AssertTrue(ParseRemoteCommand('pto 4 1 3 0 6', C));
  AssertTrue(C.Kind = rcListSomeTo);
  AssertEquals(4, C.Value);
  AssertEquals(1, C.Value2);
  AssertEquals(3, C.Value5);
  AssertEquals(2, Length(C.Rows));
  AssertTrue(ParseRemoteCommand('ptoall 4 1 3', C));
  AssertTrue(C.Kind = rcListAllTo);
  AssertTrue(RemoteAllBut(C));
  { as many rows as a selection may have, and no more }
  S := 'pto 4 1 3';
  for I := 1 to REMOTE_SELECT_MAX do S := S + ' ' + IntToStr(I);
  AssertTrue(ParseRemoteCommand(S, C));
  AssertEquals(REMOTE_SELECT_MAX, Length(C.Rows));
  AssertFalse(ParseRemoteCommand(S + ' ' + IntToStr(REMOTE_SELECT_MAX + 1), C));
  for I := Low(BAD) to High(BAD) do
    AssertFalse(BAD[I], ParseRemoteCommand(BAD[I], C));
  { where tracks can go: a playlist that is there, no auto-playlist, not the
    one they come from }
  Items := nil;
  SetLength(Items, 3);
  Items[0].Name := 'Default PlayList';
  Items[1].Name := 'Jazz';
  Items[2].Name := 'Recently added';
  Items[2].Auto := True;
  AssertTrue(RemoteAddTarget(Items, 0, -1));
  AssertTrue(RemoteAddTarget(Items, 1, 0));
  AssertFalse(RemoteAddTarget(Items, 1, 1));
  AssertFalse(RemoteAddTarget(Items, 2, -1));
  AssertFalse(RemoteAddTarget(Items, 3, -1));
  AssertFalse(RemoteAddTarget(Items, -1, -1));
end;

procedure TTestRemoteLink.ASearchKeepsItsLastText;
var
  Link: TRemoteLink;
  C: TRemoteCommand;
  Cmds: TRemoteCommands;
begin
  Link := TRemoteLink.Create;
  try
    AssertTrue(ParseRemoteCommand('lfind 1 ti', C));
    C.Conn := 1;
    AssertTrue(Link.Push(C));
    AssertTrue(ParseRemoteCommand('lfind 1 tid', C));
    C.Conn := 1;
    AssertTrue(Link.Push(C));
    AssertTrue(ParseRemoteCommand('lfind 1 tide', C));
    C.Conn := 1;
    AssertTrue(Link.Push(C));
    C.Conn := 2;                         // another device searches for itself
    AssertTrue(Link.Push(C));
    Cmds := Link.Take;
    AssertEquals(2, Length(Cmds));
    AssertEquals('tide', Cmds[0].Text);
    AssertEquals(1, Cmds[0].Conn);
    AssertEquals(2, Cmds[1].Conn);
    { the folder of the cover pictures goes through the link }
    AssertEquals('', Link.ThumbDir);
    Link.SetThumbDir('C:\Cache\Thumbs\');
    AssertEquals('C:\Cache\Thumbs\', Link.ThumbDir);
  finally
    Link.Free;
  end;
end;

procedure TTestRemoteLink.TheSettingsCommands;
const
  BAD: array[0..13] of string = ('tone', 'tone 2', 'tone on', 'tone 1 1', 'preset 3', 'preset 3 2 1', 'preset x 2',
    'rg 3', 'rg', 'shuffle 3', 'repeat 3', 'repeat -1', 'stopafter 2', 'Shuffle 1');
var
  C: TRemoteCommand;
  I: Integer;
begin
  AssertTrue(ParseRemoteCommand('tone 1', C)); AssertTrue(C.Kind = rcTone); AssertEquals(1, C.Value);
  AssertTrue(ParseRemoteCommand('tone 0', C)); AssertEquals(0, C.Value);
  AssertTrue(ParseRemoteCommand('preset 12 0', C)); AssertTrue(C.Kind = rcPreset);
  AssertEquals(12, C.Value); AssertEquals(0, C.Value2);
  AssertTrue(ParseRemoteCommand('preset 1 40', C)); AssertEquals(40, C.Value2);
  AssertTrue(ParseRemoteCommand('rg 2', C)); AssertTrue(C.Kind = rcReplayGain); AssertEquals(2, C.Value);
  AssertTrue(ParseRemoteCommand('shuffle 1', C)); AssertTrue(C.Kind = rcShuffle);
  AssertTrue(ParseRemoteCommand('repeat 2', C)); AssertTrue(C.Kind = rcRepeat); AssertEquals(2, C.Value);
  AssertTrue(ParseRemoteCommand('stopafter 1', C)); AssertTrue(C.Kind = rcStopAfter);
  for I := Low(BAD) to High(BAD) do
    AssertFalse('"' + BAD[I] + '"', ParseRemoteCommand(BAD[I], C));
end;

procedure TTestRemoteLink.TheStateCarriesTheSettings;
var
  N: TRemoteNow;
  S: string;
begin
  N := Default(TRemoteNow);
  N.ToneOn := True;
  N.ToneDsd := True;
  N.PresetText := 'Late "night"';
  SetLength(N.Presets, 2);
  N.Presets[0] := 'Evening';
  N.Presets[1] := 'Late "night"';
  N.PresetVer := 7;
  N.ReplayGain := 2;
  N.Shuffle := 1;
  N.RepeatMode := 2;
  N.StopAfter := True;
  S := RemoteStateJson(N);
  AssertTrue(Pos('"tone":true,"tonedsd":true,"preset":"Late \"night\"","presets":["Evening","Late \"night\""],'
    + '"pver":7,"eq":0,"eqname":"","eqver":0,"rg":2,"shuffle":1,"repeat":2,"stopafter":true}', S) > 0);
end;

{ What plays through the EQ is chosen from one list: off, the 5-band EQ, the
  parametric EQ's profiles. The page asks for the names ("eqs") and chooses
  by the list's version and a place ("eq <version> <place>": 0 off, 1 the
  5-band EQ, 2 on the profiles in the list's order); the state says what
  plays and the version of the list. }
procedure TTestRemoteLink.TheEqIsChosenFromItsList;
const
  BAD: array[0..7] of string = ('eq', 'eq 3', 'eq 3 1 2', 'eq x 1', 'eq 3 -1', 'eqs 1', 'Eq 1 1', 'eqs x');
var
  C: TRemoteCommand;
  N: TRemoteNow;
  I: Integer;
  S: string;
begin
  AssertTrue(ParseRemoteCommand('eqs', C)); AssertTrue(C.Kind = rcEqList);
  AssertTrue(ParseRemoteCommand('eq 4 0', C)); AssertTrue(C.Kind = rcEq);
  AssertEquals(4, C.Value); AssertEquals(0, C.Value2);
  AssertTrue(ParseRemoteCommand('eq 4 17', C)); AssertEquals(17, C.Value2);
  for I := Low(BAD) to High(BAD) do
    AssertFalse('"' + BAD[I] + '"', ParseRemoteCommand(BAD[I], C));
  N := Default(TRemoteNow);
  N.EqMode := 2;
  N.EqName := 'HD "650" <b>';
  N.EqVer := 9;
  S := RemoteStateJson(N);
  AssertTrue('In the state: ' + S, Pos('"eq":2,"eqname":"HD \"650\" \u003cb\u003e","eqver":9,', S) > 0);
  AssertEquals('{"t":"eqs","ver":9,"names":["Room","HD \"650\""]}', RemoteEqListJson(9, ['Room', 'HD "650"']));
  AssertEquals('{"t":"eqs","ver":1,"names":[]}', RemoteEqListJson(1, []));
  { the place a profile has in the command, and back }
  AssertEquals(REMOTE_EQ_FIRST_PROFILE, 2);
end;

procedure TTestRemoteSite.ACoverPictureIsOnlyGivenByItsName;
const
  JPEG = #$FF#$D8'made-up small cover'#$FF#$D9;
  GOOD_NAME = '0123456789abcdef0123456789abcdef';
  TEXT_NAME = 'ffffffffffffffffffffffffffffffff';
  BAD: array[0..10] of string = ('', '..%5Csecret', '..%2Fsecret', 'sub%5Ccover', 'Cover', 'cover.jpg', 'c%3Acover',
    'cover%00', 'secret', 'nul', '0123456789abcdef0123456789abcdee');
var
  Dir, Cookie: string;
  A: TSiteAnswer;
  I: Integer;

  procedure Put(const AName, AData: string);
  var
    F: TFileStream;
  begin
    F := TFileStream.Create(Dir + AName, fmCreate);
    try
      F.WriteBuffer(AData[1], Length(AData));
    finally
      F.Free;
    end;
  end;

begin
  Dir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'aulumic_remote_test_' + IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(Dir);
  try
    Put(GOOD_NAME + '.jpg', JPEG);
    Put(TEXT_NAME + '.jpg', 'not a picture at all');
    Put('secret.jpg', JPEG);
    FLink.SetThumbDir(Dir);
    AssertEquals('HTTP/1.1 401', Copy(Ask('GET /thumb?h=' + GOOD_NAME + ' HTTP/1.1' + CRLF + HOST + CRLF).Data, 1, 12));
    Cookie := PairedCookie;
    A := Ask('GET /thumb?h=' + GOOD_NAME + ' HTTP/1.1' + CRLF + HOST + Cookie + CRLF);
    AssertEquals('HTTP/1.1 200', Copy(A.Data, 1, 12));
    AssertTrue(Pos('Content-Type: image/jpeg' + CRLF, A.Data) > 0);
    AssertTrue(Pos('Cache-Control: private, max-age=3600' + CRLF, A.Data) > 0);
    AssertTrue(Pos(CRLF + CRLF + JPEG, A.Data) > 0);
    { a name that is a path, has a capital or an ending, or names no file }
    for I := Low(BAD) to High(BAD) do
      AssertEquals('"' + BAD[I] + '"', 'HTTP/1.1 404',
        Copy(Ask('GET /thumb?h=' + BAD[I] + ' HTTP/1.1' + CRLF + HOST + Cookie + CRLF).Data, 1, 12));
    AssertEquals('HTTP/1.1 404', Copy(Ask('GET /thumb HTTP/1.1' + CRLF + HOST + Cookie + CRLF).Data, 1, 12));
    { a file of the folder that is no picture }
    AssertEquals('HTTP/1.1 404', Copy(Ask('GET /thumb?h=' + TEXT_NAME + ' HTTP/1.1' + CRLF + HOST + Cookie + CRLF).Data, 1, 12));
    AssertEquals('HTTP/1.1 405', Copy(Ask('POST /thumb?h=' + GOOD_NAME + ' HTTP/1.1' + CRLF + HOST + Cookie
      + 'Content-Length: 0' + CRLF + CRLF).Data, 1, 12));
    { no folder: no picture }
    FLink.SetThumbDir('');
    AssertEquals('HTTP/1.1 404', Copy(Ask('GET /thumb?h=' + GOOD_NAME + ' HTTP/1.1' + CRLF + HOST + Cookie + CRLF).Data, 1, 12));
    { the questions about the library need somewhere to answer too }
    AssertFalse(FSite.HandleMessage('lopen 0 0 1 0'));
    AssertFalse(FSite.HandleMessage('lfind 1 tide'));
    AssertTrue(FSite.HandleMessage('lfind 1 tide', 7));
    AssertTrue(FSite.HandleMessage('ladd 3 1 0 1'));
    AssertEquals(2, Length(FLink.Take));
  finally
    DeleteFile(Dir + GOOD_NAME + '.jpg');
    DeleteFile(Dir + TEXT_NAME + '.jpg');
    DeleteFile(Dir + 'secret.jpg');
    RemoveDir(Dir);
  end;
end;

procedure TTestRemoteLists.AViewIsOneNumber;
begin
  AssertFalse(RemoteViewTiles(0));
  AssertTrue(RemoteViewTiles(1));
  AssertTrue(RemoteViewReverse(3));
  AssertFalse(RemoteViewReverse(1));
  AssertEquals(0, RemoteViewSort(1));
  AssertEquals(2, RemoteViewSort(REMOTE_VIEW_TILES + 2 * REMOTE_VIEW_SORT));
  AssertEquals(5, RemoteViewSort(REMOTE_VIEW_TILES + REMOTE_VIEW_REVERSE + 5 * REMOTE_VIEW_SORT));
  { an order there is none of: the first }
  AssertEquals(0, RemoteViewSort(6 * REMOTE_VIEW_SORT));
  AssertEquals(0, RemoteViewSort(REMOTE_NUMBER_MAX));
end;

procedure TTestRemoteLists.ALibraryListGoesOutInPieces;
var
  R: TRemoteLibRows;
  Path: TRemoteNames;
  S: string;
  I: Integer;
begin
  R := nil;
  SetLength(R, 3);
  R[0].Kind := REMOTE_LIB_ARTIST;
  R[0].Caption := 'The "Example" Quartet';
  R[0].HasChildren := True;
  R[1].Kind := REMOTE_LIB_TRACK;
  R[1].Caption := '01. Blue Hour';
  R[1].Sub := 'A  ·  B';
  R[1].Count := 1;
  R[2].Kind := REMOTE_LIB_LINK;
  R[2].Caption := 'Favourites';
  R[2].HasChildren := True;
  Path := nil;
  SetLength(Path, 2);
  Path[0] := 'Artists';
  Path[1] := 'A \ B';
  { the tree: kind, name, the line under it, a level below, tracks }
  AssertEquals('{"t":"lib","lid":7,"view":0,"ver":3,"path":["Artists","A \\ B"],"q":"","from":200,"count":203,"rows":['
    + '[1,"The \"Example\" Quartet","",1,0],[5,"01. Blue Hour","A  ·  B",0,1],[7,"Favourites","",1,0]]}',
    RemoteLibJson(7, 0, 3, 200, 203, Path, '', R));
  { tiles: album, artist, the cover's name, tracks, found }
  R[0].Sub := 'Artist';
  R[0].Hash := '0123abcd';
  R[0].Count := 9;
  R[0].Found := 2;
  S := RemoteLibJson(8, 1, 3, 0, 3, nil, 'ti"de', R);
  AssertEquals('{"t":"lib","lid":8,"view":1,"ver":3,"path":[],"q":"ti\"de","from":0,"count":3,"rows":['
    + '["The \"Example\" Quartet","Artist","0123abcd",9,2],', Copy(S, 1,
    Length('{"t":"lib","lid":8,"view":1,"ver":3,"path":[],"q":"ti\"de","from":0,"count":3,"rows":['
    + '["The \"Example\" Quartet","Artist","0123abcd",9,2],')));
  { never more than a piece, whatever is handed in }
  SetLength(R, REMOTE_ROWS_PAGE + 50);
  for I := 0 to High(R) do R[I].Caption := 'N' + IntToStr(I);
  S := RemoteLibJson(1, 0, 1, 0, 1000, nil, '', R);
  AssertTrue(Pos('"N' + IntToStr(REMOTE_ROWS_PAGE - 1) + '"', S) > 0);
  AssertEquals(0, Pos('"N' + IntToStr(REMOTE_ROWS_PAGE) + '"', S));
  AssertEquals('{"t":"lib","lid":1,"view":0,"ver":1,"path":[],"q":"","from":0,"count":0,"rows":[]}',
    RemoteLibJson(1, 0, 1, -3, 0, nil, '', nil));
  AssertEquals('{"t":"lib","gone":1,"lid":9}', RemoteLibGoneJson(9));
  AssertEquals('{"t":"note","text":"6 tracks \"added\""}', RemoteNoteJson('6 tracks "added"'));
end;

procedure TTestRemoteLists.ACoverNameIsNoPath;
const
  GOOD: array[0..1] of string = ('d41d8cd98f00b204e9800998ecf8427e', 'unknown_album');
  BAD: array[0..22] of string = ('', '.', '..', '..\x', '../x', 'a\b', 'a/b', 'c:x', 'a.jpg', 'ABC', 'a b', 'a%20b',
    'x'#0, '0', 'nul', 'con', 'aux', 'prn', 'com1', 'lpt9', 'd41d8cd98f00b204e9800998ecf8427',
    'd41d8cd98f00b204e9800998ecf8427e0', 'D41D8CD98F00B204E9800998ECF8427E');
var
  I: Integer;
begin
  for I := Low(GOOD) to High(GOOD) do AssertTrue(GOOD[I], RemoteThumbNameOk(GOOD[I]));
  for I := Low(BAD) to High(BAD) do AssertFalse('"' + BAD[I] + '"', RemoteThumbNameOk(BAD[I]));
  AssertTrue(RemoteThumbNameOk(StringOfChar('a', 32)));
  AssertFalse('a letter that is no hex digit', RemoteThumbNameOk(StringOfChar('g', 32)));
end;

procedure TTestRemoteLists.OneCommandAddsNoMoreThanItsLimit;
begin
  AssertTrue(RemoteAddAllowed(1, 0));
  AssertTrue(RemoteAddAllowed(REMOTE_ADD_MAX, 0));
  AssertFalse(RemoteAddAllowed(REMOTE_ADD_MAX + 1, 0));
  AssertFalse(RemoteAddAllowed(0, 10));
  AssertTrue(RemoteAddAllowed(10, REMOTE_PLAYLIST_MAX - 10));
  AssertFalse('the playlist would get too long', RemoteAddAllowed(10, REMOTE_PLAYLIST_MAX - 9));
  AssertFalse(RemoteAddAllowed(High(Integer), High(Integer)));
  AssertFalse(RemoteAddAllowed(5, -1));
end;

{ a selection: what is done, the list, the view, the library's version, then
  the rows; the queue's entries to take out }
procedure TTestRemoteLink.SeveralRowsInOneCommand;
var
  C: TRemoteCommand;
  Rows: TRemoteNumbers;
  Link: TRemoteLink;
  Cmds: TRemoteCommands;
begin
  AssertTrue(ParseRemoteCommand('lsel 2 12 1 9 3 5 8', C));
  AssertTrue(C.Kind = rcLibSome);
  AssertEquals('the list', 12, C.Value);
  AssertEquals('the view', 1, C.Value2);
  AssertEquals('what is done', REMOTE_SELECT_ADD, C.Value3);
  AssertEquals('the version of the library', 9, C.Value4);
  AssertEquals(3, Length(C.Rows));
  AssertEquals(3, C.Rows[0]); AssertEquals(5, C.Rows[1]); AssertEquals(8, C.Rows[2]);
  AssertTrue('one row is a selection too', ParseRemoteCommand('lsel 0 12 1 9 0', C));
  AssertEquals(1, Length(C.Rows)); AssertEquals(0, C.Rows[0]);
  AssertTrue(ParseRemoteCommand('qsel 4 7 19', C));
  AssertTrue(C.Kind = rcQueueRemoveSome);
  AssertEquals(3, Length(C.Rows));
  AssertEquals(4, C.Rows[0]); AssertEquals(19, C.Rows[2]);
  AssertTrue(ParseRemoteCommand('qsel 999999999', C));
  AssertEquals(REMOTE_NUMBER_MAX, C.Rows[0]);
  { what a library command does, and with which rows: one row or several }
  AssertTrue(ParseRemoteCommand('lsel 0 12 1 9 3 5', C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibPlay);
  AssertEquals(2, Length(Rows)); AssertEquals(5, Rows[1]);
  AssertTrue(ParseRemoteCommand('lsel 1 12 1 9 3 5', C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibNext);
  AssertTrue(ParseRemoteCommand('lsel 2 12 1 9 3 5', C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibAdd);
  AssertTrue(ParseRemoteCommand('lnext 12 1 44 9', C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibNext);
  AssertEquals(1, Length(Rows)); AssertEquals(44, Rows[0]);
  { the rows reach the main thread }
  Link := TRemoteLink.Create;
  try
    AssertTrue(ParseRemoteCommand('qsel 4 7 19', C));
    AssertTrue(Link.Push(C));
    AssertTrue(ParseRemoteCommand('qsel 5 6', C));
    AssertTrue('another selection is another command', Link.Push(C));
    Cmds := Link.Take;
    AssertEquals(2, Length(Cmds));
    AssertEquals(3, Length(Cmds[0].Rows)); AssertEquals(7, Cmds[0].Rows[1]);
    AssertEquals(2, Length(Cmds[1].Rows)); AssertEquals(6, Cmds[1].Rows[1]);
  finally
    Link.Free;
  end;
end;

{ "all of this list, but these rows": the rows are the ones left out, and
  there may be none of them }
procedure TTestRemoteLink.AllOfAListButSomeRows;
var
  C: TRemoteCommand;
  Rows: TRemoteNumbers;
  S: string;
  I: Integer;
begin
  AssertTrue(ParseRemoteCommand('lall 2 12 1 9', C));
  AssertTrue(C.Kind = rcLibAll);
  AssertEquals('the list', 12, C.Value);
  AssertEquals('the view', 1, C.Value2);
  AssertEquals('what is done', REMOTE_SELECT_ADD, C.Value3);
  AssertEquals('the version of the library', 9, C.Value4);
  AssertEquals('nothing left out', 0, Length(C.Rows));
  AssertTrue(RemoteAllBut(C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibAdd);
  AssertEquals(0, Length(Rows));
  AssertTrue(ParseRemoteCommand('lall 0 12 1 9 3 5', C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibPlay);
  AssertEquals(2, Length(Rows)); AssertEquals(3, Rows[0]); AssertEquals(5, Rows[1]);
  AssertTrue(ParseRemoteCommand('lall 1 12 1 9 0', C));
  AssertTrue(RemoteLibActionOf(C, Rows) = rcLibNext);
  { the queue: the version it was seen in, then the entries that stay }
  AssertTrue(ParseRemoteCommand('qall 17', C));
  AssertTrue(C.Kind = rcQueueRemoveAll);
  AssertEquals('the version of the queue', 17, C.Value);
  AssertEquals(0, Length(C.Rows));
  AssertTrue(RemoteAllBut(C));
  AssertTrue(ParseRemoteCommand('qall 17 4 9', C));
  AssertEquals(2, Length(C.Rows)); AssertEquals(4, C.Rows[0]); AssertEquals(9, C.Rows[1]);
  { the commands with ticked rows are not of this kind }
  AssertTrue(ParseRemoteCommand('lsel 0 12 1 9 3 5', C));
  AssertFalse(RemoteAllBut(C));
  AssertTrue(ParseRemoteCommand('qsel 4 7', C));
  AssertFalse(RemoteAllBut(C));
  AssertTrue(ParseRemoteCommand('lplay 12 1 44 9', C));
  AssertFalse(RemoteAllBut(C));
  { the same strictness as everywhere }
  AssertFalse('the bare word', ParseRemoteCommand('lall', C));
  AssertFalse('the bare word', ParseRemoteCommand('qall', C));
  AssertFalse(ParseRemoteCommand('qall ', C));
  AssertFalse('no version', ParseRemoteCommand('lall 2 12 1', C));
  AssertFalse('what is done: 0 .. 2', ParseRemoteCommand('lall 3 12 1 9', C));
  AssertFalse('a space at the end', ParseRemoteCommand('lall 2 12 1 9 ', C));
  AssertFalse('a space at the end', ParseRemoteCommand('qall 17 ', C));
  AssertFalse('two spaces', ParseRemoteCommand('qall 17  4', C));
  AssertFalse('rows rise', ParseRemoteCommand('lall 2 12 1 9 5 3', C));
  AssertFalse('no row twice', ParseRemoteCommand('qall 17 4 4', C));
  AssertFalse(ParseRemoteCommand('qall 17 4 x', C));
  AssertFalse(ParseRemoteCommand('qall -1', C));
  S := 'qall 17';
  for I := 1 to REMOTE_SELECT_MAX do S := S + ' ' + IntToStr(I);
  AssertTrue('so many may be left out', ParseRemoteCommand(S, C));
  AssertEquals(REMOTE_SELECT_MAX, Length(C.Rows));
  AssertFalse('and not one more', ParseRemoteCommand(S + ' ' + IntToStr(REMOTE_SELECT_MAX + 1), C));
end;

procedure TTestRemoteLink.SeveralRowsKeepTheirLimits;
const
  BAD: array[0..26] of string = ('lsel', 'lsel ', 'lsel 0', 'lsel 0 1 2 3', 'lsel 0 1 2 3 ', 'lsel 3 1 2 3 4',
    'lsel 0 1 2 3 5 5', 'lsel 0 1 2 3 6 5', 'lsel 0 1 2 3 4 ', 'lsel 0 1 2 3  4', 'lsel 0 1 2 3 x', 'lsel 0 1 2 3 -1',
    'lsel 0 1 2 3 1234567890', 'lsel 0 1 2 3 4'#0, 'lsel x 1 2 3 4', 'lsel 0 1 2 3 4 5.5', 'Lsel 0 1 2 3 4',
    'qsel', 'qsel ', 'qsel 5 5', 'qsel 9 3', 'qsel a', 'qsel 1 ', 'qsel  1', 'Qsel 1', 'qsel 1'#9'2', 'qsel 1 2 -3');
  { the commands for one row take no more numbers than before }
  BAD_ONE: array[0..3] of string = ('qremove 1 2', 'ladd 1 2 3 4 5', 'lplay 1 2 3 4 5 6', 'qplay 1 2');
var
  C: TRemoteCommand;
  I: Integer;
  S: string;
begin
  for I := Low(BAD) to High(BAD) do
    AssertFalse('"' + BAD[I] + '"', ParseRemoteCommand(BAD[I], C));
  for I := Low(BAD_ONE) to High(BAD_ONE) do
    AssertFalse('"' + BAD_ONE[I] + '"', ParseRemoteCommand(BAD_ONE[I], C));
  { as many rows as the limit says, none more - also with the longest numbers }
  S := 'qsel';
  for I := 1 to REMOTE_SELECT_MAX do S := S + ' ' + IntToStr(I);
  AssertTrue(ParseRemoteCommand(S, C));
  AssertEquals(REMOTE_SELECT_MAX, Length(C.Rows));
  AssertFalse('one row too many', ParseRemoteCommand(S + ' ' + IntToStr(REMOTE_SELECT_MAX + 1), C));
  S := 'lsel 2 999999999 23 999999999';
  for I := 1 to REMOTE_SELECT_MAX do S := S + ' ' + IntToStr(REMOTE_NUMBER_MAX - REMOTE_SELECT_MAX + I);
  AssertTrue('the longest command there is', ParseRemoteCommand(S, C));
  AssertTrue(Length(S) <= REMOTE_SELECT_COMMAND_MAX);
  AssertEquals(REMOTE_SELECT_MAX, Length(C.Rows));
  AssertEquals(REMOTE_NUMBER_MAX, C.Rows[REMOTE_SELECT_MAX - 1]);
  AssertFalse(ParseRemoteCommand('qsel 1' + StringOfChar(' ', REMOTE_SELECT_COMMAND_MAX), C));
  AssertFalse(ParseRemoteCommand('qsel ' + StringOfChar('1', 100000), C));
  S := 'qsel';
  for I := 1 to 20000 do S := S + ' ' + IntToStr(I);
  AssertFalse('thousands of rows', ParseRemoteCommand(S, C));
end;

{ a queue item taken out is the n-th of its file in the queue: the n-th entry
  with that file leaves the playlist }
procedure TTestRemoteLists.TheEntriesThatLeaveWithQueueItems;
var
  Flags: TRemoteFlags;
begin
  AssertTrue(RemoteEntriesToDrop(['a', 'b', 'c', 'd'], ['a', 'b', 'c', 'd'], [False, True, False, True], Flags));
  AssertEquals(4, Length(Flags));
  AssertFalse(Flags[0]); AssertTrue(Flags[1]); AssertFalse(Flags[2]); AssertTrue(Flags[3]);
  { a file that is in the playlist three times: the copies meant, not the first ones }
  AssertTrue(RemoteEntriesToDrop(['a', 'b', 'a', 'c', 'a'], ['a', 'b', 'a', 'c', 'a'],
    [False, False, True, False, True], Flags));
  AssertFalse(Flags[0]); AssertFalse(Flags[1]); AssertTrue(Flags[2]); AssertFalse(Flags[3]); AssertTrue(Flags[4]);
  AssertTrue(RemoteEntriesToDrop(['a', 'b', 'a'], ['a', 'b', 'a'], [True, False, False], Flags));
  AssertTrue(Flags[0]); AssertFalse(Flags[2]);
  { a path is the same file whatever its capitals }
  AssertTrue(RemoteEntriesToDrop(['C:\Music\One.flac', 'c:\music\two.flac'], ['c:\music\one.FLAC', 'C:\MUSIC\TWO.flac'],
    [False, True], Flags));
  AssertFalse(Flags[0]); AssertTrue(Flags[1]);
  { nothing to take out: nothing leaves }
  AssertTrue(RemoteEntriesToDrop(['a', 'b'], ['a', 'b'], [False, False], Flags));
  AssertEquals(2, Length(Flags));
  AssertFalse(Flags[0] or Flags[1]);
  { an item the playlist has no entry for: nothing is done at all }
  AssertFalse(RemoteEntriesToDrop(['a', 'b', 'x'], ['a', 'b', 'c'], [True, False, True], Flags));
  AssertFalse('the second copy is not there', RemoteEntriesToDrop(['a', 'a'], ['a', 'b'], [False, True], Flags));
  AssertFalse('a flag for every item', RemoteEntriesToDrop(['a', 'b'], ['a', 'b'], [True], Flags));
  AssertTrue(RemoteEntriesToDrop([], [], [], Flags));
  AssertEquals(0, Length(Flags));
end;

procedure TTestRemoteLists.ATrackInTwoRowsGoesInOnce;
var
  Keep: TRemoteFlags;
begin
  Keep := RemoteFirstOfEach(['a', 'b', 'A', 'c', 'b', 'd']);
  AssertEquals(6, Length(Keep));
  AssertTrue(Keep[0]); AssertTrue(Keep[1]); AssertFalse('the same file in other capitals', Keep[2]);
  AssertTrue(Keep[3]); AssertFalse(Keep[4]); AssertTrue(Keep[5]);
  Keep := RemoteFirstOfEach(['a']);
  AssertEquals(1, Length(Keep)); AssertTrue(Keep[0]);
  AssertEquals(0, Length(RemoteFirstOfEach([])));
end;

initialization
  RegisterTest(TTestRemoteLink);
  RegisterTest(TTestRemoteLists);
  RegisterTest(TTestRemoteQr);
  RegisterTest(TTestRemoteProto);
  RegisterTest(TTestRemoteAccess);
  RegisterTest(TTestRemoteSite);

end.
