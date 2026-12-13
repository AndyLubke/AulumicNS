unit ALOgg;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALOgg
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Ogg container (RFC 3533): the reader of the packets of one stream.

  An Ogg file is a row of pages. A page begins with "OggS", says which stream
  it belongs to (a serial number), which page of that stream it is, how far
  the stream has come at its end (the granule position, counted by the codec:
  samples for Vorbis and Opus) and carries a checksum of itself. Its body is
  cut into segments of at most 255 bytes; a packet is a run of segments that
  ends with one shorter than 255, and it may go on over several pages.

  A file may hold several streams side by side (their first pages all stand
  at the start) and several one after the other. TOggReader hands out the
  packets of ONE stream: the first that holds Vorbis or Opus, else the first
  of the file, so that the caller can say what the file holds instead.

  What a damaged file does: a page whose checksum does not fit is passed over,
  bytes between pages are passed over, a page that is missing is noticed by
  its number. The packet that was being put together is dropped, and the next
  packet handed out says that something was lost before it (AfterGap). Nothing
  here loops without moving on in the file, and no size from the file is
  believed before it is compared with what the file has.

  Seeking goes by the granule positions: SeekGranule finds the last page that
  ends at or before a position by halving the file. A caller starts to decode
  with that page; the first packet that begins behind it says where it is.
  =============================================================================}

interface

uses
  Classes, SysUtils;

const
  { a packet larger than this is passed over (the largest real ones are the
    comment packets with a picture) }
  OGG_MAX_PACKET = 64 * 1024 * 1024;
  { the largest position a page hands out; a page that says this much or
    more says nothing a reader can use }
  OGG_MAX_GRANULE = Int64(1) shl 62;

type
  EOggError = class(Exception);

  { what a stream holds, by its first packet }
  TOggKind = (okNone, okVorbis, okOpus, okFlac, okSpeex, okTheora, okOther);

  TOggPacket = record
    Data: PByte;        // valid until the next call of the reader
    Size: Integer;
    { where the stream is at the end of this packet; -1 for a packet that is
      not the last one to end on its page }
    Granule: Int64;
    { after a seek: the position this packet begins at, for the first packet
      that begins behind the page that was found; else -1 }
    Start: Int64;
    { the packet ends the stream }
    Last: Boolean;
    { something was lost in front of this packet }
    AfterGap: Boolean;
  end;

  TOggPage = record
    Start: Int64;
    Size: Integer;      // header, segment table and body
    Flags: Byte;
    Granule: Int64;
    Serial, Seq: Cardinal;
    SegCount: Integer;
    Lacing: array[0..254] of Byte;
    BodyStart: Int64;
    BodySize: Integer;
  end;

  { TOggReader }

  TOggReader = class
  private
    FStream: TStream;
    FOwns: Boolean;
    FSize: Int64;
    FSerial: Cardinal;
    FKind: TOggKind;
    FFirstPage: Int64;         // where the file's first page begins
    FBeside: Boolean;          // another stream begins together with this one
    FPos: Int64;               // the next page is looked for from here
    { a piece of the file, read ahead }
    FCache: array of Byte;
    FCachePos: Int64;
    FCacheLen: Integer;
    { the page being taken apart }
    FPage: TOggPage;
    FBody: array of Byte;
    FHavePage: Boolean;
    FSegIndex, FBodyPos, FLastDone: Integer;
    { the packet being put together }
    FPacket: array of Byte;
    FPacketLen: Integer;
    FSkipRest: Boolean;        // the rest of a packet whose start is not there
    FNextSeq: Cardinal;
    FSeqKnown, FDataSeen, FEnded, FMore, FGapPending: Boolean;
    FGaps: Integer;
    { after a seek: the position the page that was found ends at, until the
      first packet that begins behind that page's last one is handed out;
      FOnAnchor: that page is the one being taken apart }
    FAnchor: Int64;
    FAnchorSet, FOnAnchor, FAnchorLoaded: Boolean;
    FEndKnown: Boolean;
    FDataEnd, FLastGranule: Int64;
    function Fetch(APos: Int64; ACount: Integer): PByte;
    function PageAt(APos: Int64; out APage: TOggPage; ACheck: Boolean): Boolean;
    function FindPage(AFrom, ALimit: Int64; out APage: TOggPage): Boolean;
    function NextOwnPage: Boolean;
    procedure DropPacket;
    procedure ResetPackets;
    procedure StreamEnded;
    procedure FindEnd;
    function OursEndsBefore(APos: Int64): Boolean;
  public
    { AStream must allow seeking. Raises EOggError for a file that is no Ogg
      file. AOwns: the reader frees the stream. }
    constructor Create(AStream: TStream; AOwns: Boolean);
    destructor Destroy; override;
    { The next packet of the stream. False at its end. }
    function ReadPacket(out APacket: TOggPacket): Boolean;
    { Back to the first packet }
    procedure Rewind;
    { Puts the reader at the last page that ends at or before ATarget (a page
      with a position above 0) and returns True with that position. The
      packets come from that page on: first those the page itself still holds
      whole - they lie in front of the position, a decoder reads them to get
      going - and then the first packet that begins at the position: it is
      the one whose Start says so (AGranule). False: there is no such page -
      the reader is at the first packet of the stream again. }
    function SeekGranule(ATarget: Int64; out AGranule: Int64): Boolean;
    { The position at the end of the stream (-1: no page says one) }
    function LastGranule: Int64;
    { Where the stream's last page ends in the file }
    function DataEnd: Int64;
    property Kind: TOggKind read FKind;
    property Serial: Cardinal read FSerial;
    { pages lost or passed over so far }
    property Gaps: Integer read FGaps;
    { another stream follows this one in the file (known once the end of the
      stream was reached or asked for) }
    property MoreStreams: Boolean read FMore;
    property FileSize: Int64 read FSize;
  end;

{ What a stream holds, by the bytes of its first packet }
function OggKindOf(AData: PByte; ASize: Integer): TOggKind;
{ The checksum of a page: over all its bytes, with zeros where the checksum
  itself stands. ACrc: 0, or the result so far. }
function OggCrc(ACrc: Cardinal; AData: PByte; ASize: Integer): Cardinal;
{ a name for messages }
function OggKindName(AKind: TOggKind): string;

implementation

const
  HEAD_BYTES = 27;
  FLAG_CONTINUED = 1;
  FLAG_FIRST = 2;
  FLAG_LAST = 4;
  CACHE_BYTES = 256 * 1024;
  { how far the first page is looked for (a tag of another kind in front) }
  START_SCAN = 1024 * 1024;
  { below this much of the file a search goes page by page }
  BISECT_MIN = 128 * 1024;
  { how far apart two pages of a stream may lie among the pages of a stream
    beside it }
  BESIDE_REACH = 4 * 1024 * 1024;
  TAIL_FIRST = 128 * 1024;

  ERR_NOT_OGG = 'Not an Ogg file.';

var
  CrcTable: array[0..255] of Cardinal;

procedure BuildCrcTable;
var
  I, K: Integer;
  R: Cardinal;
begin
  for I := 0 to 255 do
  begin
    R := Cardinal(I) shl 24;
    for K := 0 to 7 do
      if (R and $80000000) <> 0 then R := Cardinal(R shl 1) xor $04C11DB7
      else R := Cardinal(R shl 1);
    CrcTable[I] := R;
  end;
end;

{$push}{$R-}{$Q-}
function OggCrc(ACrc: Cardinal; AData: PByte; ASize: Integer): Cardinal;
var
  I: Integer;
begin
  Result := ACrc;
  for I := 0 to ASize - 1 do
    Result := Cardinal(Result shl 8) xor CrcTable[(Result shr 24) xor AData[I]];
end;
{$pop}

function Starts(AData: PByte; ASize: Integer; const AText: RawByteString): Boolean;
begin
  Result := (ASize >= Length(AText)) and (CompareByte(AData^, AText[1], Length(AText)) = 0);
end;

function OggKindOf(AData: PByte; ASize: Integer): TOggKind;
begin
  if (AData = nil) or (ASize <= 0) then Exit(okOther);
  if Starts(AData, ASize, #1'vorbis') then Result := okVorbis
  else if Starts(AData, ASize, 'OpusHead') then Result := okOpus
  else if Starts(AData, ASize, #$7F'FLAC') or Starts(AData, ASize, 'fLaC') then Result := okFlac
  else if Starts(AData, ASize, 'Speex   ') then Result := okSpeex
  else if Starts(AData, ASize, #$80'theora') then Result := okTheora
  else Result := okOther;
end;

function OggKindName(AKind: TOggKind): string;
const
  NAMES: array[TOggKind] of string = ('nothing', 'Vorbis', 'Opus', 'FLAC', 'Speex', 'Theora video', 'another kind of data');
begin
  Result := NAMES[AKind];
end;

{ TOggReader }

constructor TOggReader.Create(AStream: TStream; AOwns: Boolean);
var
  P, First: TOggPage;
  Limit, At: Int64;
  K: TOggKind;
  Chosen: Boolean;
  Body: PByte;
  Len, I: Integer;
begin
  inherited Create;
  FStream := AStream;
  FOwns := AOwns;
  FSize := AStream.Size;
  FCachePos := -1;
  FLastGranule := -1;

  Limit := FSize;
  if Limit > START_SCAN then Limit := START_SCAN;
  if not FindPage(0, Limit, First) then raise EOggError.Create(ERR_NOT_OGG);
  FFirstPage := First.Start;

  { the first pages of all streams that begin here stand together: the first
    with sound this program plays is taken, else the very first }
  FSerial := First.Serial;
  FKind := okNone;
  Chosen := False;
  FBeside := False;
  At := First.Start;
  while PageAt(At, P, True) and ((P.Flags and FLAG_FIRST) <> 0) do
  begin
    { the first packet of a stream lies on its first page }
    Len := 0;
    for I := 0 to P.SegCount - 1 do
    begin
      Inc(Len, P.Lacing[I]);
      if P.Lacing[I] < 255 then Break;
    end;
    Body := Fetch(P.BodyStart, Len);
    if Body <> nil then K := OggKindOf(Body, Len) else K := okOther;
    if FKind = okNone then
    begin
      FSerial := P.Serial;
      FKind := K;
    end;
    if (not Chosen) and (K in [okVorbis, okOpus]) then
    begin
      FSerial := P.Serial;
      FKind := K;
      Chosen := True;
    end;
    FBeside := FBeside or (At > First.Start);
    At := P.Start + P.Size;
  end;
  if FKind = okNone then FKind := okOther;
  Rewind;
end;

destructor TOggReader.Destroy;
begin
  if FOwns then FStream.Free;
  inherited;
end;

{ ACount bytes of the file from APos on; nil when the file does not have them }
function TOggReader.Fetch(APos: Int64; ACount: Integer): PByte;
var
  Want, Got: Integer;
begin
  Result := nil;
  if (APos < 0) or (ACount < 0) or (ACount > FSize - APos) then Exit;
  if (FCachePos < 0) or (APos < FCachePos) or (APos + ACount > FCachePos + FCacheLen) then
  begin
    Want := CACHE_BYTES;
    if Want < ACount then Want := ACount;
    if Want > FSize - APos then Want := Integer(FSize - APos);
    if Length(FCache) < Want then SetLength(FCache, Want);
    FStream.Position := APos;
    Got := FStream.Read(FCache[0], Want);
    if Got < 0 then Got := 0;
    FCachePos := APos;
    FCacheLen := Got;
    if Got < ACount then Exit;
  end;
  if ACount = 0 then Result := @FCache[0]   // (never read through)
  else Result := @FCache[APos - FCachePos];
end;

{ The page that begins at APos. ACheck: its checksum must fit. }
function TOggReader.PageAt(APos: Int64; out APage: TOggPage; ACheck: Boolean): Boolean;
var
  H, B: PByte;
  I, N, Body: Integer;
  Stored, Crc: Cardinal;
  Zero: array[0..3] of Byte;
begin
  Result := False;
  APage := Default(TOggPage);
  H := Fetch(APos, HEAD_BYTES);
  if H = nil then Exit;
  if (H[0] <> Ord('O')) or (H[1] <> Ord('g')) or (H[2] <> Ord('g')) or (H[3] <> Ord('S')) or (H[4] <> 0) then Exit;
  N := H[26];
  H := Fetch(APos, HEAD_BYTES + N);
  if H = nil then Exit;
  Body := 0;
  for I := 0 to N - 1 do
  begin
    APage.Lacing[I] := H[HEAD_BYTES + I];
    Inc(Body, H[HEAD_BYTES + I]);
  end;
  if HEAD_BYTES + N + Body > FSize - APos then Exit;
  APage.Start := APos;
  APage.Size := HEAD_BYTES + N + Body;
  APage.Flags := H[5];
  APage.Granule := Int64(PQWord(H + 6)^);
  APage.Granule := LEtoN(APage.Granule);
  { no file reaches such a position: it is handed out as the largest one,
    so that a reader may add the samples of its packets to any position it
    is given, and knows this one for a number that says nothing }
  if APage.Granule > OGG_MAX_GRANULE then
    APage.Granule := OGG_MAX_GRANULE;
  APage.Serial := LEtoN(PCardinal(H + 14)^);
  APage.Seq := LEtoN(PCardinal(H + 18)^);
  Stored := LEtoN(PCardinal(H + 22)^);
  APage.SegCount := N;
  APage.BodyStart := APos + HEAD_BYTES + N;
  APage.BodySize := Body;
  if ACheck then
  begin
    B := Fetch(APos, APage.Size);
    if B = nil then Exit;
    FillChar(Zero, SizeOf(Zero), 0);
    Crc := OggCrc(0, B, 22);
    Crc := OggCrc(Crc, @Zero[0], 4);
    Crc := OggCrc(Crc, B + 26, APage.Size - 26);
    if Crc <> Stored then Exit;
  end;
  Result := True;
end;

{ The first page with a fitting checksum that begins in AFrom .. ALimit - 1 }
function TOggReader.FindPage(AFrom, ALimit: Int64; out APage: TOggPage): Boolean;
var
  At: Int64;
  P: PByte;
  Have, I: Integer;
begin
  Result := False;
  APage := Default(TOggPage);
  if AFrom < 0 then AFrom := 0;
  if ALimit > FSize then ALimit := FSize;
  At := AFrom;
  while At < ALimit do
  begin
    Have := CACHE_BYTES;
    if Have > FSize - At then Have := Integer(FSize - At);
    if Have < 4 then Exit;
    P := Fetch(At, Have);
    if P = nil then Exit;
    I := 0;
    while I <= Have - 4 do
    begin
      if At + I >= ALimit then Exit;
      if (P[I] = Ord('O')) and (P[I + 1] = Ord('g')) and (P[I + 2] = Ord('g')) and (P[I + 3] = Ord('S')) then
      begin
        if PageAt(At + I, APage, True) then Exit(True);
        { (the look at that place may have moved the piece read ahead) }
        P := Fetch(At, Have);
        if P = nil then Exit;
      end;
      Inc(I);
    end;
    { the last three bytes may begin a page: looked at again }
    Inc(At, Have - 3);
  end;
end;

procedure TOggReader.DropPacket;
begin
  FPacketLen := 0;
end;

{ The stream's last page was read: does another stream begin behind it? }
procedure TOggReader.StreamEnded;
var
  P: TOggPage;
begin
  FEnded := True;
  if PageAt(FPos, P, True) and (P.Serial <> FSerial) and ((P.Flags and FLAG_FIRST) <> 0) then FMore := True;
end;

procedure TOggReader.ResetPackets;
begin
  FHavePage := False;
  FPacketLen := 0;
  FSkipRest := False;
  FSeqKnown := False;
  FEnded := False;
  FGapPending := False;
  FAnchorSet := False;
  FOnAnchor := False;
  FAnchorLoaded := False;
end;

procedure TOggReader.Rewind;
begin
  FPos := FFirstPage;
  ResetPackets;
  FDataSeen := False;
end;

{ The next page of the stream into FPage and FBody. False at the end. }
function TOggReader.NextOwnPage: Boolean;
var
  P: TOggPage;
  B: PByte;
  I: Integer;
  Lost: Boolean;
begin
  Result := False;
  repeat
    Lost := False;
    if not PageAt(FPos, P, True) then
    begin
      { no page here: the next one that is whole }
      if not FindPage(FPos + 1, FSize, P) then Exit;
      Lost := True;
    end;
    FPos := P.Start + P.Size;
    if P.Serial <> FSerial then
    begin
      { a stream that begins after ours has begun follows it; one that began
        with ours lies beside it }
      if ((P.Flags and FLAG_FIRST) <> 0) and FDataSeen then
      begin
        FMore := True;
        FPos := P.Start;
        Exit;
      end;
      if Lost then
      begin
        Inc(FGaps);
        FGapPending := True;
        DropPacket;
      end;
      Continue;
    end;
    if FSeqKnown and (P.Seq <> FNextSeq) then Lost := True;
    { the numbers go on at 0 behind the largest }
    {$push}{$R-}{$Q-}
    FNextSeq := P.Seq + 1;
    {$pop}
    FSeqKnown := True;
    if (P.Flags and FLAG_FIRST) = 0 then FDataSeen := True;
    if Lost then
    begin
      Inc(FGaps);
      FGapPending := True;
      DropPacket;
    end;
    if (P.Flags and FLAG_CONTINUED) <> 0 then
    begin
      { the rest of a packet whose start is not there is passed over }
      if FPacketLen = 0 then FSkipRest := True;
    end
    else
    begin
      if FPacketLen > 0 then
      begin
        { a packet that was to go on, and did not }
        Inc(FGaps);
        FGapPending := True;
        DropPacket;
      end;
      FSkipRest := False;
    end;
    B := Fetch(P.BodyStart, P.BodySize);
    if B = nil then Exit;
    if Length(FBody) < P.BodySize + 1 then SetLength(FBody, P.BodySize + 1);
    if P.BodySize > 0 then Move(B^, FBody[0], P.BodySize);
    { the first page read after a seek is the page that was found }
    if FAnchorSet then
    begin
      FOnAnchor := not FAnchorLoaded;
      FAnchorLoaded := True;
    end;
    FPage := P;
    FSegIndex := 0;
    FBodyPos := 0;
    FLastDone := -1;
    for I := 0 to P.SegCount - 1 do
      if P.Lacing[I] < 255 then FLastDone := I;
    FHavePage := True;
    Result := True;
  until Result;
end;

function TOggReader.ReadPacket(out APacket: TOggPacket): Boolean;
var
  L, Seg: Integer;
begin
  Result := False;
  APacket := Default(TOggPacket);
  APacket.Granule := -1;
  APacket.Start := -1;
  repeat
    if not FHavePage then
    begin
      if FEnded then Exit;
      if not NextOwnPage then
      begin
        FEnded := True;
        Exit;
      end;
    end;
    while FSegIndex < FPage.SegCount do
    begin
      Seg := FSegIndex;
      L := FPage.Lacing[Seg];
      Inc(FSegIndex);
      if FSkipRest then
      begin
        Inc(FBodyPos, L);
        if L < 255 then FSkipRest := False;
        Continue;
      end;
      if FPacketLen > OGG_MAX_PACKET - L then
      begin
        { larger than any packet this program takes: passed over }
        DropPacket;
        Inc(FGaps);
        FGapPending := True;
        Inc(FBodyPos, L);
        FSkipRest := L = 255;
        Continue;
      end;
      if Length(FPacket) < FPacketLen + L + 1 then SetLength(FPacket, (FPacketLen + L) * 2 + 4096);
      if L > 0 then Move(FBody[FBodyPos], FPacket[FPacketLen], L);
      Inc(FPacketLen, L);
      Inc(FBodyPos, L);
      if L < 255 then
      begin
        APacket.Data := @FPacket[0];
        APacket.Size := FPacketLen;
        if Seg = FLastDone then
        begin
          APacket.Granule := FPage.Granule;
          APacket.Last := (FPage.Flags and FLAG_LAST) <> 0;
        end;
        { the first packet that ends behind the last one of the page a seek
          found begins at that page's position }
        if FAnchorSet and not (FOnAnchor and (Seg <= FLastDone)) then
        begin
          APacket.Start := FAnchor;
          FAnchorSet := False;
        end;
        APacket.AfterGap := FGapPending;
        FGapPending := False;
        FPacketLen := 0;
        { the page is done with its last segment }
        if FSegIndex >= FPage.SegCount then
        begin
          FHavePage := False;
          if (FPage.Flags and FLAG_LAST) <> 0 then StreamEnded;
        end;
        Exit(True);
      end;
    end;
    { the page ends inside a packet: it goes on with the next page }
    FHavePage := False;
    if (FPage.Flags and FLAG_LAST) <> 0 then
    begin
      StreamEnded;
      Exit;
    end;
  until False;
end;

{ True when no page of the stream begins at or behind APos. A stream alone
  has its pages together: the first page found decides. With a stream
  beside it, its pages lie among the other's, so the pages of a stretch
  behind APos are looked at. }
function TOggReader.OursEndsBefore(APos: Int64): Boolean;
var
  P: TOggPage;
  At, Limit: Int64;
begin
  if not FBeside then
    Exit(not (FindPage(APos, FSize, P) and (P.Serial = FSerial)));
  Result := True;
  Limit := FSize;
  if Limit - APos > BESIDE_REACH then Limit := APos + BESIDE_REACH;
  At := APos;
  while (At < Limit) and FindPage(At, Limit, P) do
  begin
    if P.Serial = FSerial then Exit(False);
    At := P.Start + P.Size;
  end;
end;

{ Where the stream ends in the file, and its last position }
procedure TOggReader.FindEnd;
var
  P: TOggPage;
  Lo, Hi, Mid, At, From, Span, EndAt: Int64;
  Found, OursGoesOn: Boolean;
begin
  if FEndKnown then Exit;
  FEndKnown := True;
  FDataEnd := FSize;
  FLastGranule := -1;

  { the end of the file belongs to the stream, unless another one follows:
    then the place where its pages stop is found by halving }
  Span := TAIL_FIRST;
  if Span > FSize - FFirstPage then Span := FSize - FFirstPage;
  From := FSize - Span;
  Found := False;
  OursGoesOn := False;
  At := From;
  while FindPage(At, FSize, P) do
  begin
    Found := Found or (P.Serial = FSerial);
    { streams side by side all begin in front of the first page of sound:
      one that begins behind a later page of this stream follows it }
    if (P.Serial = FSerial) and ((P.Flags and FLAG_FIRST) = 0) then
      OursGoesOn := True
    else if (P.Serial <> FSerial) and ((P.Flags and FLAG_FIRST) <> 0) and OursGoesOn then
      FMore := True;
    At := P.Start + P.Size;
  end;
  EndAt := FSize;
  if not Found then
  begin
    Lo := FFirstPage;
    Hi := FSize;
    while Hi - Lo > BISECT_MIN do
    begin
      Mid := Lo + (Hi - Lo) div 2;
      if OursEndsBefore(Mid) then Hi := Mid else Lo := Mid;
    end;
    EndAt := Hi;
    { a stream that follows begins with its first page; one that lies beside
      this one only goes on }
    if (not FBeside) or (FindPage(EndAt, FSize, P) and ((P.Flags and FLAG_FIRST) <> 0)) then
      FMore := True;
  end;

  { the last page of the stream in front of EndAt that names a position: in
    its last stretch, a longer one when none is found there }
  Span := TAIL_FIRST;
  repeat
    From := EndAt - Span;
    if From < FFirstPage then From := FFirstPage;
    At := From;
    Found := False;
    while (At < EndAt) and FindPage(At, EndAt, P) do
    begin
      if P.Serial = FSerial then
      begin
        FDataEnd := P.Start + P.Size;
        if P.Granule >= 0 then
        begin
          FLastGranule := P.Granule;
          Found := True;
        end;
      end;
      At := P.Start + P.Size;
    end;
    if Found or (From = FFirstPage) then Break;
    Span := Span * 8;
  until False;
  if FDataEnd > EndAt then FDataEnd := EndAt;
end;

function TOggReader.LastGranule: Int64;
begin
  FindEnd;
  Result := FLastGranule;
end;

function TOggReader.DataEnd: Int64;
begin
  FindEnd;
  Result := FDataEnd;
end;

function TOggReader.SeekGranule(ATarget: Int64; out AGranule: Int64): Boolean;
var
  P: TOggPage;
  Lo, Hi, Mid, At, Best: Int64;
  Take: Boolean;
begin
  FindEnd;
  AGranule := 0;
  Best := -1;

  { halving: Lo is always the start of the file's first page or of a page of
    the stream that ends at or before the target }
  Lo := FFirstPage;
  Hi := FDataEnd;
  while Hi - Lo > BISECT_MIN do
  begin
    Mid := Lo + (Hi - Lo) div 2;
    Take := False;
    At := Mid;
    { the first page of the stream behind the middle that names a position }
    while (At < Hi) and FindPage(At, Hi, P) do
    begin
      if (P.Serial = FSerial) and (P.Granule >= 0) then
      begin
        Take := (P.Granule > 0) and (P.Granule <= ATarget);
        Break;
      end;
      At := P.Start + P.Size;
    end;
    if Take then
    begin
      Lo := P.Start;
      Best := P.Start;
      AGranule := P.Granule;
    end
    else
      Hi := Mid;
  end;

  { page by page from there }
  At := Lo;
  while (At < FDataEnd) and FindPage(At, FDataEnd, P) do
  begin
    if (P.Serial = FSerial) and (P.Granule >= 0) then
    begin
      if P.Granule > ATarget then Break;
      if P.Granule > 0 then
      begin
        Best := P.Start;
        AGranule := P.Granule;
      end;
    end;
    At := P.Start + P.Size;
  end;

  ResetPackets;
  if Best < 0 then
  begin
    AGranule := 0;
    Rewind;
    Exit(False);
  end;
  { the page itself is read again: a packet that begins on it and goes on
    into the next page is there from its first byte }
  FPos := Best;
  FDataSeen := True;
  FAnchor := AGranule;
  FAnchorSet := True;
  Result := True;
end;

initialization
  BuildCrcTable;

end.
