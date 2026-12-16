{ =============================================================================
  AulumicNS - ALAsf
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The ASF container (the file format of Windows Media Audio, .wma): the
  reader of the sound of one audio stream.

  A file begins with a header of objects - each a 16-byte name, its size and
  its content - that say how long the file plays, how large its data packets
  are and what its streams hold. The data follows as packets of one fixed
  size. A packet carries one or more payloads; a payload is a piece of a
  media object of one stream, and the pieces of an object may lie in several
  packets. TAsfReader hands out the media objects of the first audio stream,
  whole and in order, each with its time. Written after the ASF reader of
  FFmpeg (libavformat/asfdec_f.c, LGPL 2.1 or later; see THIRD-PARTY-NOTICES).

  Nothing the file says is believed without a look at the bytes that are
  there: sizes are compared with what is left of the header, the packet or the
  file before they are used. A packet that cannot be read is passed over and
  counted, and the next object handed out says that something was lost before
  it (AfterGap).

  The reader refuses nothing by itself but a file that is no ASF file or
  whose header cannot be read: a file that is protected, has no audio stream
  or holds another codec is for its caller to refuse by name (Protected_,
  Audio.StreamNumber, Audio.FormatTag).

  Seeking goes by the objects' times: SeekTime finds the last packet in which
  an object begins at or before a time; the next object handed out is the
  first that begins in that packet.
  =============================================================================}
unit ALAsf;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  { a data packet larger than this is no packet of a sound file }
  ASF_MAX_PACKET = 4 * 1024 * 1024;
  { the largest media object handed out }
  ASF_MAX_OBJECT = 16 * 1024 * 1024;
  { the most header objects that are listed }
  ASF_MAX_HEADER_OBJECTS = 4096;

  { the codecs of an audio stream }
  ASF_TAG_WMA1 = $0160;
  ASF_TAG_WMA2 = $0161;
  ASF_TAG_WMA_PRO = $0162;
  ASF_TAG_WMA_LOSSLESS = $0163;
  ASF_TAG_WMA_VOICE = $000A;

  { the names of the objects a reader of sound or of tags meets }
  ASF_GUID_HEADER = '75B22630-668E-11CF-A6D9-00AA0062CE6C';
  ASF_GUID_DATA = '75B22636-668E-11CF-A6D9-00AA0062CE6C';
  ASF_GUID_FILE_PROPERTIES = '8CABDCA1-A947-11CF-8EE4-00C00C205365';
  ASF_GUID_STREAM_PROPERTIES = 'B7DC0791-A9B7-11CF-8EE6-00C00C205365';
  ASF_GUID_HEADER_EXTENSION = '5FBF03B5-A92E-11CF-8EE3-00C00C205365';
  ASF_GUID_CONTENT_DESCRIPTION = '75B22633-668E-11CF-A6D9-00AA0062CE6C';
  ASF_GUID_EXTENDED_CONTENT = 'D2D0A440-E307-11D2-97F0-00A0C95EA850';
  ASF_GUID_METADATA = 'C5F8CBEA-5BAF-4877-8467-AA8C44FA4CCA';
  ASF_GUID_METADATA_LIBRARY = '44231C94-9498-49D1-A141-1D134E457054';
  ASF_GUID_PADDING = '1806D474-CADF-4509-A4BA-9AABCB96AAE8';
  ASF_GUID_AUDIO_MEDIA = 'F8699E40-5B4D-11CF-A8FD-00805F5C442B';
  ASF_GUID_AUDIO_SPREAD = 'BFC3CD50-618F-11CF-8BB2-00AA00B4E220';
  ASF_GUID_ENCRYPTION = '2211B3FB-BD23-11D2-B4B7-00A0C955FC6E';
  ASF_GUID_EXTENDED_ENCRYPTION = '298AE614-2622-4C17-B935-DAE07EE9289C';
  ASF_GUID_ADVANCED_ENCRYPTION = '43058533-6981-49E6-9B74-AD12CB86D58C';
  ASF_GUID_PLAYREADY = '9A04F079-9840-4286-AB92-E65BE0885F95';

type
  EAsfError = class(Exception);

  { the name of an object, as its 16 bytes lie in the file }
  TAsfGuid = array[0..15] of Byte;

  { an object of the header: where it begins (at its name) and its whole size }
  TAsfHeaderObject = record
    Guid: TAsfGuid;
    Pos, Size: Int64;
    InExtension: Boolean;    // it lies inside the header extension object
  end;

  { what the first audio stream holds; StreamNumber 0: the file has none }
  TAsfAudio = record
    StreamNumber: Integer;
    FormatTag: Word;
    Channels: Integer;
    SampleRate: Integer;
    AvgBytesPerSec: Cardinal;
    BlockAlign: Integer;
    BitsPerSample: Integer;
    Extra: TBytes;           // the codec's own data behind the wave format
    Encrypted: Boolean;      // the stream's own flag
    Interleaved: Boolean;    // its sound is spread over several packets: not read
  end;

  { a media object. Data is valid until the next call of the reader. }
  TAsfObject = record
    Data: PByte;
    Size: Integer;
    TimeMs: Int64;           // when it plays, from the start of the music
    KeyFrame: Boolean;
    AfterGap: Boolean;       // something in front of it was lost or passed over
    Packet: Int64;           // the data packet it begins in
  end;

  TAsfReader = class
  private
    FStream: TStream;
    FOwns: Boolean;
    FSize: Int64;
    FObjects: array of TAsfHeaderObject;
    FHeaderSize: Int64;
    FAudio: TAsfAudio;
    FAudioStreams, FOtherStreams: Integer;
    FProtected: Boolean;
    FPacketSize: Integer;
    FPacketCount: Int64;
    FDataStart, FDataEnd: Int64;
    FPlay100ns: Int64;
    FPrerollMs: Int64;
    FDamaged: Int64;
    FDamagedUpTo: Int64;     // the last packet counted as damaged
    FPacketsLoaded: Int64;
    FReadLimit: Int64;
    { the packet being read }
    FBuf: TBytes;
    FNextPacket: Int64;      // the packet to load next
    FPacketIx: Int64;        // the packet in FBuf
    FPos, FEnd, FLimit: Integer;
    FProperty: Byte;
    FLenType: Integer;       // how a payload says its length; -1: one payload to the end
    FPayloadsLeft: Integer;
    FSendTime: Int64;
    { a payload that is several whole objects }
    FSubPos, FSubEnd: Integer;
    FSubTime, FSubDelta: Int64;
    FSubKey: Boolean;
    { the object being put together }
    FObj: TBytes;
    FObjHave, FObjSize: Integer;
    FObjNumber: Cardinal;
    FObjTime: Int64;
    FObjKey: Boolean;
    FObjPacket: Int64;
    FAssembling: Boolean;
    FGap: Boolean;
    procedure ReadAt(APos: Int64; var ABuf; ACount: Integer);
    procedure ReadHeader;
    procedure ReadHeaderObjects(AFrom, ATo: Int64; AInExtension: Boolean);
    procedure TakeFileProperties(const AObj: TAsfHeaderObject);
    procedure TakeStreamProperties(const AObj: TAsfHeaderObject);
    function LoadPacket(AIndex: Int64): Boolean;
    function TakeVar(AType: Integer; out AValue: Cardinal): Boolean;
    function NextPayload(out AStream: Integer; out AKey: Boolean; out ANumber, AOffset: Cardinal;
      out AReplicated: Integer; out AObjSize: Cardinal; out ATime: Int64; out AData, ALen: Integer): Boolean;
    procedure DropPacket;
    procedure ClearState;
    function FirstStartFrom(AIndex, ABefore: Int64; out AFound, ATime: Int64): Boolean;
    function GetObject(AIndex: Integer): TAsfHeaderObject;
    function GetObjectCount: Integer;
  public
    constructor Create(AStream: TStream; AOwnsStream: Boolean);
    destructor Destroy; override;
    { The next media object of the audio stream; False at the end of the data }
    function ReadObject(out AObj: TAsfObject): Boolean;
    { Back to the first data packet }
    procedure Rewind;
    { To the last packet in which an object begins at or before ATimeMs }
    procedure SeekTime(ATimeMs: Int64);
    { To packet AIndex: the next object handed out is the first that begins
      in it or behind it }
    procedure SeekPacket(AIndex: Int64);
    property Audio: TAsfAudio read FAudio;
    property AudioStreams: Integer read FAudioStreams;
    property OtherStreams: Integer read FOtherStreams;
    { the file carries an object of a copy protection }
    property Protected_: Boolean read FProtected;
    property PacketSize: Integer read FPacketSize;
    property PacketCount: Int64 read FPacketCount;
    property DataStart: Int64 read FDataStart;
    property DataEnd: Int64 read FDataEnd;
    { how long the music plays, as the header says it, in units of 100 ns
      (0: not said) }
    property Duration100ns: Int64 read FPlay100ns;
    { the packets that could not be read whole, each counted once }
    property DamagedPackets: Int64 read FDamaged;
    { the packets read from the file since it was opened }
    property PacketsLoaded: Int64 read FPacketsLoaded;
    { ReadObject reads no packet behind this one (High(Int64): no limit) }
    property ReadLimit: Int64 read FReadLimit write FReadLimit;    property HeaderSize: Int64 read FHeaderSize;
    property HeaderObjectCount: Integer read GetObjectCount;
    property HeaderObjects[AIndex: Integer]: TAsfHeaderObject read GetObject;
  end;

{ The name of an object from its written form
  ('75B22630-668E-11CF-A6D9-00AA0062CE6C'), as its bytes lie in a file }
function AsfGuid(const AText: string): TAsfGuid;
function AsfSameGuid(const A, B: TAsfGuid): Boolean;
{ What a codec is called: 'WMA Lossless', 'WMA', 'WMA Pro', 'WMA Voice', or
  its number }
function AsfCodecName(ATag: Word): string;
{ The stream begins as an ASF file does }
function AsfLooksLikeFile(AStream: TStream): Boolean;

implementation

const
  WAVE_EXTENSIBLE = $FFFE;
  WAVE_NAME_TAIL: array[0..13] of Byte = ($00, $00, $00, $00, $10, $00, $80, $00, $00, $AA, $00, $38, $9B, $71);

const
  OBJECT_HEAD = 24;          // name and size
  HEADER_HEAD = 30;          // the header object's own fields
  DATA_HEAD = 50;            // the data object's fields in front of its packets
  EXTENSION_HEAD = 46;
  { how far the search for a packet with the start of an object goes }
  START_REACH = 64;
  ERR_NOT_ASF = 'This is not a Windows Media (ASF) file.';
  ERR_HEADER = 'The header of this Windows Media file is damaged.';
  ERR_PACKETS = 'This Windows Media file has data packets of changing sizes, which are not supported.';
  ERR_NO_DATA = 'Could not find audio data in Windows Media file.';

function HexValue(C: Char): Integer;
begin
  case C of
    '0'..'9': Result := Ord(C) - Ord('0');
    'A'..'F': Result := Ord(C) - Ord('A') + 10;
    'a'..'f': Result := Ord(C) - Ord('a') + 10;
  else
    Result := -1;
  end;
end;

function AsfGuid(const AText: string): TAsfGuid;
const
  { where the 16 bytes of the written form lie in the file: the first three
    groups are numbers with the low byte first }
  ORDER: array[0..15] of Integer = (3, 2, 1, 0, 5, 4, 7, 6, 8, 9, 10, 11, 12, 13, 14, 15);
var
  Raw: array[0..15] of Byte;
  I, N, Hi: Integer;
begin
  N := 0;
  Hi := -1;
  FillChar(Raw, SizeOf(Raw), 0);
  for I := 1 to Length(AText) do
  begin
    if HexValue(AText[I]) < 0 then
      Continue;
    if Hi < 0 then
      Hi := HexValue(AText[I])
    else
    begin
      if N < 16 then
        Raw[N] := Byte(Hi * 16 + HexValue(AText[I]));
      Inc(N);
      Hi := -1;
    end;
  end;
  if N <> 16 then
    raise EAsfError.Create('Not the name of an ASF object: ' + AText);
  for I := 0 to 15 do
    Result[I] := Raw[ORDER[I]];
end;

function AsfSameGuid(const A, B: TAsfGuid): Boolean;
begin
  Result := CompareMem(@A[0], @B[0], 16);
end;

function IsGuid(const A: TAsfGuid; const AText: string): Boolean;
begin
  Result := AsfSameGuid(A, AsfGuid(AText));
end;

function AsfCodecName(ATag: Word): string;
begin
  case ATag of
    ASF_TAG_WMA_LOSSLESS: Result := 'WMA Lossless';
    ASF_TAG_WMA1, ASF_TAG_WMA2: Result := 'WMA';
    ASF_TAG_WMA_PRO: Result := 'WMA Pro';
    ASF_TAG_WMA_VOICE: Result := 'WMA Voice';
  else
    Result := Format('codec %.4x', [ATag]);
  end;
end;

function AsfLooksLikeFile(AStream: TStream): Boolean;
var
  G: TAsfGuid;
  Was: Int64;
begin
  Result := False;
  if AStream = nil then Exit;
  Was := AStream.Position;
  try
    AStream.Position := 0;
    if AStream.Read(G, 16) = 16 then
      Result := IsGuid(G, ASF_GUID_HEADER);
  finally
    AStream.Position := Was;
  end;
end;

function LE16(P: PByte): Integer; inline;
begin
  Result := P[0] or (P[1] shl 8);
end;

function LE32(P: PByte): Cardinal; inline;
begin
  Result := Cardinal(P[0]) or (Cardinal(P[1]) shl 8) or (Cardinal(P[2]) shl 16) or (Cardinal(P[3]) shl 24);
end;

function LE64(P: PByte): Int64; inline;
var
  Q: QWord;
begin
  Q := QWord(LE32(P)) or (QWord(LE32(P + 4)) shl 32);
  { a number above what a file position can be counts as the largest one }
  if Q > QWord(High(Int64)) then
    Result := High(Int64)
  else
    Result := Int64(Q);
end;

{ ---- TAsfReader ---- }

constructor TAsfReader.Create(AStream: TStream; AOwnsStream: Boolean);
begin
  inherited Create;
  FStream := AStream;
  { a reader that owns its stream frees it also when it does not come to be }
  FOwns := AOwnsStream;
  FSize := FStream.Size;
  FReadLimit := High(Int64);
  FDamagedUpTo := -1;
  ReadHeader;
  Rewind;
end;

destructor TAsfReader.Destroy;
begin
  if FOwns then
    FStream.Free;
  inherited Destroy;
end;

procedure TAsfReader.ReadAt(APos: Int64; var ABuf; ACount: Integer);
begin
  if (APos < 0) or (ACount < 0) or (ACount > FSize - APos) then
    raise EAsfError.Create(ERR_HEADER);
  FStream.Position := APos;
  if FStream.Read(ABuf, ACount) <> ACount then
    raise EAsfError.Create(ERR_HEADER);
end;

function TAsfReader.GetObjectCount: Integer;
begin
  Result := Length(FObjects);
end;

function TAsfReader.GetObject(AIndex: Integer): TAsfHeaderObject;
begin
  if (AIndex < 0) or (AIndex > High(FObjects)) then
    raise EAsfError.Create('No such header object');
  Result := FObjects[AIndex];
end;

procedure TAsfReader.ReadHeaderObjects(AFrom, ATo: Int64; AInExtension: Boolean);
var
  Head: array[0..OBJECT_HEAD - 1] of Byte;
  Ext: array[0..EXTENSION_HEAD - OBJECT_HEAD - 1] of Byte;
  At, Size, Inner: Int64;
  N: Integer;
begin
  At := AFrom;
  while At < ATo do
  begin
    { what is left is too short for an object: bytes of padding }
    if ATo - At < OBJECT_HEAD then
      Break;
    ReadAt(At, Head, OBJECT_HEAD);
    Size := LE64(@Head[16]);
    if (Size < OBJECT_HEAD) or (Size > ATo - At) then
      raise EAsfError.Create(ERR_HEADER);
    N := Length(FObjects);
    if N >= ASF_MAX_HEADER_OBJECTS then
      raise EAsfError.Create(ERR_HEADER);
    SetLength(FObjects, N + 1);
    Move(Head[0], FObjects[N].Guid[0], 16);
    FObjects[N].Pos := At;
    FObjects[N].Size := Size;
    FObjects[N].InExtension := AInExtension;
    if IsGuid(FObjects[N].Guid, ASF_GUID_FILE_PROPERTIES) then
      TakeFileProperties(FObjects[N])
    else if IsGuid(FObjects[N].Guid, ASF_GUID_STREAM_PROPERTIES) then
      TakeStreamProperties(FObjects[N])
    else if IsGuid(FObjects[N].Guid, ASF_GUID_ENCRYPTION) or
      IsGuid(FObjects[N].Guid, ASF_GUID_EXTENDED_ENCRYPTION) or
      IsGuid(FObjects[N].Guid, ASF_GUID_ADVANCED_ENCRYPTION) or
      IsGuid(FObjects[N].Guid, ASF_GUID_PLAYREADY) then
      FProtected := True
    else if (not AInExtension) and IsGuid(FObjects[N].Guid, ASF_GUID_HEADER_EXTENSION) then
    begin
      if Size < EXTENSION_HEAD then
        raise EAsfError.Create(ERR_HEADER);
      ReadAt(At + OBJECT_HEAD, Ext, SizeOf(Ext));
      Inner := LE32(@Ext[18]);
      if Inner > Size - EXTENSION_HEAD then
        raise EAsfError.Create(ERR_HEADER);
      ReadHeaderObjects(At + EXTENSION_HEAD, At + EXTENSION_HEAD + Inner, True);
    end;
    At := At + Size;
  end;
end;

procedure TAsfReader.TakeFileProperties(const AObj: TAsfHeaderObject);
var
  B: array[0..79] of Byte;
  MinSize, MaxSize: Cardinal;
begin
  if AObj.Size < OBJECT_HEAD + SizeOf(B) then
    raise EAsfError.Create(ERR_HEADER);
  ReadAt(AObj.Pos + OBJECT_HEAD, B, SizeOf(B));
  FPacketCount := LE64(@B[32]);
  FPlay100ns := LE64(@B[40]);
  FPrerollMs := LE64(@B[56]);
  MinSize := LE32(@B[68]);
  MaxSize := LE32(@B[72]);
  if MinSize <> MaxSize then
    raise EAsfError.Create(ERR_PACKETS);
  if (MinSize < 16) or (MinSize > ASF_MAX_PACKET) then
    raise EAsfError.Create(ERR_HEADER);
  FPacketSize := Integer(MinSize);
  { a run-in no file has would make every time one before the start }
  if (FPrerollMs < 0) or (FPrerollMs > 3600 * 1000) then
    FPrerollMs := 0;
  { the length is said with the run-in in it }
  if FPlay100ns > FPrerollMs * 10000 then
    FPlay100ns := FPlay100ns - FPrerollMs * 10000
  else
    FPlay100ns := 0;
end;

procedure TAsfReader.TakeStreamProperties(const AObj: TAsfHeaderObject);
var
  B: array[0..53] of Byte;
  W: array[0..17] of Byte;
  TypeLen, CorrLen: Int64;
  Room: Int64;
  Flags, Number, ExtraLen: Integer;
  G, Corr: TAsfGuid;
  Span: Byte;
begin
  if AObj.Size < OBJECT_HEAD + SizeOf(B) then
    raise EAsfError.Create(ERR_HEADER);
  ReadAt(AObj.Pos + OBJECT_HEAD, B, SizeOf(B));
  Move(B[0], G[0], 16);
  Move(B[16], Corr[0], 16);
  TypeLen := LE32(@B[40]);
  CorrLen := LE32(@B[44]);
  Flags := LE16(@B[48]);
  Number := Flags and $7F;
  Room := AObj.Size - OBJECT_HEAD - SizeOf(B);
  if (TypeLen > Room) or (CorrLen > Room - TypeLen) then
    raise EAsfError.Create(ERR_HEADER);
  if not IsGuid(G, ASF_GUID_AUDIO_MEDIA) then
  begin
    Inc(FOtherStreams);
    Exit;
  end;
  Inc(FAudioStreams);
  if (FAudio.StreamNumber <> 0) or (Number = 0) then
    Exit;
  { the wave format: 16 bytes, the count of the codec's own bytes, those }
  if TypeLen < 16 then
    raise EAsfError.Create(ERR_HEADER);
  FillChar(W, SizeOf(W), 0);
  if TypeLen >= 18 then
    ReadAt(AObj.Pos + OBJECT_HEAD + SizeOf(B), W, 18)
  else
    ReadAt(AObj.Pos + OBJECT_HEAD + SizeOf(B), W, 16);
  FAudio.StreamNumber := Number;
  FAudio.FormatTag := Word(LE16(@W[0]));
  FAudio.Channels := LE16(@W[2]);
  FAudio.SampleRate := Integer(LE32(@W[4]) and $7FFFFFFF);
  FAudio.AvgBytesPerSec := LE32(@W[8]);
  FAudio.BlockAlign := LE16(@W[12]);
  FAudio.BitsPerSample := LE16(@W[14]);
  FAudio.Encrypted := (Flags and $8000) <> 0;
  ExtraLen := LE16(@W[16]);
  if ExtraLen > TypeLen - 18 then
    ExtraLen := 0;
  SetLength(FAudio.Extra, ExtraLen);
  if ExtraLen > 0 then
    ReadAt(AObj.Pos + OBJECT_HEAD + SizeOf(B) + 18, FAudio.Extra[0], ExtraLen);
  { the extended wave format: the bits in use, the speakers and a name of
    16 bytes whose first two are the codec when the other fourteen are those
    of every such name; the codec's own bytes follow }
  if (FAudio.FormatTag = WAVE_EXTENSIBLE) and (ExtraLen >= 22) and
     CompareMem(@FAudio.Extra[8], @WAVE_NAME_TAIL[0], 14) then
  begin
    FAudio.FormatTag := Word(FAudio.Extra[6]) or (Word(FAudio.Extra[7]) shl 8);
    FAudio.Extra := Copy(FAudio.Extra, 22, ExtraLen - 22);
  end;
  { sound spread over several packets against losses on a line: the first
    byte says over how many }
  if IsGuid(Corr, ASF_GUID_AUDIO_SPREAD) and (CorrLen >= 1) then
  begin
    ReadAt(AObj.Pos + OBJECT_HEAD + SizeOf(B) + TypeLen, Span, 1);
    FAudio.Interleaved := Span > 1;
  end;
end;

procedure TAsfReader.ReadHeader;
var
  Head: array[0..HEADER_HEAD - 1] of Byte;
  Data: array[0..OBJECT_HEAD - 1] of Byte;
  G: TAsfGuid;
  Size, Fits: Int64;
begin
  if FSize < HEADER_HEAD then
    raise EAsfError.Create(ERR_NOT_ASF);
  FStream.Position := 0;
  if FStream.Read(Head, HEADER_HEAD) <> HEADER_HEAD then
    raise EAsfError.Create(ERR_NOT_ASF);
  Move(Head[0], G[0], 16);
  if not IsGuid(G, ASF_GUID_HEADER) then
    raise EAsfError.Create(ERR_NOT_ASF);
  FHeaderSize := LE64(@Head[16]);
  if (FHeaderSize < HEADER_HEAD) or (FHeaderSize > FSize) then
    raise EAsfError.Create(ERR_HEADER);
  FObjects := nil;
  FAudio := Default(TAsfAudio);
  ReadHeaderObjects(HEADER_HEAD, FHeaderSize, False);
  if FPacketSize = 0 then
    raise EAsfError.Create(ERR_HEADER);

  { the data object follows the header }
  FDataStart := 0;
  FDataEnd := 0;
  if FSize - FHeaderSize >= DATA_HEAD then
  begin
    ReadAt(FHeaderSize, Data, OBJECT_HEAD);
    Move(Data[0], G[0], 16);
    if IsGuid(G, ASF_GUID_DATA) then
    begin
      Size := LE64(@Data[16]);
      FDataStart := FHeaderSize + DATA_HEAD;
      { a size that is not said, or one beyond the file: to the file's end }
      if (Size >= DATA_HEAD) and (Size <= FSize - FHeaderSize) then
        FDataEnd := FHeaderSize + Size
      else
        FDataEnd := FSize;
    end;
  end;
  if FDataStart = 0 then
    raise EAsfError.Create(ERR_NO_DATA);
  { no more packets than the data holds, whatever the header says }
  Fits := (FDataEnd - FDataStart) div FPacketSize;
  if (FPacketCount <= 0) or (FPacketCount > Fits) then
    FPacketCount := Fits;
  SetLength(FBuf, FPacketSize);
end;

procedure TAsfReader.ClearState;
begin
  FPayloadsLeft := 0;
  FSubPos := 0;
  FSubEnd := 0;
  FAssembling := False;
  FObjHave := 0;
  FObjSize := 0;
end;

procedure TAsfReader.Rewind;
begin
  ClearState;
  FNextPacket := 0;
  FGap := False;
end;

{ A number of 0, 1, 2 or 4 bytes at FPos }
function TAsfReader.TakeVar(AType: Integer; out AValue: Cardinal): Boolean;
const
  COUNT: array[0..3] of Integer = (0, 1, 2, 4);
var
  N: Integer;
begin
  AValue := 0;
  N := COUNT[AType and 3];
  if N > FLimit - FPos then
    Exit(False);
  case N of
    1: AValue := FBuf[FPos];
    2: AValue := Cardinal(LE16(@FBuf[FPos]));
    4: AValue := LE32(@FBuf[FPos]);
  end;
  Inc(FPos, N);
  Result := True;
end;

{ The rest of the packet in FBuf cannot be read }
procedure TAsfReader.DropPacket;
begin
  { a packet read again after a seek is not counted again }
  if FPacketIx > FDamagedUpTo then
  begin
    Inc(FDamaged);
    FDamagedUpTo := FPacketIx;
  end;
  FPayloadsLeft := 0;
  FSubPos := 0;
  FSubEnd := 0;
  FAssembling := False;
  FGap := True;
end;

{ Reads packet AIndex and its own fields. False: there is no such packet, or
  it cannot be read from the file. A packet whose fields make no sense has
  no payloads and is counted. }
function TAsfReader.LoadPacket(AIndex: Int64): Boolean;
var
  C, Flags: Byte;
  Length_, Pad, Dummy: Cardinal;
  Ok: Boolean;
begin
  Result := False;
  FPayloadsLeft := 0;
  FSubPos := 0;
  FSubEnd := 0;
  if (AIndex < 0) or (AIndex >= FPacketCount) then
    Exit;
  FStream.Position := FDataStart + AIndex * FPacketSize;
  if FStream.Read(FBuf[0], FPacketSize) <> FPacketSize then
    Exit;
  Result := True;
  Inc(FPacketsLoaded);
  FPacketIx := AIndex;
  FPos := 0;
  FLimit := FPacketSize;
  FEnd := FPacketSize;
  Ok := True;
  C := FBuf[0];
  Inc(FPos);
  { bytes of error correction in front: their count is in the low four bits }
  if (C and $80) <> 0 then
  begin
    if (C and $60) = 0 then
      Inc(FPos, C and $0F);
    if FPos + 2 > FLimit then
      Ok := False
    else
    begin
      C := FBuf[FPos];
      Inc(FPos);
    end;
  end;
  if Ok and (FPos + 1 > FLimit) then
    Ok := False;
  if Ok then
  begin
    Flags := C;
    FProperty := FBuf[FPos];
    Inc(FPos);
    Length_ := 0;
    Pad := 0;
    Dummy := 0;
    Ok := TakeVar(Flags shr 5, Length_) and TakeVar(Flags shr 1, Dummy) and TakeVar(Flags shr 3, Pad);
    if Ok and ((Flags shr 5) and 3 = 0) then
      Length_ := Cardinal(FPacketSize);
    { a packet says no more than its place in the file holds }
    if Ok and ((Length_ = 0) or (Length_ > Cardinal(FPacketSize)) or (Pad >= Length_)) then
      Ok := False;
    if Ok and (FPos + 6 > FLimit) then
      Ok := False;
    if Ok then
    begin
      FSendTime := LE32(@FBuf[FPos]);
      Inc(FPos, 6);
      FLimit := Integer(Length_);
      FEnd := Integer(Length_ - Pad);
      if (Flags and 1) <> 0 then
      begin
        if FPos + 1 > FEnd then
          Ok := False
        else
        begin
          FPayloadsLeft := FBuf[FPos] and $3F;
          FLenType := FBuf[FPos] shr 6;
          Inc(FPos);
        end;
      end
      else
      begin
        FPayloadsLeft := 1;
        FLenType := -1;
      end;
      if Ok and (FPos > FEnd) then
        Ok := False;
    end;
  end;
  if not Ok then
    DropPacket;
end;

{ The fields of the next payload of the packet in FBuf, and where its data
  lies. False: the packet makes no sense from here on. }
function TAsfReader.NextPayload(out AStream: Integer; out AKey: Boolean; out ANumber, AOffset: Cardinal;
  out AReplicated: Integer; out AObjSize: Cardinal; out ATime: Int64; out AData, ALen: Integer): Boolean;
var
  Repl, Len: Cardinal;
begin
  Result := False;
  AStream := 0;
  AKey := False;
  ANumber := 0;
  AOffset := 0;
  AReplicated := 0;
  AObjSize := 0;
  ATime := FSendTime;
  AData := 0;
  ALen := 0;
  Repl := 0;
  Len := 0;
  Dec(FPayloadsLeft);
  if FPos + 1 > FEnd then Exit;
  AStream := FBuf[FPos] and $7F;
  AKey := (FBuf[FPos] and $80) <> 0;
  Inc(FPos);
  if not (TakeVar(FProperty shr 4, ANumber) and TakeVar(FProperty shr 2, AOffset) and
    TakeVar(FProperty, Repl)) then
    Exit;
  if (FPos > FEnd) or (Repl > Cardinal(FEnd - FPos)) then Exit;
  AReplicated := Integer(Repl);
  if Repl = 1 then
  begin
    { several whole objects in one payload: the offset is their first time,
      the one byte the step from one to the next }
    ATime := AOffset;
    AOffset := 0;
    AObjSize := FBuf[FPos];        // the step, handed out in this field
    Inc(FPos);
  end
  else if Repl >= 8 then
  begin
    AObjSize := LE32(@FBuf[FPos]);
    ATime := LE32(@FBuf[FPos + 4]);
    Inc(FPos, Integer(Repl));
  end
  else if Repl <> 0 then
    Exit;
  if FLenType >= 0 then
  begin
    if (FLenType = 0) or not TakeVar(FLenType, Len) then Exit;
    if (FPos > FLimit) or (Len = 0) or (Len > Cardinal(FLimit - FPos)) then Exit;
  end
  else
  begin
    if FPos >= FEnd then Exit;
    Len := Cardinal(FEnd - FPos);
  end;
  AData := FPos;
  ALen := Integer(Len);
  Inc(FPos, ALen);
  Result := True;
end;

function TAsfReader.ReadObject(out AObj: TAsfObject): Boolean;
var
  Stream, Repl, Data, Len, L: Integer;
  Key: Boolean;
  Number, Offset, ObjSize: Cardinal;
  Time: Int64;

  procedure HandOut(AData: PByte; ASize: Integer; ATime: Int64; AKey: Boolean; APacket: Int64);
  begin
    AObj.Data := AData;
    AObj.Size := ASize;
    AObj.TimeMs := ATime - FPrerollMs;
    AObj.KeyFrame := AKey;
    AObj.AfterGap := FGap;
    AObj.Packet := APacket;
    FGap := False;
  end;

begin
  AObj := Default(TAsfObject);
  if FAudio.StreamNumber = 0 then
    Exit(False);
  repeat
    { the next of several whole objects in one payload }
    if FSubPos < FSubEnd then
    begin
      L := FBuf[FSubPos];
      Inc(FSubPos);
      if (L = 0) or (L > FSubEnd - FSubPos) then
      begin
        DropPacket;
        Continue;
      end;
      HandOut(@FBuf[FSubPos], L, FSubTime, FSubKey, FPacketIx);
      Inc(FSubPos, L);
      Inc(FSubTime, FSubDelta);
      Exit(True);
    end;
    if FPayloadsLeft <= 0 then
    begin
      if (FNextPacket > FReadLimit) or not LoadPacket(FNextPacket) then
        Exit(False);
      Inc(FNextPacket);
      Continue;
    end;
    if not NextPayload(Stream, Key, Number, Offset, Repl, ObjSize, Time, Data, Len) then
    begin
      DropPacket;
      Continue;
    end;
    if Stream <> FAudio.StreamNumber then
      Continue;
    if Repl = 1 then
    begin
      { an object cut off by this payload never ends }
      if FAssembling then
      begin
        FAssembling := False;
        FGap := True;
      end;
      FSubPos := Data;
      FSubEnd := Data + Len;
      FSubTime := Time;
      FSubDelta := ObjSize;
      FSubKey := Key;
      Continue;
    end;
    if Offset = 0 then
    begin
      if FAssembling then
        FGap := True;
      FAssembling := False;
      { a payload that does not say how large its object is, is one }
      if Repl = 0 then
        ObjSize := Cardinal(Len);
      if (ObjSize = 0) or (ObjSize > ASF_MAX_OBJECT) or (Cardinal(Len) > ObjSize) then
      begin
        FGap := True;
        Continue;
      end;
      { whole in this payload: handed out where it lies }
      if Cardinal(Len) = ObjSize then
      begin
        HandOut(@FBuf[Data], Len, Time, Key, FPacketIx);
        Exit(True);
      end;
      FAssembling := True;
      FObjSize := Integer(ObjSize);
      FObjHave := 0;
      FObjNumber := Number;
      FObjTime := Time;
      FObjKey := Key;
      FObjPacket := FPacketIx;
      if Length(FObj) < FObjSize then
        SetLength(FObj, FObjSize);
    end
    else if (not FAssembling) or (Number <> FObjNumber) or (Offset <> Cardinal(FObjHave)) or
      (Len > FObjSize - FObjHave) then
    begin
      { a piece that belongs to no object being put together: one that
        began in front of a seek's packet, or behind something lost }
      FAssembling := False;
      FGap := True;
      Continue;
    end;
    Move(FBuf[Data], FObj[FObjHave], Len);
    Inc(FObjHave, Len);
    if FObjHave >= FObjSize then
    begin
      FAssembling := False;
      HandOut(@FObj[0], FObjSize, FObjTime, FObjKey, FObjPacket);
      Exit(True);
    end;
  until False;
end;

{ The first packet from AIndex on, in front of ABefore, in which an object of
  the audio stream begins, and that object's time }
function TAsfReader.FirstStartFrom(AIndex, ABefore: Int64; out AFound, ATime: Int64): Boolean;
var
  Ix: Int64;
  Stream, Repl, Data, Len: Integer;
  Key: Boolean;
  Number, Offset, ObjSize: Cardinal;
  Time: Int64;
  Was, WasUpTo: Int64;
begin
  Result := False;
  AFound := -1;
  ATime := 0;
  Ix := AIndex;
  { a look ahead counts no packet as damaged }
  Was := FDamaged;
  WasUpTo := FDamagedUpTo;
  try
    while (Ix < ABefore) and (Ix < AIndex + START_REACH) do
    begin
      if not LoadPacket(Ix) then
        Exit;
      while FPayloadsLeft > 0 do
      begin
        if not NextPayload(Stream, Key, Number, Offset, Repl, ObjSize, Time, Data, Len) then
          Break;
        if (Stream = FAudio.StreamNumber) and (Offset = 0) then
        begin
          AFound := Ix;
          ATime := Time - FPrerollMs;
          Exit(True);
        end;
      end;
      Inc(Ix);
    end;
  finally
    FDamaged := Was;
    FDamagedUpTo := WasUpTo;
    ClearState;
  end;
end;

procedure TAsfReader.SeekPacket(AIndex: Int64);
begin
  ClearState;
  if AIndex < 0 then
    AIndex := 0;
  if AIndex > FPacketCount then
    AIndex := FPacketCount;
  FNextPacket := AIndex;
  FGap := False;
end;

procedure TAsfReader.SeekTime(ATimeMs: Int64);
var
  Lo, Hi, Mid, Found, Time: Int64;
begin
  ClearState;
  Lo := 0;
  Hi := FPacketCount;
  { the answer lies at or behind Lo and in front of Hi }
  while Hi - Lo > 1 do
  begin
    Mid := Lo + (Hi - Lo) div 2;
    if FirstStartFrom(Mid, Hi, Found, Time) and (Time <= ATimeMs) then
      Lo := Found
    else
      Hi := Mid;
  end;
  FNextPacket := Lo;
  { the pieces of an object that began in front of this packet are passed
    over; the first object handed out is whole and says AfterGap for them }
  FGap := False;
end;

end.
