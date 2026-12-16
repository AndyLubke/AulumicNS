{ =============================================================================
  AulumicNS tests - TestAsf
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The ASF container reader: the media objects of the audio stream come out
  whole and in order with their times, whether an object is a packet's one
  payload, lies in pieces in several packets or shares a payload with
  others; what is lost is said; a seek finds the packet of a time; what the
  header says is compared with what the file holds; files that are no ASF
  files or whose header is damaged are refused, and damaged files never hang
  the reader or make it raise anything else. The files are built in memory.
  =============================================================================}
unit TestAsf;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ALAsf;

type
  { Builds an ASF file: a header for one audio stream, then data packets }
  TAsfMaker = class
  private
    FPackets: TMemoryStream;
    FCur: TMemoryStream;
    FCount: Integer;
    FPacketSize: Integer;
    FPacketCount: Integer;
    procedure Head(AStream: Integer; AKey: Boolean; ANumber, AOffset: Cardinal);
  public
    { the fields of the header, to be changed before Finish }
    AudioStream: Integer;          // 0: no audio stream
    FormatTag: Word;
    Channels, SampleRate, BlockAlign, Bits: Integer;
    Extra: TBytes;
    PrerollMs: Int64;
    Play100ns: Int64;
    SaidPackets: Int64;            // -1: as many as were written
    SaidDataSize: Int64;           // -1: as it is
    MinPacket, MaxPacket: Integer; // 0: the packet size
    WithEncryption, WithVideo, WithExtension, Spread, StreamEncrypted: Boolean;
    constructor Create(APacketSize: Integer);
    destructor Destroy; override;
    { a piece of an object as one of several payloads of the packet }
    procedure Piece(AStream: Integer; ANumber, AOffset, AObjSize, ATime: Cardinal; const AData: TBytes;
      AKey: Boolean = True);
    { whole objects that share a payload }
    procedure Shared(AStream: Integer; ANumber, ATime: Cardinal; ADelta: Byte; const AObjects: array of TBytes);
    { ends the packet being filled }
    procedure EndPacket(ASendTime: Cardinal);
    { a packet that is one payload to its end }
    procedure Single(AStream: Integer; ANumber, AOffset, AObjSize, ATime: Cardinal; const AData: TBytes);
    { a packet of bytes as they are, filled up to the packet size }
    procedure RawPacket(const ABytes: TBytes);
    function Finish: TBytes;
    property PacketSize: Integer read FPacketSize;
  end;

  TTestAsf = class(TTestCase)
  private
    function Bytes(ASeed, ASize: Integer): TBytes;
    function StreamOf(const B: TBytes): TMemoryStream;
    function Same(const AObj: TAsfObject; const AWant: TBytes): Boolean;
    function SimpleFile(AObjects: Integer; var AData: array of TBytes): TBytes;
    function Refused(const B: TBytes): string;
  published
    procedure TheNamesOfObjectsAreTheirBytes;
    procedure AFileOfOneObjectAPacketIsRead;
    procedure TheHeaderListsItsObjects;
    procedure ObjectsInPiecesComeOutWhole;
    procedure ObjectsThatShareAPayloadComeOutOneByOne;
    procedure ALostPieceDropsItsObjectAndIsSaid;
    procedure APacketThatMakesNoSenseIsPassedOverAndCounted;
    procedure SeekingFindsThePacketOfATime;
    procedure WhatTheHeaderSaysIsComparedWithTheFile;
    procedure WhatAFileHoldsIsToldNotRefused;
    procedure TheExtendedWaveFormatNamesItsCodec;
    procedure ADamagedPacketIsCountedOnceWhenReadAgain;
    procedure AFileThatIsNoAsfFileIsRefused;
    procedure ARefusedFileFreesTheStreamItWasGiven;
    procedure DamagedFilesNeverHangOrRaise;
  end;

implementation

const
  GUID_VIDEO = 'BC19EFC0-5B4D-11CF-A8FD-00805F5C442B';
  GUID_NO_CORRECTION = '20FB5700-5B55-11CF-A8FD-00805F5C442B';
  GUID_EXTENSION_RESERVED = 'ABD3D211-A9BA-11CF-8EE6-00C00C205365';

procedure W8(S: TStream; V: Byte);
begin
  S.WriteBuffer(V, 1);
end;

procedure W16(S: TStream; V: Word);
begin
  V := NtoLE(V);
  S.WriteBuffer(V, 2);
end;

procedure W32(S: TStream; V: Cardinal);
begin
  V := NtoLE(V);
  S.WriteBuffer(V, 4);
end;

procedure W64(S: TStream; V: Int64);
begin
  V := NtoLE(V);
  S.WriteBuffer(V, 8);
end;

procedure WGuid(S: TStream; const AText: string);
var
  G: TAsfGuid;
begin
  G := AsfGuid(AText);
  S.WriteBuffer(G[0], 16);
end;

procedure WBytes(S: TStream; const B: TBytes);
begin
  if Length(B) > 0 then
    S.WriteBuffer(B[0], Length(B));
end;

procedure WZeros(S: TStream; ACount: Integer);
var
  I: Integer;
begin
  for I := 1 to ACount do
    W8(S, 0);
end;

{ ---- TAsfMaker ---- }

constructor TAsfMaker.Create(APacketSize: Integer);
begin
  inherited Create;
  FPacketSize := APacketSize;
  FPackets := TMemoryStream.Create;
  FCur := TMemoryStream.Create;
  AudioStream := 1;
  FormatTag := ASF_TAG_WMA_LOSSLESS;
  Channels := 2;
  SampleRate := 44100;
  BlockAlign := 512;
  Bits := 16;
  PrerollMs := 0;
  Play100ns := 100000000;
  SaidPackets := -1;
  SaidDataSize := -1;
end;

destructor TAsfMaker.Destroy;
begin
  FCur.Free;
  FPackets.Free;
  inherited Destroy;
end;

{ the fields in front of every payload: the stream, the object's number in
  one byte, the offset in four, the count of the bytes that follow in one }
procedure TAsfMaker.Head(AStream: Integer; AKey: Boolean; ANumber, AOffset: Cardinal);
begin
  if AKey then
    W8(FCur, Byte(AStream) or $80)
  else
    W8(FCur, Byte(AStream));
  W8(FCur, Byte(ANumber));
  W32(FCur, AOffset);
end;

procedure TAsfMaker.Piece(AStream: Integer; ANumber, AOffset, AObjSize, ATime: Cardinal; const AData: TBytes;
  AKey: Boolean);
begin
  Head(AStream, AKey, ANumber, AOffset);
  W8(FCur, 8);
  W32(FCur, AObjSize);
  W32(FCur, ATime);
  W16(FCur, Word(Length(AData)));
  WBytes(FCur, AData);
  Inc(FCount);
end;

procedure TAsfMaker.Shared(AStream: Integer; ANumber, ATime: Cardinal; ADelta: Byte; const AObjects: array of TBytes);
var
  I, Total: Integer;
begin
  Head(AStream, True, ANumber, ATime);
  W8(FCur, 1);
  W8(FCur, ADelta);
  Total := 0;
  for I := 0 to High(AObjects) do
    Inc(Total, 1 + Length(AObjects[I]));
  W16(FCur, Word(Total));
  for I := 0 to High(AObjects) do
  begin
    W8(FCur, Byte(Length(AObjects[I])));
    WBytes(FCur, AObjects[I]);
  end;
  Inc(FCount);
end;

procedure TAsfMaker.EndPacket(ASendTime: Cardinal);
var
  Used: Integer;
begin
  { three bytes of error correction, the flags (several payloads, the
    padding said in two bytes), how the payload fields are written }
  Used := 3 + 2 + 2 + 4 + 2 + 1 + Integer(FCur.Size);
  if Used > FPacketSize then
    raise Exception.Create('The test packet is too full');
  W8(FPackets, $82);
  W16(FPackets, 0);
  W8(FPackets, $11);
  W8(FPackets, $5D);
  W16(FPackets, Word(FPacketSize - Used));
  W32(FPackets, ASendTime);
  W16(FPackets, 0);
  W8(FPackets, $80 or Byte(FCount));
  FPackets.CopyFrom(FCur, 0);
  WZeros(FPackets, FPacketSize - Used);
  FCur.Clear;
  FCount := 0;
  Inc(FPacketCount);
end;

procedure TAsfMaker.Single(AStream: Integer; ANumber, AOffset, AObjSize, ATime: Cardinal; const AData: TBytes);
var
  Used: Integer;
begin
  Used := 3 + 2 + 2 + 4 + 2 + 1 + 1 + 4 + 1 + 8 + Length(AData);
  if Used > FPacketSize then
    raise Exception.Create('The test packet is too full');
  W8(FPackets, $82);
  W16(FPackets, 0);
  W8(FPackets, $10);
  W8(FPackets, $5D);
  W16(FPackets, Word(FPacketSize - Used));
  W32(FPackets, ATime);
  W16(FPackets, 0);
  W8(FPackets, Byte(AStream) or $80);
  W8(FPackets, Byte(ANumber));
  W32(FPackets, AOffset);
  W8(FPackets, 8);
  W32(FPackets, AObjSize);
  W32(FPackets, ATime);
  WBytes(FPackets, AData);
  WZeros(FPackets, FPacketSize - Used);
  Inc(FPacketCount);
end;

procedure TAsfMaker.RawPacket(const ABytes: TBytes);
begin
  WBytes(FPackets, ABytes);
  WZeros(FPackets, FPacketSize - Length(ABytes));
  Inc(FPacketCount);
end;

function TAsfMaker.Finish: TBytes;
var
  H, F: TMemoryStream;
  Objects: Integer;
  Said, DataSize: Int64;
  MinP, MaxP: Integer;

  procedure StreamObject(ANumber: Integer; const AKind: string; AAudio: Boolean);
  var
    TypeLen, CorrLen: Integer;
    Flags: Word;
  begin
    if AAudio then TypeLen := 18 + Length(Extra) else TypeLen := 4;
    if AAudio and Spread then CorrLen := 8 else CorrLen := 0;
    WGuid(H, ASF_GUID_STREAM_PROPERTIES);
    W64(H, 24 + 54 + TypeLen + CorrLen);
    WGuid(H, AKind);
    if AAudio and Spread then WGuid(H, ASF_GUID_AUDIO_SPREAD) else WGuid(H, GUID_NO_CORRECTION);
    W64(H, 0);
    W32(H, TypeLen);
    W32(H, CorrLen);
    Flags := Word(ANumber);
    if AAudio and StreamEncrypted then Flags := Flags or $8000;
    W16(H, Flags);
    W32(H, 0);
    if AAudio then
    begin
      W16(H, FormatTag);
      W16(H, Word(Channels));
      W32(H, Cardinal(SampleRate));
      W32(H, Cardinal(SampleRate * Channels * Bits div 8));
      W16(H, Word(BlockAlign));
      W16(H, Word(Bits));
      W16(H, Word(Length(Extra)));
      WBytes(H, Extra);
      if Spread then
      begin
        W8(H, 4);
        W16(H, Word(BlockAlign));
        W16(H, Word(BlockAlign));
        W16(H, 1);
        W8(H, 0);
      end;
    end
    else
      W32(H, 0);
    Inc(Objects);
  end;

begin
  if FCount > 0 then
    EndPacket(0);
  H := TMemoryStream.Create;
  F := TMemoryStream.Create;
  try
    Objects := 0;
    Said := SaidPackets;
    if Said < 0 then Said := FPacketCount;
    MinP := MinPacket;
    if MinP = 0 then MinP := FPacketSize;
    MaxP := MaxPacket;
    if MaxP = 0 then MaxP := FPacketSize;
    { the file's properties }
    WGuid(H, ASF_GUID_FILE_PROPERTIES);
    W64(H, 24 + 80);
    WZeros(H, 16);
    W64(H, 0);
    W64(H, 0);
    W64(H, Said);
    W64(H, Play100ns);
    W64(H, Play100ns);
    W64(H, PrerollMs);
    W32(H, 2);
    W32(H, Cardinal(MinP));
    W32(H, Cardinal(MaxP));
    W32(H, 1411200);
    Inc(Objects);
    if WithVideo then
      StreamObject(2, GUID_VIDEO, False);
    if AudioStream > 0 then
      StreamObject(AudioStream, ASF_GUID_AUDIO_MEDIA, True);
    if WithExtension then
    begin
      { the extension with one object inside: 30 bytes of padding }
      WGuid(H, ASF_GUID_HEADER_EXTENSION);
      W64(H, 46 + 30);
      WGuid(H, GUID_EXTENSION_RESERVED);
      W16(H, 6);
      W32(H, 30);
      WGuid(H, ASF_GUID_PADDING);
      W64(H, 30);
      WZeros(H, 6);
      Inc(Objects);
    end;
    if WithEncryption then
    begin
      WGuid(H, ASF_GUID_ENCRYPTION);
      W64(H, 24 + 16);
      WZeros(H, 16);
      Inc(Objects);
    end;

    WGuid(F, ASF_GUID_HEADER);
    W64(F, 30 + H.Size);
    W32(F, Cardinal(Objects));
    W8(F, 1);
    W8(F, 2);
    F.CopyFrom(H, 0);
    DataSize := SaidDataSize;
    if DataSize < 0 then DataSize := 50 + FPackets.Size;
    WGuid(F, ASF_GUID_DATA);
    W64(F, DataSize);
    WZeros(F, 16);
    W64(F, Said);
    W16(F, $0101);
    F.CopyFrom(FPackets, 0);
    Result := nil;
    SetLength(Result, F.Size);
    Move(F.Memory^, Result[0], F.Size);
  finally
    F.Free;
    H.Free;
  end;
end;

{ ---- TTestAsf ---- }

function TTestAsf.Bytes(ASeed, ASize: Integer): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, ASize);
  for I := 0 to ASize - 1 do
    Result[I] := Byte((ASeed * 131 + I * 7 + (I shr 8) * 3) and $FF);
end;

function TTestAsf.StreamOf(const B: TBytes): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if Length(B) > 0 then
    Result.WriteBuffer(B[0], Length(B));
  Result.Position := 0;
end;

function TTestAsf.Same(const AObj: TAsfObject; const AWant: TBytes): Boolean;
begin
  Result := (AObj.Size = Length(AWant)) and ((AObj.Size = 0) or CompareMem(AObj.Data, @AWant[0], AObj.Size));
end;

{ AObjects objects of 300 bytes, one in each packet, 100 ms apart; a run-in
  of 3 s in every time }
function TTestAsf.SimpleFile(AObjects: Integer; var AData: array of TBytes): TBytes;
var
  M: TAsfMaker;
  I: Integer;
begin
  M := TAsfMaker.Create(400);
  try
    M.PrerollMs := 3000;
    M.Play100ns := (Int64(AObjects) * 100 + 3000) * 10000;
    M.Extra := Bytes(99, 18);
    for I := 0 to AObjects - 1 do
    begin
      AData[I] := Bytes(I, 300);
      M.Single(1, Cardinal(I and $FF), 0, 300, Cardinal(3000 + I * 100), AData[I]);
    end;
    Result := M.Finish;
  finally
    M.Free;
  end;
end;

function TTestAsf.Refused(const B: TBytes): string;
begin
  Result := '';
  try
    TAsfReader.Create(StreamOf(B), True).Free;
  except
    on E: EAsfError do
      Result := E.Message;
  end;
end;

procedure TTestAsf.TheNamesOfObjectsAreTheirBytes;
const
  HEADER: array[0..15] of Byte = ($30, $26, $B2, $75, $8E, $66, $CF, $11, $A6, $D9, $00, $AA, $00, $62, $CE, $6C);
  FILE_PROPS: array[0..15] of Byte = ($A1, $DC, $AB, $8C, $47, $A9, $CF, $11, $8E, $E4, $00, $C0, $0C, $20, $53, $65);
var
  G: TAsfGuid;
  S: TMemoryStream;
  Said: string;
begin
  G := AsfGuid(ASF_GUID_HEADER);
  AssertTrue('the header object as real files begin', CompareMem(@G[0], @HEADER[0], 16));
  G := AsfGuid(ASF_GUID_FILE_PROPERTIES);
  AssertTrue('the file properties', CompareMem(@G[0], @FILE_PROPS[0], 16));
  AssertTrue(AsfSameGuid(AsfGuid('75b22630-668e-11cf-a6d9-00aa0062ce6c'), AsfGuid(ASF_GUID_HEADER)));
  AssertFalse(AsfSameGuid(AsfGuid(ASF_GUID_DATA), AsfGuid(ASF_GUID_HEADER)));
  Said := '';
  try
    AsfGuid('75B22630-668E');
  except
    on E: EAsfError do Said := E.Message;
  end;
  AssertTrue('a name that is too short is refused', Said <> '');
  AssertEquals('WMA Lossless', AsfCodecName(ASF_TAG_WMA_LOSSLESS));
  AssertEquals('WMA', AsfCodecName(ASF_TAG_WMA2));
  AssertEquals('WMA Pro', AsfCodecName(ASF_TAG_WMA_PRO));
  AssertEquals('WMA Voice', AsfCodecName(ASF_TAG_WMA_VOICE));
  AssertEquals('codec 0055', AsfCodecName($55));
  S := TMemoryStream.Create;
  try
    S.WriteBuffer(HEADER[0], 16);
    S.Position := 7;
    AssertTrue(AsfLooksLikeFile(S));
    AssertEquals('the position is left where it was', 7, Integer(S.Position));
    S.Clear;
    S.WriteBuffer(FILE_PROPS[0], 16);
    AssertFalse(AsfLooksLikeFile(S));
  finally
    S.Free;
  end;
end;

procedure TTestAsf.AFileOfOneObjectAPacketIsRead;
var
  Data: array[0..19] of TBytes;
  R: TAsfReader;
  O: TAsfObject;
  I: Integer;
  Want: TBytes;
begin
  R := TAsfReader.Create(StreamOf(SimpleFile(20, Data)), True);
  try
    AssertEquals(1, R.Audio.StreamNumber);
    AssertEquals(ASF_TAG_WMA_LOSSLESS, Integer(R.Audio.FormatTag));
    AssertEquals(2, R.Audio.Channels);
    AssertEquals(44100, R.Audio.SampleRate);
    AssertEquals(16, R.Audio.BitsPerSample);
    AssertEquals(512, R.Audio.BlockAlign);
    Want := Bytes(99, 18);
    AssertEquals('the bytes of the codec', 18, Length(R.Audio.Extra));
    AssertTrue(CompareMem(@R.Audio.Extra[0], @Want[0], 18));
    AssertFalse(R.Audio.Encrypted);
    AssertFalse(R.Audio.Interleaved);
    AssertFalse(R.Protected_);
    AssertEquals(1, R.AudioStreams);
    AssertEquals(0, R.OtherStreams);
    AssertEquals(400, R.PacketSize);
    AssertEquals(20, Integer(R.PacketCount));
    AssertEquals('the length without the run-in', Int64(20000000), R.Duration100ns);
    for I := 0 to 19 do
    begin
      AssertTrue(Format('object %d', [I]), R.ReadObject(O));
      AssertTrue(Format('object %d: its bytes', [I]), Same(O, Data[I]));
      AssertEquals(Format('object %d: its time without the run-in', [I]), Int64(I) * 100, O.TimeMs);
      AssertEquals(Int64(I), O.Packet);
      AssertTrue(O.KeyFrame);
      AssertFalse('nothing was lost', O.AfterGap);
    end;
    AssertFalse('the end', R.ReadObject(O));
    AssertFalse('and it stays the end', R.ReadObject(O));
    AssertEquals(0, R.DamagedPackets);
    R.Rewind;
    AssertTrue(R.ReadObject(O));
    AssertTrue('the first object again', Same(O, Data[0]));
  finally
    R.Free;
  end;
end;

procedure TTestAsf.TheHeaderListsItsObjects;
var
  M: TAsfMaker;
  R: TAsfReader;
  I, Inside: Integer;
  B: TBytes;
  HasPadding: Boolean;
  O: TAsfHeaderObject;
  Said: string;
begin
  M := TAsfMaker.Create(400);
  try
    M.WithExtension := True;
    M.WithVideo := True;
    M.Single(1, 0, 0, 100, 0, Bytes(1, 100));
    B := M.Finish;
  finally
    M.Free;
  end;
  R := TAsfReader.Create(StreamOf(B), True);
  try
    AssertEquals('file properties, two streams, the extension and what is in it', 5, R.HeaderObjectCount);
    AssertEquals(1, R.OtherStreams);
    Inside := 0;
    HasPadding := False;
    for I := 0 to R.HeaderObjectCount - 1 do
    begin
      O := R.HeaderObjects[I];
      AssertTrue('inside the header', (O.Pos >= 30) and (O.Pos + O.Size <= R.HeaderSize));
      AssertTrue('it begins with its name', CompareMem(@B[O.Pos], @O.Guid[0], 16));
      if O.InExtension then
      begin
        Inc(Inside);
        HasPadding := AsfSameGuid(O.Guid, AsfGuid(ASF_GUID_PADDING)) and (O.Size = 30);
      end;
    end;
    AssertEquals(1, Inside);
    AssertTrue('the object inside the extension', HasPadding);
    AssertTrue(AsfSameGuid(R.HeaderObjects[0].Guid, AsfGuid(ASF_GUID_FILE_PROPERTIES)));
    Said := '';
    try
      R.HeaderObjects[5];
    except
      on E: EAsfError do Said := E.Message;
    end;
    AssertTrue('no object behind the last', Said <> '');
  finally
    R.Free;
  end;
end;

{ Objects of 2500 bytes in packets of 1000, with the payloads of another
  stream between their pieces }
procedure TTestAsf.ObjectsInPiecesComeOutWhole;
const
  COUNT = 12;
  PIECE = 400;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  Data: array[0..COUNT - 1] of TBytes;
  I, At, N, InPacket: Integer;
  B: TBytes;
begin
  M := TAsfMaker.Create(1000);
  try
    M.WithVideo := True;
    InPacket := 0;
    for I := 0 to COUNT - 1 do
    begin
      Data[I] := Bytes(I + 40, 2500);
      At := 0;
      while At < 2500 do
      begin
        N := 2500 - At;
        if N > PIECE then N := PIECE;
        M.Piece(1, Cardinal(I), Cardinal(At), 2500, Cardinal(I * 50), Copy(Data[I], At, N));
        Inc(At, N);
        Inc(InPacket);
        if InPacket = 2 then
        begin
          { something of the other stream in every second packet }
          if Odd(I) then
            M.Piece(2, Cardinal(I), 0, 20, 0, Bytes(7, 20));
          M.EndPacket(Cardinal(I * 50));
          InPacket := 0;
        end;
      end;
    end;
    B := M.Finish;
  finally
    M.Free;
  end;
  R := TAsfReader.Create(StreamOf(B), True);
  try
    for I := 0 to COUNT - 1 do
    begin
      AssertTrue(Format('object %d', [I]), R.ReadObject(O));
      AssertTrue(Format('object %d: its bytes, put together', [I]), Same(O, Data[I]));
      AssertEquals(Int64(I) * 50, O.TimeMs);
      AssertFalse(O.AfterGap);
    end;
    AssertFalse(R.ReadObject(O));
    AssertEquals(0, R.DamagedPackets);
  finally
    R.Free;
  end;
end;

procedure TTestAsf.ObjectsThatShareAPayloadComeOutOneByOne;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  A, B_, C, D: TBytes;
  F: TBytes;
begin
  A := Bytes(1, 60);
  B_ := Bytes(2, 61);
  C := Bytes(3, 62);
  D := Bytes(4, 200);
  M := TAsfMaker.Create(600);
  try
    M.PrerollMs := 100;
    M.Shared(1, 0, 1100, 23, [A, B_, C]);
    M.Piece(1, 3, 0, 200, 1200, D);
    M.EndPacket(1100);
    F := M.Finish;
  finally
    M.Free;
  end;
  R := TAsfReader.Create(StreamOf(F), True);
  try
    AssertTrue(R.ReadObject(O));
    AssertTrue(Same(O, A));
    AssertEquals('the first time', Int64(1000), O.TimeMs);
    AssertTrue(R.ReadObject(O));
    AssertTrue(Same(O, B_));
    AssertEquals('a step later', Int64(1023), O.TimeMs);
    AssertTrue(R.ReadObject(O));
    AssertTrue(Same(O, C));
    AssertEquals(Int64(1046), O.TimeMs);
    AssertTrue(R.ReadObject(O));
    AssertTrue('the object in a payload of its own behind them', Same(O, D));
    AssertEquals(Int64(1100), O.TimeMs);
    AssertFalse(R.ReadObject(O));
    AssertEquals(0, R.DamagedPackets);
  finally
    R.Free;
  end;
end;

procedure TTestAsf.ALostPieceDropsItsObjectAndIsSaid;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  D0, D1, D2, D3: TBytes;
  F: TBytes;
begin
  D0 := Bytes(1, 300);
  D1 := Bytes(2, 600);
  D2 := Bytes(3, 300);
  D3 := Bytes(4, 600);
  M := TAsfMaker.Create(500);
  try
    M.Piece(1, 0, 0, 300, 0, D0);
    M.EndPacket(0);
    { the second object: its first half, and nothing more }
    M.Piece(1, 1, 0, 600, 100, Copy(D1, 0, 300));
    M.EndPacket(100);
    M.Piece(1, 2, 0, 300, 200, D2);
    M.EndPacket(200);
    { the fourth: its second half alone, then a piece at a wrong place }
    M.Piece(1, 3, 300, 600, 300, Copy(D3, 300, 300));
    M.EndPacket(300);
    M.Piece(1, 4, 0, 300, 400, D0);
    M.EndPacket(400);
    { the sixth: its first half, then a piece that is not at its place }
    M.Piece(1, 5, 0, 600, 500, Copy(D1, 0, 300));
    M.EndPacket(500);
    M.Piece(1, 5, 250, 600, 500, Copy(D1, 300, 300));
    M.EndPacket(500);
    M.Piece(1, 6, 0, 300, 600, D2);
    M.EndPacket(600);
    { a piece longer than the object it says it belongs to }
    M.Piece(1, 7, 0, 100, 700, D0);
    M.EndPacket(700);
    M.Piece(1, 8, 0, 300, 800, D2);
    M.EndPacket(800);
    F := M.Finish;
  finally
    M.Free;
  end;
  R := TAsfReader.Create(StreamOf(F), True);
  try
    AssertTrue(R.ReadObject(O));
    AssertTrue(Same(O, D0));
    AssertFalse(O.AfterGap);
    AssertTrue(R.ReadObject(O));
    AssertTrue('the object behind the one that never ended', Same(O, D2));
    AssertTrue('says that something was lost', O.AfterGap);
    AssertEquals(Int64(200), O.TimeMs);
    AssertTrue(R.ReadObject(O));
    AssertTrue('the object behind a piece without its beginning', Same(O, D0));
    AssertTrue(O.AfterGap);
    AssertTrue(R.ReadObject(O));
    AssertTrue('the object behind one with a piece at a wrong place', Same(O, D2));
    AssertEquals(Int64(600), O.TimeMs);
    AssertTrue(O.AfterGap);
    AssertTrue(R.ReadObject(O));
    AssertTrue('the object behind a piece longer than its object', Same(O, D2));
    AssertEquals(Int64(800), O.TimeMs);
    AssertTrue(O.AfterGap);
    AssertFalse(R.ReadObject(O));
    AssertEquals('the packets themselves were good', 0, R.DamagedPackets);
  finally
    R.Free;
  end;
end;

procedure TTestAsf.APacketThatMakesNoSenseIsPassedOverAndCounted;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  D: TBytes;
  F, Bad: TBytes;
  K: Integer;
begin
  D := Bytes(5, 300);
  for K := 0 to 3 do
  begin
    M := TAsfMaker.Create(500);
    try
      M.Single(1, 0, 0, 300, 0, D);
      Bad := nil;
      case K of
        0:
          begin
            { more padding than the packet is long }
            SetLength(Bad, 12);
            Bad[0] := $82; Bad[3] := $10; Bad[4] := $5D; Bad[5] := $FF; Bad[6] := $FF;
          end;
        1:
          begin
            { a payload that is longer than what is left }
            SetLength(Bad, 31);
            Bad[0] := $82; Bad[3] := $11; Bad[4] := $5D; Bad[5] := 0; Bad[6] := 0;
            Bad[13] := $81; Bad[14] := $81; Bad[20] := 8; Bad[21] := 100; Bad[29] := $FF; Bad[30] := $FF;
          end;
        2:
          { nothing but zeros: a length of bytes that say nothing }
          SetLength(Bad, 8);
        3:
          begin
            { bytes in front that reach behind the packet's fields }
            SetLength(Bad, 500);
            FillChar(Bad[0], 500, $8F);
          end;
      end;
      M.RawPacket(Bad);
      M.Single(1, 2, 0, 300, 200, D);
      F := M.Finish;
    finally
      M.Free;
    end;
    R := TAsfReader.Create(StreamOf(F), True);
    try
      AssertTrue(R.ReadObject(O));
      AssertFalse(O.AfterGap);
      AssertTrue(Format('case %d: the object behind the packet', [K]), R.ReadObject(O));
      AssertTrue(Same(O, D));
      AssertEquals(Int64(200), O.TimeMs);
      if K <> 2 then
      begin
        AssertTrue(Format('case %d: it says that something was lost', [K]), O.AfterGap);
        AssertEquals(Format('case %d: the packet is counted', [K]), 1, R.DamagedPackets);
      end;
      AssertFalse(R.ReadObject(O));
    finally
      R.Free;
    end;
  end;
end;

procedure TTestAsf.SeekingFindsThePacketOfATime;
const
  COUNT = 200;
var
  Data: array[0..COUNT - 1] of TBytes;
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  F: TBytes;
  T, Want: Integer;
  I: Integer;
begin
  { one object a packet, 100 ms apart }
  R := TAsfReader.Create(StreamOf(SimpleFile(COUNT, Data)), True);
  try
    T := -50;
    while T <= COUNT * 100 + 500 do
    begin
      R.SeekTime(T);
      Want := T div 100;
      if T < 0 then Want := 0;
      if Want > COUNT - 1 then Want := COUNT - 1;
      AssertTrue(Format('time %d', [T]), R.ReadObject(O));
      AssertTrue(Format('time %d: object %d', [T, Want]), Same(O, Data[Want]));
      AssertEquals(Int64(Want) * 100, O.TimeMs);
      AssertFalse('the object begins its packet: nothing was passed over', O.AfterGap);
      if Want < COUNT - 1 then
      begin
        AssertTrue(R.ReadObject(O));
        AssertTrue('and the one behind it follows', Same(O, Data[Want + 1]));
      end;
      Inc(T, 37);
    end;
    AssertEquals('a look for a packet counts none as damaged', 0, R.DamagedPackets);
  finally
    R.Free;
  end;

  { objects of three packets each, and packets of the other stream alone
    between them: a seek lands on the packet in which an object begins, and
    the pieces in front of it are passed over }
  M := TAsfMaker.Create(500);
  try
    M.WithVideo := True;
    for I := 0 to 39 do
    begin
      Data[I] := Bytes(I + 3, 900);
      M.Piece(1, Cardinal(I), 0, 900, Cardinal(I * 200), Copy(Data[I], 0, 300));
      M.EndPacket(Cardinal(I * 200));
      M.Piece(2, Cardinal(I), 0, 50, 0, Bytes(9, 50));
      M.EndPacket(Cardinal(I * 200));
      M.Piece(1, Cardinal(I), 300, 900, Cardinal(I * 200), Copy(Data[I], 300, 300));
      M.EndPacket(Cardinal(I * 200));
      M.Piece(1, Cardinal(I), 600, 900, Cardinal(I * 200), Copy(Data[I], 600, 300));
      M.EndPacket(Cardinal(I * 200));
    end;
    F := M.Finish;
  finally
    M.Free;
  end;
  R := TAsfReader.Create(StreamOf(F), True);
  try
    T := 0;
    while T <= 40 * 200 + 300 do
    begin
      R.SeekTime(T);
      Want := T div 200;
      if Want > 39 then Want := 39;
      AssertTrue(Format('time %d', [T]), R.ReadObject(O));
      AssertTrue(Format('time %d: object %d, whole', [T, Want]), Same(O, Data[Want]));
      AssertEquals(Int64(Want) * 4, O.Packet);
      Inc(T, 61);
    end;
  finally
    R.Free;
  end;
end;

procedure TTestAsf.WhatTheHeaderSaysIsComparedWithTheFile;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  F: TBytes;
  K, N: Integer;
begin
  for K := 0 to 4 do
  begin
    M := TAsfMaker.Create(400);
    try
      for N := 0 to 4 do
        M.Single(1, Cardinal(N), 0, 100, Cardinal(N * 10), Bytes(N, 100));
      case K of
        0: M.SaidPackets := 5000000;          // far more packets than there are
        1: M.SaidPackets := 0;                // none said
        2: M.SaidDataSize := 0;               // the size of the data not said
        3: M.SaidDataSize := Int64(1) shl 40; // or beyond the file
        4:
          begin
            M.PrerollMs := 5000;              // a length shorter than its run-in
            M.Play100ns := 10000000;
          end;
      end;
      F := M.Finish;
    finally
      M.Free;
    end;
    { a file cut off in its last packet }
    if K = 0 then
      SetLength(F, Length(F) - 150);
    R := TAsfReader.Create(StreamOf(F), True);
    try
      N := 0;
      while R.ReadObject(O) do
        Inc(N);
      if K = 0 then
      begin
        AssertEquals('the packets that are whole', 4, Integer(R.PacketCount));
        AssertEquals(4, N);
      end
      else
      begin
        AssertEquals(Format('case %d: the packets the file holds', [K]), 5, Integer(R.PacketCount));
        AssertEquals(5, N);
      end;
      if K = 4 then
        AssertEquals('no length', Int64(0), R.Duration100ns);
    finally
      R.Free;
    end;
  end;
end;

procedure TTestAsf.WhatAFileHoldsIsToldNotRefused;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  F: TBytes;
  K: Integer;
begin
  for K := 0 to 4 do
  begin
    M := TAsfMaker.Create(400);
    try
      case K of
        0: M.WithEncryption := True;
        1: M.AudioStream := 0;
        2: M.FormatTag := ASF_TAG_WMA2;
        3: M.Spread := True;
        4: M.StreamEncrypted := True;
      end;
      if K = 1 then
        M.WithVideo := True;
      M.Single(1, 0, 0, 100, 0, Bytes(1, 100));
      F := M.Finish;
    finally
      M.Free;
    end;
    R := TAsfReader.Create(StreamOf(F), True);
    try
      AssertEquals(Format('case %d', [K]), K = 0, R.Protected_);
      case K of
        1:
          begin
            AssertEquals('no audio stream', 0, R.Audio.StreamNumber);
            AssertEquals(0, R.AudioStreams);
            AssertEquals(1, R.OtherStreams);
            AssertFalse('and nothing to hand out', R.ReadObject(O));
          end;
        2: AssertEquals('WMA', AsfCodecName(R.Audio.FormatTag));
        3: AssertTrue('sound spread over packets', R.Audio.Interleaved);
        4: AssertTrue('the stream says it is encrypted', R.Audio.Encrypted);
      end;
    finally
      R.Free;
    end;
  end;
end;

{ A stream written with the extended wave format says its codec in a name
  of 16 bytes; the codec's own bytes follow it }
{ A damaged packet read again (after a rewind or a seek) is not counted
  again: the count says how many packets of the file are damaged }
procedure TTestAsf.ADamagedPacketIsCountedOnceWhenReadAgain;
var
  M: TAsfMaker;
  R: TAsfReader;
  O: TAsfObject;
  F, D, Bad: TBytes;
  K: Integer;
begin
  D := Bytes(5, 300);
  Bad := nil;
  SetLength(Bad, 500);
  FillChar(Bad[0], 500, $8F);
  M := TAsfMaker.Create(1000);
  try
    M.Single(1, 0, 0, 300, 0, D);
    M.RawPacket(Bad);
    M.Single(1, 2, 0, 300, 200, D);
    F := M.Finish;
  finally
    M.Free;
  end;
  R := TAsfReader.Create(StreamOf(F), True);
  try
    for K := 1 to 3 do
    begin
      while R.ReadObject(O) do
        ;
      AssertEquals(Format('read %d times: one damaged packet', [K]), 1, R.DamagedPackets);
      if K = 1 then
        R.Rewind
      else
        R.SeekPacket(1);
    end;
    AssertTrue('the packets were read again', R.PacketsLoaded >= 7);
  finally
    R.Free;
  end;
end;

procedure TTestAsf.TheExtendedWaveFormatNamesItsCodec;
const
  TAIL: array[0..13] of Byte = ($00, $00, $00, $00, $10, $00, $80, $00, $00, $AA, $00, $38, $9B, $71);
var
  M: TAsfMaker;
  R: TAsfReader;
  F, Own, X: TBytes;
  K: Integer;
begin
  Own := Bytes(99, 18);
  for K := 0 to 1 do
  begin
    X := nil;
    SetLength(X, 22);
    X[0] := 24;                             // the bits in use
    X[2] := $3F;                            // six speakers
    X[6] := $63;                            // the codec: 0163
    X[7] := $01;
    Move(TAIL[0], X[8], 14);
    if K = 1 then
      X[12] := $11;                         // a name of another family
    SetLength(X, 40);
    Move(Own[0], X[22], 18);
    M := TAsfMaker.Create(400);
    try
      M.FormatTag := $FFFE;
      M.Extra := X;
      M.Single(1, 0, 0, 100, 0, Bytes(1, 100));
      F := M.Finish;
    finally
      M.Free;
    end;
    R := TAsfReader.Create(StreamOf(F), True);
    try
      if K = 0 then
      begin
        AssertEquals('the codec the name says', ASF_TAG_WMA_LOSSLESS, R.Audio.FormatTag);
        AssertEquals('the codec''s own bytes alone', 18, Length(R.Audio.Extra));
        AssertTrue(CompareMem(@R.Audio.Extra[0], @Own[0], 18));
      end
      else
      begin
        AssertEquals('a name that is none of the family: as it is', $FFFE, R.Audio.FormatTag);
        AssertEquals(40, Length(R.Audio.Extra));
      end;
    finally
      R.Free;
    end;
  end;
end;

procedure TTestAsf.AFileThatIsNoAsfFileIsRefused;var
  M: TAsfMaker;
  Good, B: TBytes;
  Said: string;
  Big: Int64;
begin
  M := TAsfMaker.Create(400);
  try
    M.Single(1, 0, 0, 100, 0, Bytes(1, 100));
    Good := M.Finish;
  finally
    M.Free;
  end;
  AssertEquals('the good file is taken', '', Refused(Good));

  AssertTrue('an empty file', Pos('not a Windows Media', Refused(nil)) > 0);
  B := Bytes(3, 500);
  AssertTrue('other bytes', Pos('not a Windows Media', Refused(B)) > 0);
  B := Copy(Good, 0, 20);
  AssertTrue('a file that ends in its first object', Pos('not a Windows Media', Refused(B)) > 0);

  { a header that says it is longer than the file }
  B := Copy(Good, 0, Length(Good));
  Big := NtoLE(Int64(Length(Good)) + 1);
  Move(Big, B[16], 8);
  AssertTrue('a header beyond the file', Pos('damaged', Refused(B)) > 0);
  { an object that says it is longer than the header }
  B := Copy(Good, 0, Length(Good));
  Big := NtoLE(Int64(1) shl 50);
  Move(Big, B[30 + 16], 8);
  AssertTrue('an object beyond the header', Pos('damaged', Refused(B)) > 0);
  { an object that ends behind the header, though its size is less than the
    header's }
  B := Copy(Good, 0, Length(Good));
  Big := NtoLE(Int64(104 + 8));
  Move(Big, B[30 + 16], 8);
  Big := 0;
  Move(B[16], Big, 8);
  Big := NtoLE(Int64(30 + 104 + 4));
  Move(Big, B[16], 8);
  AssertTrue('an object that ends behind the header', Pos('damaged', Refused(B)) > 0);
  { an object too short to be one }
  B := Copy(Good, 0, Length(Good));
  Big := NtoLE(Int64(10));
  Move(Big, B[30 + 16], 8);
  AssertTrue('an object of ten bytes', Pos('damaged', Refused(B)) > 0);
  { the largest number there is }
  B := Copy(Good, 0, Length(Good));
  FillChar(B[30 + 16], 8, $FF);
  AssertTrue('a size of all ones', Pos('damaged', Refused(B)) > 0);

  M := TAsfMaker.Create(400);
  try
    M.MaxPacket := 800;
    M.Single(1, 0, 0, 100, 0, Bytes(1, 100));
    B := M.Finish;
  finally
    M.Free;
  end;
  Said := Refused(B);
  AssertTrue('packets of changing sizes: ' + Said, Pos('changing sizes', Said) > 0);

  { the data object is not where the header ends }
  B := Copy(Good, 0, Length(Good));
  B[Length(Good) - 400 - 50] := B[Length(Good) - 400 - 50] xor $FF;
  Said := Refused(B);
  AssertTrue('no data object: ' + Said, Pos('audio data', Said) > 0);
end;

type
  TWatchedStream = class(TMemoryStream)
  public
    Gone: PBoolean;
    destructor Destroy; override;
  end;

destructor TWatchedStream.Destroy;
begin
  if Gone <> nil then Gone^ := True;
  inherited Destroy;
end;

{ A reader that does not come to be frees the stream it was given to own,
  and leaves alone one it was only lent }
procedure TTestAsf.ARefusedFileFreesTheStreamItWasGiven;
var
  S: TWatchedStream;
  B: TBytes;
  Gone, Said: Boolean;
  K: Integer;
begin
  B := Bytes(3, 500);
  for K := 0 to 1 do
  begin
    Gone := False;
    S := TWatchedStream.Create;
    S.WriteBuffer(B[0], Length(B));
    S.Gone := @Gone;
    Said := False;
    try
      TAsfReader.Create(S, K = 0).Free;
    except
      on E: EAsfError do Said := True;
    end;
    AssertTrue(Said);
    AssertEquals(Format('case %d: the stream was freed', [K]), K = 0, Gone);
    if K = 1 then
    begin
      AssertEquals('a lent stream is still there', 500, Integer(S.Size));
      S.Free;
    end;
  end;
end;

procedure TTestAsf.DamagedFilesNeverHangOrRaise;
const
  ROUNDS = 3000;
var
  M: TAsfMaker;
  Good, Bad: TBytes;
  Seed: Cardinal;
  Round, I, N, At, Count, Limit, Taken: Integer;
  R: TAsfReader;
  O: TAsfObject;
  Sum: Cardinal;

  function Next(ARange: Integer): Integer;
  begin
    {$push}{$R-}{$Q-}
    Seed := Seed * 1664525 + 1013904223;
    {$pop}
    Result := Integer((Seed shr 8) mod Cardinal(ARange));
  end;

begin
  M := TAsfMaker.Create(300);
  try
    M.WithExtension := True;
    M.WithVideo := True;
    M.PrerollMs := 100;
    M.Extra := Bytes(5, 18);
    for I := 0 to 29 do
    begin
      if I mod 5 = 0 then
        M.Shared(1, Cardinal(I), Cardinal(100 + I * 20), 5, [Bytes(I, 30), Bytes(I + 1, 31)])
      else
        M.Piece(1, Cardinal(I), 0, 200, Cardinal(100 + I * 20), Copy(Bytes(I, 200), 0, 120));
      M.Piece(2, Cardinal(I), 0, 20, 0, Bytes(7, 20));
      M.EndPacket(Cardinal(I * 20));
      if I mod 5 <> 0 then
      begin
        M.Piece(1, Cardinal(I), 120, 200, Cardinal(100 + I * 20), Copy(Bytes(I, 200), 120, 80));
        M.EndPacket(Cardinal(I * 20));
      end;
    end;
    Good := M.Finish;
  finally
    M.Free;
  end;
  Seed := 20261214;
  Sum := 0;
  Taken := 0;
  { no file of this size hands out more objects than it has bytes }
  Limit := Length(Good) + 4096;
  for Round := 1 to ROUNDS do
  begin
    Bad := Copy(Good, 0, Length(Good));
    case Next(6) of
      0, 1:
        begin
          { a few bytes changed, most of them in the header }
          N := 1 + Next(4);
          for I := 1 to N do
          begin
            if Next(3) > 0 then At := Next(260) else At := Next(Length(Bad));
            if At >= Length(Bad) then At := Length(Bad) - 1;
            Bad[At] := Byte(Next(256));
          end;
        end;
      2:
        begin
          { a size field of all ones or all zeros }
          At := Next(Length(Bad) - 8);
          if Next(2) = 0 then FillChar(Bad[At], 4 + Next(5), $FF) else FillChar(Bad[At], 4 + Next(5), 0);
        end;
      3:
        { cut off }
        SetLength(Bad, Next(Length(Bad)));
      4:
        begin
          { a stretch of other bytes }
          At := Next(Length(Bad) - 64);
          N := 1 + Next(64);
          for I := 0 to N - 1 do
            Bad[At + I] := Byte(Next(256));
        end;
      5:
        begin
          { bytes taken out: everything behind them moves }
          At := Next(Length(Bad) - 40);
          N := 1 + Next(30);
          Move(Bad[At + N], Bad[At], Length(Bad) - At - N);
          SetLength(Bad, Length(Bad) - N);
        end;
    end;
    R := nil;
    try
      try
        R := TAsfReader.Create(StreamOf(Bad), True);
      except
        on E: EAsfError do
          R := nil;
      end;
      if R = nil then
        Continue;
      Inc(Taken);
      Count := 0;
      while R.ReadObject(O) do
      begin
        Inc(Count);
        if Count > Limit then
          Fail(Format('round %d: the reader does not come to an end', [Round]));
        AssertTrue('an object has bytes', (O.Size > 0) and (O.Size <= ASF_MAX_OBJECT) and (O.Data <> nil));
        { every byte handed out can be read }
        {$push}{$R-}{$Q-}
        Sum := Sum + O.Data[0] + O.Data[O.Size - 1];
        {$pop}
      end;
      for I := 1 to 6 do
      begin
        R.SeekTime(Int64(Next(2000)) - 200);
        if R.ReadObject(O) then
          AssertTrue((O.Size > 0) and (O.Data <> nil));
      end;
      R.SeekTime(High(Int64));
      R.SeekTime(Low(Int64));
      R.Rewind;
      R.ReadObject(O);
    finally
      R.Free;
    end;
  end;
  AssertTrue(Format('many damaged files are still read: %d', [Taken]), (Taken > ROUNDS div 10) and (Sum <> 1));
end;

initialization
  RegisterTest(TTestAsf);

end.
