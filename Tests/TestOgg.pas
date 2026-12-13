{ =============================================================================
  AulumicNS tests - TestOgg
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Ogg container: the packets of a stream come out whole and in order,
  with the positions their pages name; a damaged file loses what was damaged
  and says so, and never makes the reader hang; seeking finds the page in
  front of a position. Every file is built here from its bytes, in memory.
  =============================================================================}
unit TestOgg;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ALOgg;

type
  { Writes the pages of one stream }
  TOggMaker = class
  private
    FOut: TMemoryStream;
    FSerial, FSeq: Cardinal;
    FMaxSegs: Integer;
    FSegs: array of Byte;
    FSegCount: Integer;
    FBody: TMemoryStream;
    FGranule: Int64;
    FContinued, FFirst: Boolean;
    procedure Emit(ALast, ANextContinued: Boolean);
  public
    { the granule of every page written, in order (-1: none) }
    PageGranules: array of Int64;
    PageStarts: array of Int64;
    constructor Create(AOut: TMemoryStream; ASerial: Cardinal; AMaxSegs: Integer);
    destructor Destroy; override;
    procedure Packet(const AData: TBytes; AGranule: Int64; ALast: Boolean = False);
    { ends the page that is being filled }
    procedure Flush(ALast: Boolean = False);
  end;

  TTestOgg = class(TTestCase)
  private
    function PacketOf(AIndex, ASize: Integer): TBytes;
    function Same(const APacket: TOggPacket; const AWant: TBytes): Boolean;
    function Head(AKind: TOggKind): TBytes;
    function SimpleFile(APackets, AMaxSegs: Integer; out ASizes: TBoundArray): TMemoryStream;
  published
    procedure PacketsComeOutWholeAndInOrder;
    procedure APageNamesThePositionOfItsLastPacket;
    procedure TheKindOfAStreamIsKnownByItsFirstPacket;
    procedure OfStreamsSideBySideTheOneWithSoundIsRead;
    procedure AStreamThatFollowsIsNotRead;
    procedure AShortStreamThatFollowsIsNoticedFromTheEnd;
    procedure TheEndOfAStreamBesideALongerOneIsFound;
    procedure ThePageNumbersMayWrapAround;
    procedure AFileThatIsNoOggFileIsRefused;
    procedure JunkInFrontOfTheFirstPageIsPassedOver;
    procedure ADamagedPageIsPassedOverAndNoticed;
    procedure AMissingPageIsNoticed;
    procedure ACutOffFileEndsWhereItEnds;
    procedure TheEndOfTheStreamIsFound;
    procedure SeekingFindsThePageInFrontOfAPosition;
    procedure DamagedFilesNeverHangOrRaise;
  end;

implementation

{ ---- TOggMaker ---- }

constructor TOggMaker.Create(AOut: TMemoryStream; ASerial: Cardinal; AMaxSegs: Integer);
begin
  inherited Create;
  FOut := AOut;
  FSerial := ASerial;
  FMaxSegs := AMaxSegs;
  FBody := TMemoryStream.Create;
  SetLength(FSegs, 255);
  FGranule := -1;
  FFirst := True;
end;

destructor TOggMaker.Destroy;
begin
  FBody.Free;
  inherited;
end;

procedure TOggMaker.Emit(ALast, ANextContinued: Boolean);
var
  H: array[0..26] of Byte;
  Page: TMemoryStream;
  Crc: Cardinal;
  G: QWord;
  N: Integer;
begin
  if FSegCount = 0 then Exit;
  FillChar(H, SizeOf(H), 0);
  H[0] := Ord('O'); H[1] := Ord('g'); H[2] := Ord('g'); H[3] := Ord('S');
  if FContinued then H[5] := H[5] or 1;
  if FFirst then H[5] := H[5] or 2;
  if ALast then H[5] := H[5] or 4;
  G := NtoLE(QWord(FGranule));
  Move(G, H[6], 8);
  PCardinal(@H[14])^ := NtoLE(FSerial);
  PCardinal(@H[18])^ := NtoLE(FSeq);
  H[26] := FSegCount;
  Page := TMemoryStream.Create;
  try
    Page.WriteBuffer(H, 27);
    Page.WriteBuffer(FSegs[0], FSegCount);
    if FBody.Size > 0 then Page.WriteBuffer(FBody.Memory^, FBody.Size);
    Crc := NtoLE(OggCrc(0, Page.Memory, Page.Size));
    Move(Crc, (PByte(Page.Memory) + 22)^, 4);
    N := Length(PageGranules);
    SetLength(PageGranules, N + 1);
    SetLength(PageStarts, N + 1);
    PageGranules[N] := FGranule;
    PageStarts[N] := FOut.Position;
    FOut.WriteBuffer(Page.Memory^, Page.Size);
  finally
    Page.Free;
  end;
  Inc(FSeq);
  FSegCount := 0;
  FBody.Clear;
  FGranule := -1;
  FFirst := False;
  FContinued := ANextContinued;
end;

procedure TOggMaker.Packet(const AData: TBytes; AGranule: Int64; ALast: Boolean);
var
  Pos, L: Integer;
  Done: Boolean;
begin
  Pos := 0;
  repeat
    L := Length(AData) - Pos;
    if L > 255 then L := 255;
    FSegs[FSegCount] := L;
    Inc(FSegCount);
    if L > 0 then FBody.WriteBuffer(AData[Pos], L);
    Inc(Pos, L);
    Done := L < 255;
    if Done then FGranule := AGranule;
    if FSegCount = FMaxSegs then Emit(ALast and Done, not Done);
  until Done;
end;

procedure TOggMaker.Flush(ALast: Boolean);
begin
  Emit(ALast, False);
end;

{ ---- helpers ---- }

function TTestOgg.PacketOf(AIndex, ASize: Integer): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, ASize);
  for I := 0 to ASize - 1 do Result[I] := Byte(AIndex * 7 + I * 13 + (I shr 8));
end;

function TTestOgg.Same(const APacket: TOggPacket; const AWant: TBytes): Boolean;
begin
  Result := (APacket.Size = Length(AWant)) and
    ((APacket.Size = 0) or (CompareByte(APacket.Data^, AWant[0], APacket.Size) = 0));
end;

function TTestOgg.Head(AKind: TOggKind): TBytes;
var
  S: RawByteString;
begin
  case AKind of
    okVorbis: S := #1'vorbis'#0#0#0#0#2'D'#$AC#0#0;
    okOpus: S := 'OpusHead'#1#2#0#0#$80#$BB#0#0#0#0#0;
    okFlac: S := #$7F'FLAC'#1#0#0#1'fLaC';
    okSpeex: S := 'Speex   1.2';
    okTheora: S := #$80'theora'#3#2#1;
  else
    S := 'fishead'#0#3#0;
  end;
  Result := nil;
  SetLength(Result, Length(S));
  Move(S[1], Result[0], Length(S));
end;

{ a stream of APackets packets behind a Vorbis head; packet I (from 0) has
  ASizes[I] bytes and ends at (I + 1) * 1000 }
function TTestOgg.SimpleFile(APackets, AMaxSegs: Integer; out ASizes: TBoundArray): TMemoryStream;
var
  M: TOggMaker;
  I: Integer;
begin
  Result := TMemoryStream.Create;
  ASizes := nil;
  SetLength(ASizes, APackets);
  M := TOggMaker.Create(Result, 4711, AMaxSegs);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to APackets - 1 do
    begin
      { short ones, some of exactly one or two full segments, some empty,
        every fiftieth over several pages }
      case I mod 10 of
        3: ASizes[I] := 255;
        6: ASizes[I] := 510;
        8: ASizes[I] := 0;
      else
        ASizes[I] := 40 + (I * 37) mod 400;
      end;
      if I mod 50 = 49 then ASizes[I] := 3000 + I;
      M.Packet(PacketOf(I, ASizes[I]), Int64(I + 1) * 1000, I = APackets - 1);
    end;
    M.Flush(True);
  finally
    M.Free;
  end;
  Result.Position := 0;
end;

{ ---- the tests ---- }

procedure TTestOgg.PacketsComeOutWholeAndInOrder;
const
  SEGS: array[0..3] of Integer = (255, 17, 4, 1);
var
  F: TMemoryStream;
  R: TOggReader;
  P: TOggPacket;
  Sizes: TBoundArray;
  I, K: Integer;
begin
  { whatever the size of the pages: one segment a page puts every packet of
    more than 254 bytes on several pages }
  for K := 0 to High(SEGS) do
  begin
    F := SimpleFile(120, SEGS[K], Sizes);
    R := TOggReader.Create(F, True);
    try
      AssertTrue('the head', R.ReadPacket(P));
      AssertTrue('is the head', Same(P, Head(okVorbis)));
      for I := 0 to 119 do
      begin
        AssertTrue(Format('pages of %d segments: packet %d is there', [SEGS[K], I]), R.ReadPacket(P));
        AssertTrue(Format('pages of %d segments: packet %d is whole', [SEGS[K], I]), Same(P, PacketOf(I, Sizes[I])));
        AssertFalse('nothing was lost', P.AfterGap);
        AssertEquals(Format('packet %d ends the stream', [I]), I = 119, P.Last);
      end;
      AssertFalse('no packet behind the last', R.ReadPacket(P));
      AssertFalse('and none after that', R.ReadPacket(P));
      AssertEquals('no gaps', 0, R.Gaps);
      { again from the start }
      R.Rewind;
      AssertTrue(R.ReadPacket(P));
      AssertTrue('the head again', Same(P, Head(okVorbis)));
      AssertTrue(R.ReadPacket(P));
      AssertTrue('and the first packet', Same(P, PacketOf(0, Sizes[0])));
    finally
      R.Free;
    end;
  end;
end;

procedure TTestOgg.APageNamesThePositionOfItsLastPacket;
var
  F: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  P: TOggPacket;
begin
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 9, 255);
  try
    M.Packet(Head(okOpus), 0);
    M.Flush;
    { three packets on one page, then one that ends on the next }
    M.Packet(PacketOf(1, 10), 100);
    M.Packet(PacketOf(2, 20), 200);
    M.Packet(PacketOf(3, 30), 300);
    M.Flush;
    M.Packet(PacketOf(4, 40), 400);
    M.Packet(PacketOf(5, 50), 500, True);
    M.Flush(True);
  finally
    M.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertTrue(R.ReadPacket(P));
    AssertEquals('the head page names 0', 0, P.Granule);
    AssertTrue(R.ReadPacket(P));
    AssertEquals('the first of three names none', -1, P.Granule);
    AssertTrue(R.ReadPacket(P));
    AssertEquals('nor the second', -1, P.Granule);
    AssertTrue(R.ReadPacket(P));
    AssertEquals('the third names the page''s', 300, P.Granule);
    AssertTrue(R.ReadPacket(P));
    AssertEquals(-1, P.Granule);
    AssertFalse(P.Last);
    AssertTrue(R.ReadPacket(P));
    AssertEquals(500, P.Granule);
    AssertTrue('the last packet of the last page', P.Last);
    AssertEquals('the end of the stream', 500, R.LastGranule);
    AssertEquals('is the end of the file', F.Size, R.DataEnd);
    AssertFalse('nothing follows', R.MoreStreams);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.TheKindOfAStreamIsKnownByItsFirstPacket;
const
  KINDS: array[0..5] of TOggKind = (okVorbis, okOpus, okFlac, okSpeex, okTheora, okOther);
var
  F: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  K: Integer;
  H: TBytes;
begin
  for K := 0 to High(KINDS) do
  begin
    F := TMemoryStream.Create;
    M := TOggMaker.Create(F, 77, 255);
    try
      M.Packet(Head(KINDS[K]), 0);
      M.Flush;
      M.Packet(PacketOf(1, 100), 10, True);
      M.Flush(True);
    finally
      M.Free;
    end;
    F.Position := 0;
    R := TOggReader.Create(F, True);
    try
      AssertTrue(OggKindName(KINDS[K]), R.Kind = KINDS[K]);
      AssertEquals(77, R.Serial);
    finally
      R.Free;
    end;
  end;
  H := Head(okVorbis);
  AssertTrue(OggKindOf(@H[0], Length(H)) = okVorbis);
  AssertTrue('too short for a head', OggKindOf(@H[0], 3) = okOther);
  AssertTrue('nothing', OggKindOf(nil, 0) = okOther);
end;

procedure TTestOgg.OfStreamsSideBySideTheOneWithSoundIsRead;
var
  F: TMemoryStream;
  V, A: TOggMaker;
  R: TOggReader;
  P: TOggPacket;
  I: Integer;
begin
  { a video stream and a Vorbis stream, page after page in turn }
  F := TMemoryStream.Create;
  V := TOggMaker.Create(F, 1, 255);
  A := TOggMaker.Create(F, 2, 255);
  try
    V.Packet(Head(okTheora), 0);
    V.Flush;
    A.Packet(Head(okVorbis), 0);
    A.Flush;
    for I := 0 to 19 do
    begin
      V.Packet(PacketOf(1000 + I, 700), I + 1, I = 19);
      V.Flush(I = 19);
      A.Packet(PacketOf(I, 150), Int64(I + 1) * 1000, I = 19);
      A.Flush(I = 19);
    end;
  finally
    V.Free;
    A.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertTrue('the stream with sound', R.Kind = okVorbis);
    AssertEquals('its number', 2, R.Serial);
    AssertTrue(R.ReadPacket(P));
    AssertTrue('its head', Same(P, Head(okVorbis)));
    for I := 0 to 19 do
    begin
      AssertTrue(R.ReadPacket(P));
      AssertTrue(Format('packet %d of the sound', [I]), Same(P, PacketOf(I, 150)));
      AssertFalse('the other stream''s pages are no gap', P.AfterGap);
    end;
    AssertFalse(R.ReadPacket(P));
    AssertEquals(0, R.Gaps);
    AssertEquals('its own end', 20000, R.LastGranule);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.AShortStreamThatFollowsIsNoticedFromTheEnd;
var
  F: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  I: Integer;
  EndOfFirst: Int64;
begin
  { both streams lie in the last stretch of the file that is looked at first }
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 10, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 39 do M.Packet(PacketOf(I, 300), Int64(I + 1) * 500, I = 39);
    M.Flush(True);
  finally
    M.Free;
  end;
  EndOfFirst := F.Position;
  M := TOggMaker.Create(F, 11, 8);
  try
    M.Packet(Head(okOpus), 0);
    M.Flush;
    for I := 0 to 9 do M.Packet(PacketOf(900 + I, 200), Int64(I + 1) * 77, I = 9);
    M.Flush(True);
  finally
    M.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertEquals('the end of the first stream, asked for without reading', Int64(40) * 500, R.LastGranule);
    AssertEquals('where it ends in the file', EndOfFirst, R.DataEnd);
    AssertTrue('another stream follows', R.MoreStreams);
  finally
    R.Free;
  end;
end;

{ A video stream beside the sound that goes on long after the sound has
  ended: the sound's own end is found, not a place among the mixed pages }
procedure TTestOgg.TheEndOfAStreamBesideALongerOneIsFound;
var
  F: TMemoryStream;
  V, A: TOggMaker;
  R: TOggReader;
  I: Integer;
  EndOfSound, G: Int64;
begin
  F := TMemoryStream.Create;
  V := TOggMaker.Create(F, 1, 255);
  A := TOggMaker.Create(F, 2, 255);
  EndOfSound := 0;
  try
    V.Packet(Head(okTheora), 0);
    V.Flush;
    A.Packet(Head(okVorbis), 0);
    A.Flush;
    { 3000 pages in turn - far more than the reader's halving stops at -,
      then 800 KB of video alone }
    for I := 0 to 3999 do
    begin
      V.Packet(PacketOf(10000 + I, 700), I + 1, I = 3999);
      V.Flush(I = 3999);
      if I < 3000 then
      begin
        A.Packet(PacketOf(I, 150), Int64(I + 1) * 1000, I = 2999);
        A.Flush(I = 2999);
        EndOfSound := F.Position;
      end;
    end;
  finally
    V.Free;
    A.Free;
  end;
  AssertTrue('the video alone fills more than the end that is looked at first', F.Size - EndOfSound > 600000);
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertEquals('the stream with sound', 2, R.Serial);
    AssertEquals('its own last position', Int64(3000) * 1000, R.LastGranule);
    AssertEquals('where its last page ends', EndOfSound, R.DataEnd);
    AssertTrue('a place near the end is found', R.SeekGranule(2990000, G));
    AssertTrue('at or before the target, and near it', (G <= 2990000) and (G >= 2900000));
  finally
    R.Free;
  end;
end;

{ Page numbers count up to the largest number and go on at 0 }
procedure TTestOgg.ThePageNumbersMayWrapAround;
var
  F: TMemoryStream;
  Sizes: TBoundArray;
  R: TOggReader;
  P: TOggPacket;
  B: PByte;
  At, Size, I, N: Integer;
  Seq, Crc: Cardinal;
begin
  F := SimpleFile(30, 4, Sizes);
  { every page a new number, the third one the largest there is }
  B := F.Memory;
  At := 0;
  Seq := $FFFFFFFD;
  {$push}{$R-}{$Q-}
  while At + 27 <= F.Size do
  begin
    Size := 27 + B[At + 26];
    for I := 0 to B[At + 26] - 1 do Inc(Size, B[At + 27 + I]);
    PCardinal(B + At + 18)^ := NtoLE(Seq);
    Seq := Seq + 1;
    PCardinal(B + At + 22)^ := 0;
    Crc := NtoLE(OggCrc(0, B + At, Size));
    PCardinal(B + At + 22)^ := Crc;
    Inc(At, Size);
  end;
  {$pop}
  AssertTrue('the numbers went past the largest', Seq < 1000);
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    N := 0;
    while R.ReadPacket(P) do
    begin
      AssertFalse('no page is missing', P.AfterGap);
      Inc(N);
    end;
    AssertEquals('the head and every packet', 31, N);
    AssertEquals(0, R.Gaps);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.AStreamThatFollowsIsNotRead;
var
  F: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  P: TOggPacket;
  I, N: Integer;
  EndOfFirst: Int64;
begin
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 10, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 39 do M.Packet(PacketOf(I, 300), Int64(I + 1) * 500, I = 39);
    M.Flush(True);
  finally
    M.Free;
  end;
  EndOfFirst := F.Position;
  { a second stream behind it, much longer }
  M := TOggMaker.Create(F, 11, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 1999 do M.Packet(PacketOf(5000 + I, 300), Int64(I + 1) * 500, I = 1999);
    M.Flush(True);
  finally
    M.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertEquals('the first stream', 10, R.Serial);
    { reading alone: it stops where the next stream begins, and knows why }
    N := 0;
    while R.ReadPacket(P) do Inc(N);
    AssertEquals('reading: its head and its 40 packets', 41, N);
    AssertTrue('reading: another stream follows', R.MoreStreams);
  finally
    R.Free;
  end;
  { a first stream whose last page does not say that it is the last: the
    next stream's first page ends it all the same }
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 10, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 39 do M.Packet(PacketOf(I, 300), Int64(I + 1) * 500);
    M.Flush;
  finally
    M.Free;
  end;
  M := TOggMaker.Create(F, 11, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 99 do M.Packet(PacketOf(5000 + I, 300), Int64(I + 1) * 500, I = 99);
    M.Flush(True);
  finally
    M.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    N := 0;
    while R.ReadPacket(P) do Inc(N);
    AssertEquals('no end mark: its head and its 40 packets', 41, N);
    AssertTrue('no end mark: another stream follows', R.MoreStreams);
    AssertEquals('no end mark: nothing counts as lost', 0, R.Gaps);
  finally
    R.Free;
  end;
  { and asked for its end without reading }
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 10, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 39 do M.Packet(PacketOf(I, 300), Int64(I + 1) * 500, I = 39);
    M.Flush(True);
  finally
    M.Free;
  end;
  EndOfFirst := F.Position;
  M := TOggMaker.Create(F, 11, 8);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 1999 do M.Packet(PacketOf(5000 + I, 300), Int64(I + 1) * 500, I = 1999);
    M.Flush(True);
  finally
    M.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertEquals('ends where it ends', 20000, R.LastGranule);
    AssertEquals('in the file too', EndOfFirst, R.DataEnd);
    AssertTrue('and another follows', R.MoreStreams);
    N := 0;
    while R.ReadPacket(P) do Inc(N);
    AssertEquals('its head and its 40 packets', 41, N);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.AFileThatIsNoOggFileIsRefused;

  procedure Refused(const ABytes: TBytes; const AWhat: string);
  var
    F: TMemoryStream;
    R: TOggReader;
    Raised: Boolean;
  begin
    F := TMemoryStream.Create;
    try
      if Length(ABytes) > 0 then F.WriteBuffer(ABytes[0], Length(ABytes));
      F.Position := 0;
      Raised := False;
      R := nil;
      try
        R := TOggReader.Create(F, False);
      except
        on EOggError do Raised := True;
      end;
      R.Free;
      AssertTrue(AWhat, Raised);
    finally
      F.Free;
    end;
  end;

var
  B: TBytes;
begin
  Refused(nil, 'an empty file');
  B := PacketOf(1, 5000);
  Refused(B, 'other bytes');
  { the four letters alone are no page }
  B := PacketOf(2, 300);
  B[0] := Ord('O'); B[1] := Ord('g'); B[2] := Ord('g'); B[3] := Ord('S');
  Refused(B, 'the four letters and no page');
end;

procedure TTestOgg.JunkInFrontOfTheFirstPageIsPassedOver;
var
  F, G: TMemoryStream;
  R: TOggReader;
  P: TOggPacket;
  Sizes: TBoundArray;
  Junk: TBytes;
begin
  F := SimpleFile(10, 255, Sizes);
  G := TMemoryStream.Create;
  try
    Junk := PacketOf(9, 3000);
    G.WriteBuffer(Junk[0], Length(Junk));
    G.WriteBuffer(F.Memory^, F.Size);
  finally
    F.Free;
  end;
  G.Position := 0;
  R := TOggReader.Create(G, True);
  try
    AssertTrue(R.Kind = okVorbis);
    AssertTrue(R.ReadPacket(P));
    AssertTrue(R.ReadPacket(P));
    AssertTrue('the first packet', Same(P, PacketOf(0, Sizes[0])));
  finally
    R.Free;
  end;
end;

procedure TTestOgg.ADamagedPageIsPassedOverAndNoticed;
var
  F: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  P: TOggPacket;
  I, Got: Integer;
  Hurt: Int64;
  Seen: array[0..29] of Boolean;
  GapAt: Integer;
begin
  { one packet a page }
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 5, 255);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to 29 do
    begin
      M.Packet(PacketOf(I, 200), Int64(I + 1) * 100, I = 29);
      M.Flush(I = 29);
    end;
    { a byte in the body of the page of packet 12 }
    Hurt := M.PageStarts[13] + 100;
  finally
    M.Free;
  end;
  PByte(F.Memory)[Hurt] := PByte(F.Memory)[Hurt] xor $40;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    FillChar(Seen, SizeOf(Seen), 0);
    GapAt := -1;
    AssertTrue(R.ReadPacket(P));
    Got := 0;
    while R.ReadPacket(P) do
    begin
      for I := 0 to 29 do
        if Same(P, PacketOf(I, 200)) then
        begin
          Seen[I] := True;
          if P.AfterGap then GapAt := I;
        end;
      Inc(Got);
    end;
    AssertEquals('every packet but the damaged one', 29, Got);
    for I := 0 to 29 do
      AssertEquals(Format('packet %d', [I]), I <> 12, Seen[I]);
    AssertEquals('the packet behind it says that something was lost', 13, GapAt);
    AssertTrue('and the reader counts it', R.Gaps >= 1);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.AMissingPageIsNoticed;
var
  F, G: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  P: TOggPacket;
  I, Got: Integer;
  A, B: Int64;
  Gap: Boolean;
begin
  { a long packet over several pages; one of its pages is cut out of the file }
  F := TMemoryStream.Create;
  M := TOggMaker.Create(F, 5, 4);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    M.Packet(PacketOf(0, 100), 100);
    M.Flush;
    M.Packet(PacketOf(1, 5000), 200);
    M.Flush;
    for I := 2 to 9 do M.Packet(PacketOf(I, 100), Int64(I + 1) * 100, I = 9);
    M.Flush(True);
    A := M.PageStarts[3];
    B := M.PageStarts[4];
  finally
    M.Free;
  end;
  G := TMemoryStream.Create;
  G.WriteBuffer(F.Memory^, A);
  G.WriteBuffer((PByte(F.Memory) + B)^, F.Size - B);
  F.Free;
  G.Position := 0;
  R := TOggReader.Create(G, True);
  try
    AssertTrue(R.ReadPacket(P));
    AssertTrue(R.ReadPacket(P));
    AssertTrue('the packet in front of it', Same(P, PacketOf(0, 100)));
    Got := 0;
    Gap := False;
    while R.ReadPacket(P) do
    begin
      AssertFalse('the torn packet is not handed out', P.Size > 1000);
      if Got = 0 then
      begin
        AssertTrue('the next whole packet', Same(P, PacketOf(2, 100)));
        Gap := P.AfterGap;
      end;
      Inc(Got);
    end;
    AssertEquals('the eight packets behind it', 8, Got);
    AssertTrue('the first of them says that something was lost', Gap);
    AssertTrue(R.Gaps >= 1);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.ACutOffFileEndsWhereItEnds;
var
  F, G: TMemoryStream;
  R: TOggReader;
  P: TOggPacket;
  Sizes: TBoundArray;
  Cut, N, Whole: Integer;
begin
  F := SimpleFile(200, 6, Sizes);
  try
    Whole := 0;
    for Cut := 1 to 40 do
    begin
      G := TMemoryStream.Create;
      G.WriteBuffer(F.Memory^, F.Size - Cut * 331);
      G.Position := 0;
      R := TOggReader.Create(G, True);
      try
        N := 0;
        while R.ReadPacket(P) do
        begin
          if N > 0 then
            AssertTrue(Format('cut %d: packet %d is whole', [Cut, N - 1]), Same(P, PacketOf(N - 1, Sizes[N - 1])));
          Inc(N);
          AssertTrue('an end is reached', N < 1000);
        end;
        AssertTrue(Format('cut %d: fewer packets than the whole file', [Cut]), N < 201);
        AssertTrue('and most of them', N > 100);
        AssertTrue('a position near the end', R.LastGranule > 100000);
        Inc(Whole);
      finally
        R.Free;
      end;
    end;
    AssertEquals(40, Whole);
  finally
    F.Free;
  end;
end;

procedure TTestOgg.TheEndOfTheStreamIsFound;
var
  F: TMemoryStream;
  R: TOggReader;
  Sizes: TBoundArray;
  Tail: TBytes;
begin
  { a large file: the end is found without walking through all of it }
  F := SimpleFile(6000, 30, Sizes);
  AssertTrue('more than the stretch that is looked at first', F.Size > 600000);
  { bytes of another kind behind the last page (a tag of another program) }
  Tail := PacketOf(3, 500);
  F.Position := F.Size;
  F.WriteBuffer(Tail[0], Length(Tail));
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    AssertEquals('the position of the last page', 6000000, R.LastGranule);
    AssertEquals('the last page ends in front of those bytes', F.Size - 500, R.DataEnd);
    AssertFalse(R.MoreStreams);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.SeekingFindsThePageInFrontOfAPosition;
const
  COUNT = 6000;
var
  F: TMemoryStream;
  M: TOggMaker;
  R: TOggReader;
  P: TOggPacket;
  Sizes: TBoundArray;
  Pages: array of Int64;
  I, K, N, Index: Integer;
  Target, G, Want: Int64;
  Seed: Cardinal;
  Found: Boolean;
begin
  { the same file as SimpleFile makes, with the positions of its pages kept }
  F := TMemoryStream.Create;
  Sizes := nil;
  SetLength(Sizes, COUNT);
  M := TOggMaker.Create(F, 4711, 30);
  try
    M.Packet(Head(okVorbis), 0);
    M.Flush;
    for I := 0 to COUNT - 1 do
    begin
      Sizes[I] := 40 + (I * 37) mod 400;
      if I mod 50 = 49 then Sizes[I] := 9000 + I;
      M.Packet(PacketOf(I, Sizes[I]), Int64(I + 1) * 1000, I = COUNT - 1);
    end;
    M.Flush(True);
    Pages := Copy(M.PageGranules);
  finally
    M.Free;
  end;
  F.Position := 0;
  R := TOggReader.Create(F, True);
  try
    Seed := 20261213;
    for K := 0 to 299 do
    begin
      {$push}{$R-}{$Q-}
      Seed := Seed * 1664525 + 1013904223;
      {$pop}
      Target := Int64(Seed shr 8) mod (COUNT * 1000 + 5000);
      case K of
        0: Target := 0;
        1: Target := 999;
        2: Target := 1000;
        3: Target := COUNT * 1000;
        4: Target := COUNT * 1000 + 99999;
      end;
      { the last page with a position above 0 at or below the target }
      Want := -1;
      for I := 0 to High(Pages) do
        if (Pages[I] > 0) and (Pages[I] <= Target) then Want := Pages[I];
      if Want < 0 then
      begin
        AssertFalse(Format('target %d: from the start', [Target]), R.SeekGranule(Target, G));
        AssertEquals(0, G);
        AssertTrue(R.ReadPacket(P));
        AssertTrue('the head again', Same(P, Head(okVorbis)));
        Continue;
      end;
      AssertTrue(Format('target %d: a page is found', [Target]), R.SeekGranule(Target, G));
      AssertEquals(Format('target %d: the last page in front of it', [Target]), Want, G);
      { the packets the page itself still holds lie in front of the position
        and end at or before it; then comes the packet that begins there, and
        says so }
      Index := Integer(G div 1000);
      N := 0;
      Found := False;
      while R.ReadPacket(P) do
      begin
        if P.Start >= 0 then
        begin
          Found := True;
          Break;
        end;
        AssertTrue(Format('target %d: a packet in front of the position ends there or before', [Target]),
          (P.Granule < 0) or (P.Granule <= G));
        Inc(N);
        AssertTrue('the page''s own packets are few', N < 200);
      end;
      if Index < COUNT then
      begin
        AssertTrue(Format('target %d: a packet says that it begins at the position', [Target]), Found);
        AssertEquals(Format('target %d: and names it', [Target]), G, P.Start);
        AssertTrue(Format('target %d: the packet that begins at %d is whole', [Target, G]),
          Same(P, PacketOf(Index, Sizes[Index])));
        AssertFalse('nothing counts as lost', P.AfterGap);
        AssertTrue(R.ReadPacket(P) or (Index = COUNT - 1));
        if Index < COUNT - 1 then
        begin
          AssertEquals('only one packet says so', -1, P.Start);
          AssertTrue('the next packet follows', Same(P, PacketOf(Index + 1, Sizes[Index + 1])));
        end;
      end
      else
        AssertFalse('nothing begins behind the last packet', Found);
    end;
    AssertEquals('no gaps were counted', 0, R.Gaps);
  finally
    R.Free;
  end;
end;

procedure TTestOgg.DamagedFilesNeverHangOrRaise;
var
  Good, F: TMemoryStream;
  R: TOggReader;
  P: TOggPacket;
  Sizes: TBoundArray;
  Round, I, N, Hits, Len: Integer;
  Seed: Cardinal;
  G: Int64;
  At: PtrUInt;

  function Next(AMod: Cardinal): Cardinal;
  begin
    {$push}{$R-}{$Q-}
    Seed := Seed * 1664525 + 1013904223;
    {$pop}
    Result := (Seed shr 8) mod AMod;
  end;

begin
  Good := SimpleFile(400, 9, Sizes);
  try
    Seed := 7;
    for Round := 1 to 400 do
    begin
      F := TMemoryStream.Create;
      try
        Len := Good.Size;
        { cut off, damaged in a few places, or both; every fourth round the
          numbers of a page's head }
        if Round mod 3 = 0 then Len := 1 + Integer(Next(Good.Size));
        F.WriteBuffer(Good.Memory^, Len);
        Hits := 1 + Integer(Next(12));
        for I := 1 to Hits do
        begin
          At := Next(Len);
          if Round mod 4 = 0 then At := (At div 4000) * 4000 + Next(30);
          if At < PtrUInt(Len) then PByte(F.Memory)[At] := Byte(Next(256));
        end;
        F.Position := 0;
        R := nil;
        try
          try
            R := TOggReader.Create(F, False);
          except
            on EOggError do R := nil;
          end;
          if R <> nil then
          begin
            N := 0;
            while R.ReadPacket(P) do
            begin
              Inc(N);
              AssertTrue(Format('round %d: an end is reached', [Round]), N < 100000);
              AssertTrue('a packet has a size', (P.Size >= 0) and (P.Size <= OGG_MAX_PACKET));
            end;
            R.LastGranule;
            R.DataEnd;
            R.SeekGranule(Int64(Next(500000)), G);
            N := 0;
            while R.ReadPacket(P) and (N < 50) do Inc(N);
            R.SeekGranule(0, G);
            R.Rewind;
            R.ReadPacket(P);
          end;
        finally
          R.Free;
        end;
      finally
        F.Free;
      end;
    end;
  finally
    Good.Free;
  end;
end;

initialization
  RegisterTest(TTestOgg);

end.
