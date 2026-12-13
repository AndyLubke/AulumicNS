unit ALDecVorbis;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALDecVorbis
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Vorbis I decoder: one packet per call, in double precision.

  A Vorbis stream begins with three header packets. The first says sample
  rate, channels and the two block sizes; the second holds the tags (not read
  here); the third is the setup: the code books, the floors, the residues,
  the mappings and the modes every sound packet refers to.

  A sound packet names its mode, which gives the block size (short or long)
  and the mapping. Per channel a floor follows - the rough shape of the
  spectrum as a row of points joined by lines -, then the residue: the fine
  structure, as vectors looked up in code books. Channels may be coupled
  (stored as magnitude and angle). Floor times residue is the spectrum; the
  inverse transform makes 'block size' samples of it, and each block overlaps
  the one before by a window. So a packet hands out the samples from the
  middle of the block before to the middle of its own, and the first packet
  after a start or a seek hands out none.

  Only floors of type 1 are decoded. Type 0 was used by encoders before the
  first release of Vorbis; a file with it is refused by name.

  What a damaged packet does: the format itself says that a packet which ends
  early is decoded as far as it goes (a floor cut off means silence for that
  channel, a residue cut off keeps what was read). A packet that is no sound
  packet or names a mode that is not there is refused (Decode returns False).
  Every index taken from the stream is compared with what the setup has
  before it is used, and every buffer has a guard value behind it
  (CheckGuards).

  Written after the Vorbis I specification of the Xiph.Org Foundation; the
  reference decoders libvorbis and stb_vorbis were read for the cases the
  text leaves open.
  =============================================================================}

interface

uses
  Classes, SysUtils;

const
  VORBIS_MAX_CHANNELS = 8;
  VORBIS_MAX_BLOCK = 8192;

type
  EVorbisError = class(Exception);
  { a valid stream of a kind that is not decoded }
  EVorbisRefused = class(EVorbisError);

  TVorbisNode = array[0..1] of Integer;

  TVorbisBook = record
    Dims, Entries, Used: Integer;
    Lens: array of Byte;            // 0: the entry is not used
    { the code tree: a child is a node (>= 0), nothing (-1) or an entry
      (-2 - entry) }
    Nodes: array of TVorbisNode;
    NodeCount: Integer;
    Fast: array of Integer;         // what the next FAST_BITS bits lead to
    HasValues: Boolean;
    Values: array of Double;        // Dims values per entry
  end;

  TVorbisFloor = record
    Partitions: Integer;
    PartClass: array[0..31] of Integer;
    ClassDims, ClassSubBits, ClassMaster: array[0..15] of Integer;
    SubBooks: array[0..15, 0..7] of Integer;
    Mult, Values: Integer;
    X: array[0..255] of Integer;
    Sorted, Low, High: array[0..255] of Integer;
  end;

  TVorbisResidue = record
    Kind: Integer;
    First, Stop: Int64;
    PartSize, Classes, ClassBook: Integer;
    Books: array[0..63, 0..7] of Integer;
  end;

  TVorbisMapping = record
    Submaps, Steps: Integer;
    Mag, Ang: array[0..255] of Integer;
    Mux: array[0..VORBIS_MAX_CHANNELS - 1] of Integer;
    SubFloor, SubResidue: array[0..15] of Integer;
  end;

  TVorbisChanFlags = array[0..VORBIS_MAX_CHANNELS - 1] of Boolean;
  TVorbisChanList = array[0..VORBIS_MAX_CHANNELS - 1] of Integer;

  TVorbisMode = record
    Long: Boolean;
    Mapping: Integer;
  end;

  { TVorbisDecoder }

  TVorbisDecoder = class
  private
    FChannels, FRate, FNominal: Integer;
    FBlock: array[0..1] of Integer;
    FHaveId, FReady: Boolean;
    FBooks: array of TVorbisBook;
    FFloors: array of TVorbisFloor;
    FResidues: array of TVorbisResidue;
    FMappings: array of TVorbisMapping;
    FModes: array of TVorbisMode;
    FNodesInAll, FEntriesInAll, FValuesInAll: Int64;
    { the bits of the packet }
    FData: PByte;
    FSize, FBytePos, FBits: Integer;
    FAcc: QWord;
    FEop: Boolean;
    { per block size: the window's rising half and the transform's tables }
    FWin: array[0..1] of array of Double;
    FCos, FSin, FPreC, FPreS, FPostC, FPostS: array[0..1] of array of Double;
    FRev: array[0..1] of array of Integer;
    { working buffers; each has one element more than it needs, which holds
      the guard }
    FSpec: array[0..VORBIS_MAX_CHANNELS - 1] of array of Double;
    FPrev: array[0..VORBIS_MAX_CHANNELS - 1] of array of Double;
    FOut: array[0..VORBIS_MAX_CHANNELS - 1] of array of Double;
    FInter, FWork, FU: array of Double;
    FClass: array[0..VORBIS_MAX_CHANNELS - 1] of array of Integer;
    FY: array[0..VORBIS_MAX_CHANNELS - 1, 0..255] of Integer;
    FYUsed: array[0..VORBIS_MAX_CHANNELS - 1, 0..255] of Boolean;
    { what is kept of the block before, from its middle on: FPrevFlat samples
      that are final, then those under the falling half of its window }
    FPrevLen, FPrevFlat: Integer;
    procedure StartBits(AData: PByte; ASize: Integer);
    procedure Refill;
    function Bits(N: Integer): Cardinal;
    function BookEntry(const B: TVorbisBook): Integer;
    procedure Need(ACondition: Boolean; const AWhat: string);
    procedure ReadBook(var B: TVorbisBook);
    procedure BuildTree(var B: TVorbisBook);
    procedure ReadFloor(var F: TVorbisFloor);
    procedure ReadResidue(var R: TVorbisResidue);
    procedure ReadMapping(var M: TVorbisMapping);
    procedure MakeTables;
    procedure SetGuards;
    function DecodeFloor(const F: TVorbisFloor; ACh: Integer): Boolean;
    procedure RenderFloor(const F: TVorbisFloor; ACh, AHalf: Integer);
    procedure DecodeResidue(const R: TVorbisResidue; const AChans: array of Integer;
      const ASkip: array of Boolean; ACount, AHalf: Integer);
    function AddVectors(const B: TVorbisBook; var ATarget: array of Double;
      AOffset, ACount, AKind, ALimit: Integer): Boolean;
    procedure Transform(ACh, AWhich: Integer);
  public
    constructor Create;
    { The first header packet. Raises EVorbisError. }
    procedure ReadIdHeader(AData: PByte; ASize: Integer);
    { The third header packet. Raises EVorbisError; EVorbisRefused for a
      stream with a floor of type 0. }
    procedure ReadSetupHeader(AData: PByte; ASize: Integer);
    { The block size of a sound packet, without decoding it; 0 for a packet
      that Decode would refuse }
    function PacketBlock(AData: PByte; ASize: Integer): Integer;
    { Decodes a sound packet. ASamples: how many samples per channel it
      hands out (Samples). False: the packet was refused, nothing changed. }
    function Decode(AData: PByte; ASize: Integer; out ASamples: Integer): Boolean;
    { The samples of the last packet of one channel; full scale is 1.0 }
    function Samples(ACh: Integer): PDouble;
    { Forgets the block before: the next packet hands out no samples }
    procedure Reset;
    { Raises EAuGuard when something was written behind a buffer }
    procedure CheckGuards;
    property Channels: Integer read FChannels;
    property SampleRate: Integer read FRate;
    property NominalBitrate: Integer read FNominal;
    property Ready: Boolean read FReady;
    function BlockSize(ALong: Boolean): Integer;
  end;

{ The inverse transform as its definition says it, slow: for tests.
  AIn: ASize / 2 values, AOut: ASize values. }
procedure VorbisSlowTransform(const AIn: array of Double; ASize: Integer;
  var AOut: array of Double);
{ The decoder's own transform of one block, for tests }
procedure VorbisFastTransform(const AIn: array of Double; ASize: Integer;
  var AOut: array of Double);

implementation

uses
  Math, AuAudioTypes;

{$I ALDecVorbisTables.inc}

const
  FAST_BITS = 10;
  FAST_SIZE = 1 shl FAST_BITS;
  FAST_MASK = FAST_SIZE - 1;
  NO_CODE = -1;

  { limits for what a setup may ask for (real files stay far below) }
  MAX_ENTRIES_IN_ALL = 2 * 1024 * 1024;
  MAX_NODES_IN_ALL = 4 * 1024 * 1024;
  MAX_VALUES_IN_ALL = 8 * 1024 * 1024;

  ERR_ID = 'Not a Vorbis stream.';
  ERR_SETUP = 'The setup of this Vorbis stream is damaged (%s).';
  ERR_FLOOR0 = 'This Ogg Vorbis file was made by an encoder from before the first release of Vorbis (floor type 0), which is not played.';
  ERR_CHANNELS = 'This Ogg Vorbis file has more than eight channels, which is not played.';

function ILog(V: Int64): Integer;
begin
  Result := 0;
  while V > 0 do
  begin
    Inc(Result);
    V := V shr 1;
  end;
end;

function UnpackFloat(X: Cardinal): Double;
var
  Mantissa: Double;
begin
  Mantissa := X and $1FFFFF;
  if (X and $80000000) <> 0 then
    Mantissa := -Mantissa;
  Result := LdExp(Mantissa, Integer((X and $7FE00000) shr 21) - 788);
end;

{ A to the power of N, or AMax + 1 when that is larger than AMax }
function PowerUpTo(A: Int64; N: Integer; AMax: Int64): Int64;
var
  I: Integer;
begin
  Result := 1;
  for I := 1 to N do
  begin
    if (A <> 0) and (Result > AMax div A) then
      Exit(AMax + 1);
    Result := Result * A;
    if Result > AMax then
      Exit(AMax + 1);
  end;
end;

{ The largest number whose ADims-th power is at most AEntries }
function Lookup1Values(AEntries, ADims: Integer): Integer;
begin
  if (AEntries <= 0) or (ADims <= 0) then
    Exit(0);
  Result := Trunc(Power(AEntries, 1.0 / ADims));
  if Result < 1 then
    Result := 1;
  while PowerUpTo(Result + 1, ADims, AEntries) <= AEntries do
    Inc(Result);
  while (Result > 1) and (PowerUpTo(Result, ADims, AEntries) > AEntries) do
    Dec(Result);
end;

{ TVorbisDecoder }

constructor TVorbisDecoder.Create;
begin
  inherited Create;
end;

function TVorbisDecoder.BlockSize(ALong: Boolean): Integer;
begin
  Result := FBlock[Ord(ALong)];
end;

procedure TVorbisDecoder.Need(ACondition: Boolean; const AWhat: string);
begin
  if not ACondition then
    raise EVorbisError.CreateFmt(ERR_SETUP, [AWhat]);
end;

{ --- the bits ---------------------------------------------------------------- }

procedure TVorbisDecoder.StartBits(AData: PByte; ASize: Integer);
begin
  FData := AData;
  FSize := ASize;
  if FSize < 0 then
    FSize := 0;
  FBytePos := 0;
  FBits := 0;
  FAcc := 0;
  FEop := False;
end;

procedure TVorbisDecoder.Refill;
begin
  while (FBits <= 56) and (FBytePos < FSize) do
  begin
    FAcc := FAcc or (QWord(FData[FBytePos]) shl FBits);
    Inc(FBytePos);
    Inc(FBits, 8);
  end;
end;

{ N bits (0 .. 32), the first one read is the lowest. Behind the end of the
  packet: 0, and FEop is set. }
function TVorbisDecoder.Bits(N: Integer): Cardinal;
begin
  if N <= 0 then
    Exit(0);
  if FBits < N then
  begin
    Refill;
    if FBits < N then
    begin
      FEop := True;
      FBits := 0;
      FAcc := 0;
      FBytePos := FSize;
      Exit(0);
    end;
  end;
  Result := Cardinal(FAcc and ((QWord(1) shl N) - 1));
  FAcc := FAcc shr N;
  Dec(FBits, N);
end;

{ The entry the next code word stands for; -1 at the end of the packet or
  for bits that are no code word (FEop is set) }
function TVorbisDecoder.BookEntry(const B: TVorbisBook): Integer;
var
  E, Node, L: Integer;
begin
  if FBits < FAST_BITS then
    Refill;
  E := B.Fast[Integer(FAcc and FAST_MASK)];
  if E >= 0 then
  begin
    L := E and 31;
    if L > FBits then
    begin
      FEop := True;
      Exit(-1);
    end;
    FAcc := FAcc shr L;
    Dec(FBits, L);
    Exit(E shr 5);
  end;
  if (E = NO_CODE) or (FBits < FAST_BITS) then
  begin
    FEop := True;
    Exit(-1);
  end;
  Node := -(E + 2);
  FAcc := FAcc shr FAST_BITS;
  Dec(FBits, FAST_BITS);
  repeat
    if FBits = 0 then
    begin
      Refill;
      if FBits = 0 then
      begin
        FEop := True;
        Exit(-1);
      end;
    end;
    E := B.Nodes[Node][Integer(FAcc and 1)];
    FAcc := FAcc shr 1;
    Dec(FBits);
    if E >= 0 then
      Node := E
    else if E = NO_CODE then
    begin
      FEop := True;
      Exit(-1);
    end
    else
      Exit(-(E + 2));
  until False;
end;

{ --- the headers ------------------------------------------------------------- }

procedure TVorbisDecoder.ReadIdHeader(AData: PByte; ASize: Integer);
var
  I, B0, B1: Integer;
begin
  FHaveId := False;
  FReady := False;
  if (ASize < 30) or (AData[0] <> 1) or (AData[1] <> Ord('v')) or
    (AData[2] <> Ord('o')) or (AData[3] <> Ord('r')) or (AData[4] <> Ord('b')) or
    (AData[5] <> Ord('i')) or (AData[6] <> Ord('s')) then
    raise EVorbisError.Create(ERR_ID);
  StartBits(AData + 7, ASize - 7);
  if Bits(32) <> 0 then
    raise EVorbisError.Create(ERR_ID);
  FChannels := Bits(8);
  FRate := Integer(Bits(32) and $7FFFFFFF);
  Bits(32);                                  // the highest bit rate
  I := Integer(Bits(32));
  if I > 0 then
    FNominal := I
  else
    FNominal := 0;
  Bits(32);                                  // the lowest bit rate
  B0 := Bits(4);
  B1 := Bits(4);
  if (Bits(1) <> 1) or FEop or (FChannels < 1) or (FRate < 1) or (B0 < 6) or
    (B1 > 13) or (B0 > B1) then
    raise EVorbisError.Create(ERR_ID);
  if FChannels > VORBIS_MAX_CHANNELS then
    raise EVorbisRefused.Create(ERR_CHANNELS);
  FBlock[0] := 1 shl B0;
  FBlock[1] := 1 shl B1;
  FHaveId := True;
end;

{ Gives every used entry its code word - the lowest one of its length that
  is still free, in the order of the entries - and puts it into the tree }
procedure TVorbisDecoder.BuildTree(var B: TVorbisBook);
var
  Avail: array[0..32] of QWord;

  function NewNode: Integer;
  begin
    if B.NodeCount >= Length(B.Nodes) then
    begin
      Inc(FNodesInAll, Length(B.Nodes));
      Need(FNodesInAll <= MAX_NODES_IN_ALL, 'code books too large');
      SetLength(B.Nodes, Length(B.Nodes) * 2);
    end;
    Result := B.NodeCount;
    B.Nodes[Result][0] := NO_CODE;
    B.Nodes[Result][1] := NO_CODE;
    Inc(B.NodeCount);
  end;

  procedure Put(AEntry: Integer; ACode: QWord; ALen: Integer);
  var
    Node, Bit, Side, Next: Integer;
  begin
    Node := 0;
    for Bit := 0 to ALen - 1 do
    begin
      Side := Integer((ACode shr (31 - Bit)) and 1);
      if Bit = ALen - 1 then
      begin
        Need(B.Nodes[Node][Side] = NO_CODE, 'code words overlap');
        B.Nodes[Node][Side] := -2 - AEntry;
      end
      else
      begin
        Next := B.Nodes[Node][Side];
        Need(Next >= NO_CODE, 'code words overlap');
        if Next = NO_CODE then
        begin
          Next := NewNode;
          B.Nodes[Node][Side] := Next;
        end;
        Node := Next;
      end;
    end;
  end;

var
  I, K, Y, Z, P, Depth, Node, E, Only: Integer;
  Res: QWord;
begin
  SetLength(B.Nodes, 64);
  B.NodeCount := 0;
  NewNode;
  for I := 0 to High(Avail) do
    Avail[I] := 0;
  K := 0;
  while (K < B.Entries) and (B.Lens[K] = 0) do
    Inc(K);
  Only := K;
  if K < B.Entries then
  begin
    Put(K, 0, B.Lens[K]);
    for I := 1 to B.Lens[K] do
      Avail[I] := QWord(1) shl (32 - I);
    for I := K + 1 to B.Entries - 1 do
    begin
      Z := B.Lens[I];
      if Z = 0 then
        Continue;
      while (Z > 0) and (Avail[Z] = 0) do
        Dec(Z);
      Need(Z > 0, 'a code book has too many code words');
      Res := Avail[Z];
      Avail[Z] := 0;
      Put(I, Res, B.Lens[I]);
      for Y := B.Lens[I] downto Z + 1 do
        Avail[Y] := Res + (QWord(1) shl (32 - Y));
    end;
  end;
  { a book with a single entry of one bit: both bits mean that entry }
  if (B.Used = 1) and (B.Lens[Only] = 1) then
    B.Nodes[0][1] := B.Nodes[0][0];

  SetLength(B.Fast, FAST_SIZE);
  for P := 0 to FAST_SIZE - 1 do
  begin
    Node := 0;
    Depth := 0;
    repeat
      E := B.Nodes[Node][(P shr Depth) and 1];
      Inc(Depth);
      if E = NO_CODE then
      begin
        B.Fast[P] := NO_CODE;
        Break;
      end;
      if E < NO_CODE then
      begin
        B.Fast[P] := ((-2 - E) shl 5) or Depth;
        Break;
      end;
      Node := E;
      if Depth = FAST_BITS then
      begin
        B.Fast[P] := -2 - Node;
        Break;
      end;
    until False;
  end;
end;

procedure TVorbisDecoder.ReadBook(var B: TVorbisBook);
var
  I, J, Len, Count, Kind, ValueBits, LookupCount: Integer;
  Sparse, Sequence: Boolean;
  Lowest, Delta, Last, V: Double;
  Mult: array of Cardinal;
  Divisor, Total: Int64;
begin
  Mult := nil;
  Need(Bits(24) = $564342, 'no code book where one should be');
  B.Dims := Bits(16);
  B.Entries := Bits(24);
  Need(not FEop, 'cut off');
  Inc(FEntriesInAll, B.Entries);
  Need(FEntriesInAll <= MAX_ENTRIES_IN_ALL, 'code books too large');
  SetLength(B.Lens, B.Entries);
  B.Used := 0;
  if Bits(1) = 0 then
  begin
    Sparse := Bits(1) = 1;
    for I := 0 to B.Entries - 1 do
    begin
      if Sparse and (Bits(1) = 0) then
        B.Lens[I] := 0
      else
      begin
        B.Lens[I] := Bits(5) + 1;
        Inc(B.Used);
      end;
      Need(not FEop, 'cut off');
    end;
  end
  else
  begin
    I := 0;
    Len := Bits(5) + 1;
    while I < B.Entries do
    begin
      Count := Bits(ILog(B.Entries - I));
      Need((not FEop) and (Count <= B.Entries - I) and (Len <= 32),
        'a code book counts wrongly');
      for J := I to I + Count - 1 do
        B.Lens[J] := Len;
      Inc(I, Count);
      Inc(Len);
    end;
    B.Used := B.Entries;
  end;
  BuildTree(B);

  Kind := Bits(4);
  Need((not FEop) and (Kind <= 2), 'a code book of an unknown kind');
  B.HasValues := Kind > 0;
  if not B.HasValues then
    Exit;
  Need(B.Dims > 0, 'a code book without dimensions');
  Lowest := UnpackFloat(Bits(32));
  Delta := UnpackFloat(Bits(32));
  ValueBits := Bits(4) + 1;
  Sequence := Bits(1) = 1;
  Total := Int64(B.Entries) * B.Dims;
  Inc(FValuesInAll, Total);
  Need(FValuesInAll <= MAX_VALUES_IN_ALL, 'code books too large');
  if Kind = 1 then
    LookupCount := Lookup1Values(B.Entries, B.Dims)
  else
    LookupCount := Integer(Total);
  SetLength(Mult, LookupCount);
  for I := 0 to LookupCount - 1 do
    Mult[I] := Bits(ValueBits);
  Need(not FEop, 'cut off');

  SetLength(B.Values, Total);
  for I := 0 to B.Entries - 1 do
  begin
    if B.Lens[I] = 0 then
      Continue;
    Last := 0;
    Divisor := 1;
    for J := 0 to B.Dims - 1 do
    begin
      if Kind = 1 then
      begin
        if Divisor > I then
          V := Mult[0]
        else
          V := Mult[(I div Divisor) mod LookupCount];
        if Divisor <= I then
          Divisor := Divisor * LookupCount;
      end
      else
        V := Mult[I * B.Dims + J];
      V := V * Delta + Lowest + Last;
      if Sequence then
        Last := V;
      B.Values[I * B.Dims + J] := V;
    end;
  end;
end;

procedure TVorbisDecoder.ReadFloor(var F: TVorbisFloor);
var
  I, J, K, C, MaxClass, RangeBits: Integer;
begin
  F.Partitions := Bits(5);
  MaxClass := -1;
  for I := 0 to F.Partitions - 1 do
  begin
    F.PartClass[I] := Bits(4);
    if F.PartClass[I] > MaxClass then
      MaxClass := F.PartClass[I];
  end;
  for C := 0 to MaxClass do
  begin
    F.ClassDims[C] := Bits(3) + 1;
    F.ClassSubBits[C] := Bits(2);
    F.ClassMaster[C] := 0;
    if F.ClassSubBits[C] > 0 then
    begin
      F.ClassMaster[C] := Bits(8);
      Need(F.ClassMaster[C] < Length(FBooks), 'a floor names a code book that is not there');
    end;
    for J := 0 to (1 shl F.ClassSubBits[C]) - 1 do
    begin
      F.SubBooks[C][J] := Integer(Bits(8)) - 1;
      Need(F.SubBooks[C][J] < Length(FBooks), 'a floor names a code book that is not there');
    end;
  end;
  F.Mult := Bits(2) + 1;
  RangeBits := Bits(4);
  F.X[0] := 0;
  F.X[1] := 1 shl RangeBits;
  F.Values := 2;
  for I := 0 to F.Partitions - 1 do
    for J := 1 to F.ClassDims[F.PartClass[I]] do
    begin
      Need(F.Values <= High(F.X), 'a floor with too many points');
      F.X[F.Values] := Bits(RangeBits);
      Inc(F.Values);
    end;
  Need(not FEop, 'cut off');

  { the points in rising order }
  for I := 0 to F.Values - 1 do
    F.Sorted[I] := I;
  for I := 1 to F.Values - 1 do
  begin
    K := F.Sorted[I];
    J := I - 1;
    while (J >= 0) and (F.X[F.Sorted[J]] > F.X[K]) do
    begin
      F.Sorted[J + 1] := F.Sorted[J];
      Dec(J);
    end;
    F.Sorted[J + 1] := K;
  end;
  for I := 1 to F.Values - 1 do
    Need(F.X[F.Sorted[I]] <> F.X[F.Sorted[I - 1]], 'a floor with two points at one place');
  { for each point the nearest earlier points below and above it }
  for I := 2 to F.Values - 1 do
  begin
    F.Low[I] := 0;
    F.High[I] := 1;
    for J := 0 to I - 1 do
    begin
      if (F.X[J] < F.X[I]) and (F.X[J] > F.X[F.Low[I]]) then
        F.Low[I] := J;
      if (F.X[J] > F.X[I]) and (F.X[J] < F.X[F.High[I]]) then
        F.High[I] := J;
    end;
  end;
end;

procedure TVorbisDecoder.ReadResidue(var R: TVorbisResidue);
var
  I, J, Low, High: Integer;
  Cascade: array[0..63] of Integer;
begin
  for I := 0 to 63 do
    Cascade[I] := 0;
  R.First := Bits(24);
  R.Stop := Bits(24);
  R.PartSize := Integer(Bits(24)) + 1;
  R.Classes := Bits(6) + 1;
  R.ClassBook := Bits(8);
  Need((not FEop) and (R.ClassBook < Length(FBooks)), 'a residue names a code book that is not there');
  Need(FBooks[R.ClassBook].Dims > 0, 'a residue with an empty class book');
  for I := 0 to R.Classes - 1 do
  begin
    Low := Bits(3);
    High := 0;
    if Bits(1) = 1 then
      High := Bits(5);
    Cascade[I] := High * 8 + Low;
  end;
  for I := 0 to R.Classes - 1 do
    for J := 0 to 7 do
      if (Cascade[I] and (1 shl J)) <> 0 then
      begin
        R.Books[I][J] := Bits(8);
        Need((not FEop) and (R.Books[I][J] < Length(FBooks)), 'a residue names a code book that is not there');
        Need(FBooks[R.Books[I][J]].HasValues, 'a residue names a code book without values');
      end
      else
        R.Books[I][J] := -1;
  Need(not FEop, 'cut off');
end;

procedure TVorbisDecoder.ReadMapping(var M: TVorbisMapping);
var
  I, ChanBits: Integer;
begin
  Need(Bits(16) = 0, 'a mapping of an unknown kind');
  M.Submaps := 1;
  if Bits(1) = 1 then
    M.Submaps := Bits(4) + 1;
  M.Steps := 0;
  if Bits(1) = 1 then
  begin
    M.Steps := Bits(8) + 1;
    ChanBits := ILog(FChannels - 1);
    for I := 0 to M.Steps - 1 do
    begin
      M.Mag[I] := Bits(ChanBits);
      M.Ang[I] := Bits(ChanBits);
      Need((M.Mag[I] <> M.Ang[I]) and (M.Mag[I] < FChannels) and (M.Ang[I] < FChannels),
        'channels coupled wrongly');
    end;
  end;
  Need(Bits(2) = 0, 'a mapping with unknown bits');
  for I := 0 to FChannels - 1 do
    M.Mux[I] := 0;
  if M.Submaps > 1 then
    for I := 0 to FChannels - 1 do
    begin
      M.Mux[I] := Bits(4);
      Need(M.Mux[I] < M.Submaps, 'a channel in a part that is not there');
    end;
  for I := 0 to M.Submaps - 1 do
  begin
    Bits(8);
    M.SubFloor[I] := Bits(8);
    M.SubResidue[I] := Bits(8);
    Need((M.SubFloor[I] < Length(FFloors)) and (M.SubResidue[I] < Length(FResidues)),
      'a mapping names a floor or residue that is not there');
  end;
  Need(not FEop, 'cut off');
end;

procedure TVorbisDecoder.ReadSetupHeader(AData: PByte; ASize: Integer);
var
  I, Count, Kind: Integer;
begin
  FReady := False;
  if not FHaveId then
    raise EVorbisError.Create(ERR_ID);
  if (ASize < 8) or (AData[0] <> 5) or (AData[1] <> Ord('v')) or
    (AData[2] <> Ord('o')) or (AData[3] <> Ord('r')) or (AData[4] <> Ord('b')) or
    (AData[5] <> Ord('i')) or (AData[6] <> Ord('s')) then
    raise EVorbisError.CreateFmt(ERR_SETUP, ['no setup packet']);
  StartBits(AData + 7, ASize - 7);
  FNodesInAll := 0;
  FEntriesInAll := 0;
  FValuesInAll := 0;

  Count := Bits(8) + 1;
  SetLength(FBooks, 0);
  SetLength(FBooks, Count);
  for I := 0 to Count - 1 do
    ReadBook(FBooks[I]);

  { the place of the transforms in the time domain: nothing is defined }
  Count := Bits(6) + 1;
  for I := 0 to Count - 1 do
    Need(Bits(16) = 0, 'an unknown transform');

  Count := Bits(6) + 1;
  SetLength(FFloors, 0);
  SetLength(FFloors, Count);
  for I := 0 to Count - 1 do
  begin
    Kind := Bits(16);
    Need(not FEop, 'cut off');
    if Kind = 0 then
      raise EVorbisRefused.Create(ERR_FLOOR0);
    Need(Kind = 1, 'a floor of an unknown kind');
    ReadFloor(FFloors[I]);
  end;

  Count := Bits(6) + 1;
  SetLength(FResidues, 0);
  SetLength(FResidues, Count);
  for I := 0 to Count - 1 do
  begin
    FResidues[I].Kind := Bits(16);
    Need((not FEop) and (FResidues[I].Kind <= 2), 'a residue of an unknown kind');
    ReadResidue(FResidues[I]);
  end;

  Count := Bits(6) + 1;
  SetLength(FMappings, 0);
  SetLength(FMappings, Count);
  for I := 0 to Count - 1 do
    ReadMapping(FMappings[I]);

  Count := Bits(6) + 1;
  SetLength(FModes, 0);
  SetLength(FModes, Count);
  for I := 0 to Count - 1 do
  begin
    FModes[I].Long := Bits(1) = 1;
    Need((Bits(16) = 0) and (Bits(16) = 0), 'a mode of an unknown kind');
    FModes[I].Mapping := Bits(8);
    Need(FModes[I].Mapping < Length(FMappings), 'a mode names a mapping that is not there');
  end;
  Need((Bits(1) = 1) and not FEop, 'cut off');

  MakeTables;
  FReady := True;
  Reset;
end;

procedure TVorbisDecoder.MakeTables;
var
  W, I, N, M, Q, Bit, R, LogQ: Integer;
  A: Double;
begin
  for W := 0 to 1 do
  begin
    N := FBlock[W];
    M := N div 2;
    Q := N div 4;
    SetLength(FWin[W], M);
    for I := 0 to M - 1 do
    begin
      A := Sin((I + 0.5) / M * 0.5 * Pi);
      FWin[W][I] := Sin(0.5 * Pi * A * A);
    end;
    SetLength(FCos[W], Q div 2);
    SetLength(FSin[W], Q div 2);
    for I := 0 to Q div 2 - 1 do
    begin
      FCos[W][I] := Cos(2.0 * Pi * I / Q);
      FSin[W][I] := Sin(2.0 * Pi * I / Q);
    end;
    SetLength(FPreC[W], Q);
    SetLength(FPreS[W], Q);
    SetLength(FPostC[W], Q);
    SetLength(FPostS[W], Q);
    SetLength(FRev[W], Q);
    LogQ := ILog(Q) - 1;
    for I := 0 to Q - 1 do
    begin
      A := Pi * (4 * I + 1) / (4.0 * M);
      FPreC[W][I] := Cos(A);
      FPreS[W][I] := Sin(A);
      A := Pi * I / M;
      FPostC[W][I] := Cos(A);
      FPostS[W][I] := Sin(A);
      R := 0;
      for Bit := 0 to LogQ - 1 do
        if (I and (1 shl Bit)) <> 0 then
          R := R or (1 shl (LogQ - 1 - Bit));
      FRev[W][I] := R;
    end;
  end;

  N := FBlock[1];
  for I := 0 to VORBIS_MAX_CHANNELS - 1 do
  begin
    SetLength(FSpec[I], 0);
    SetLength(FPrev[I], 0);
    SetLength(FOut[I], 0);
    SetLength(FClass[I], 0);
  end;
  for I := 0 to FChannels - 1 do
  begin
    SetLength(FSpec[I], N + 1);
    SetLength(FPrev[I], N div 2 + 1);
    SetLength(FOut[I], N + 1);
  end;
  SetLength(FInter, 0);
  SetLength(FInter, N div 2 * FChannels + 1);
  SetLength(FWork, 0);
  SetLength(FWork, N div 2 + 1);
  SetLength(FU, 0);
  SetLength(FU, N div 2 + 1);
  SetGuards;
end;

procedure TVorbisDecoder.SetGuards;
var
  I: Integer;
begin
  for I := 0 to FChannels - 1 do
  begin
    PQWord(@FSpec[I][High(FSpec[I])])^ := AU_GUARD;
    PQWord(@FPrev[I][High(FPrev[I])])^ := AU_GUARD;
    PQWord(@FOut[I][High(FOut[I])])^ := AU_GUARD;
  end;
  PQWord(@FInter[High(FInter)])^ := AU_GUARD;
  PQWord(@FWork[High(FWork)])^ := AU_GUARD;
  PQWord(@FU[High(FU)])^ := AU_GUARD;
end;

procedure TVorbisDecoder.CheckGuards;
var
  I, Which: Integer;
begin
  if not FReady then
    Exit;
  Which := -1;
  for I := 0 to FChannels - 1 do
  begin
    if PQWord(@FSpec[I][High(FSpec[I])])^ <> AU_GUARD then
      Which := I;
    if PQWord(@FPrev[I][High(FPrev[I])])^ <> AU_GUARD then
      Which := 10 + I;
    if PQWord(@FOut[I][High(FOut[I])])^ <> AU_GUARD then
      Which := 30 + I;
  end;
  if PQWord(@FInter[High(FInter)])^ <> AU_GUARD then
    Which := 20;
  if PQWord(@FWork[High(FWork)])^ <> AU_GUARD then
    Which := 21;
  if PQWord(@FU[High(FU)])^ <> AU_GUARD then
    Which := 22;
  if Which >= 0 then
  begin
    SetGuards;
    raise EAuGuard.CreateFmt('Vorbis decoder: buffer %d was overrun', [Which]);
  end;
end;

procedure TVorbisDecoder.Reset;
begin
  FPrevLen := 0;
  FPrevFlat := 0;
end;

{ --- a sound packet ---------------------------------------------------------- }

function TVorbisDecoder.PacketBlock(AData: PByte; ASize: Integer): Integer;
var
  Mode: Integer;
begin
  Result := 0;
  if not FReady then
    Exit;
  StartBits(AData, ASize);
  if Bits(1) <> 0 then
    Exit;
  Mode := Bits(ILog(Length(FModes) - 1));
  if FEop or (Mode >= Length(FModes)) then
    Exit;
  if FModes[Mode].Long then
  begin
    Bits(2);
    if FEop then
      Exit;
  end;
  Result := FBlock[Ord(FModes[Mode].Long)];
end;

{ Reads the points of a channel's floor into FY. False: the channel has no
  floor in this packet (it is silent), or the packet ended. }
function TVorbisDecoder.DecodeFloor(const F: TVorbisFloor; ACh: Integer): Boolean;
const
  RANGES: array[1..4] of Integer = (256, 128, 86, 64);
var
  Range, I, J, K, C, CDim, CBits, CVal, Book, Offset, V: Integer;
  Lo, Hi, Val, HighRoom, LowRoom, Room: Integer;
  Predicted, Dy, Adx, Off: Int64;
begin
  Result := False;
  if Bits(1) = 0 then
    Exit;
  Range := RANGES[F.Mult];
  FY[ACh][0] := Bits(ILog(Range - 1));
  FY[ACh][1] := Bits(ILog(Range - 1));
  Offset := 2;
  for I := 0 to F.Partitions - 1 do
  begin
    C := F.PartClass[I];
    CDim := F.ClassDims[C];
    CBits := F.ClassSubBits[C];
    CVal := 0;
    if CBits > 0 then
    begin
      CVal := BookEntry(FBooks[F.ClassMaster[C]]);
      if CVal < 0 then
        Exit;
    end;
    for K := 0 to CDim - 1 do
    begin
      Book := F.SubBooks[C][CVal and ((1 shl CBits) - 1)];
      CVal := CVal shr CBits;
      V := 0;
      if Book >= 0 then
      begin
        V := BookEntry(FBooks[Book]);
        if V < 0 then
          Exit;
      end;
      FY[ACh][Offset] := V;
      Inc(Offset);
    end;
  end;
  if FEop then
    Exit;

  { each point is stored as its distance from the line between its two
    neighbours; a point at distance 0 is left out of the curve }
  FYUsed[ACh][0] := True;
  FYUsed[ACh][1] := True;
  for J := 2 to F.Values - 1 do
  begin
    Lo := F.Low[J];
    Hi := F.High[J];
    Dy := Int64(FY[ACh][Hi]) - FY[ACh][Lo];
    Adx := F.X[Hi] - F.X[Lo];
    Off := Abs(Dy) * (F.X[J] - F.X[Lo]) div Adx;
    if Dy < 0 then
      Predicted := FY[ACh][Lo] - Off
    else
      Predicted := FY[ACh][Lo] + Off;
    Val := FY[ACh][J];
    HighRoom := Range - Integer(Predicted);
    LowRoom := Integer(Predicted);
    if HighRoom < LowRoom then
      Room := HighRoom * 2
    else
      Room := LowRoom * 2;
    if Val <> 0 then
    begin
      FYUsed[ACh][Lo] := True;
      FYUsed[ACh][Hi] := True;
      FYUsed[ACh][J] := True;
      if Val >= Room then
      begin
        if HighRoom > LowRoom then
          Val := Val - LowRoom
        else
          Val := -1 - (Val - HighRoom);
      end
      else if (Val and 1) <> 0 then
        Val := -((Val + 1) shr 1)
      else
        Val := Val shr 1;
      FY[ACh][J] := Integer((Val + Predicted) and $7FFF);
    end
    else
    begin
      FYUsed[ACh][J] := False;
      FY[ACh][J] := Integer(Predicted and $7FFF);
    end;
  end;
  Result := True;
end;

{ Multiplies the spectrum of a channel by its floor: lines from point to
  point, each step of the line a value of the table }
procedure TVorbisDecoder.RenderFloor(const F: TVorbisFloor; ACh, AHalf: Integer);
var
  Q, J, X, Lx, Ly, Hx, Hy, X1, Y, Dy, Adx, Ady, Base, Sy, Err: Integer;
  V: Double;
begin
  Lx := 0;
  Ly := EnsureRange(FY[ACh][0] * F.Mult, 0, 255);
  for Q := 1 to F.Values - 1 do
  begin
    J := F.Sorted[Q];
    if not FYUsed[ACh][J] then
      Continue;
    Hy := EnsureRange(FY[ACh][J] * F.Mult, 0, 255);
    Hx := F.X[J];
    if Lx <> Hx then
    begin
      Dy := Hy - Ly;
      Adx := Hx - Lx;
      Ady := Abs(Dy);
      Base := Dy div Adx;
      if Dy < 0 then
        Sy := Base - 1
      else
        Sy := Base + 1;
      Ady := Ady - Abs(Base) * Adx;
      X1 := Hx;
      if X1 > AHalf then
        X1 := AHalf;
      X := Lx;
      Y := Ly;
      Err := 0;
      if X < X1 then
      begin
        FSpec[ACh][X] := FSpec[ACh][X] * VORBIS_INVERSE_DB[Y];
        Inc(X);
        while X < X1 do
        begin
          Inc(Err, Ady);
          if Err >= Adx then
          begin
            Dec(Err, Adx);
            Inc(Y, Sy);
          end
          else
            Inc(Y, Base);
          FSpec[ACh][X] := FSpec[ACh][X] * VORBIS_INVERSE_DB[Y];
          Inc(X);
        end;
      end;
    end;
    Lx := Hx;
    Ly := Hy;
  end;
  if Lx < AHalf then
  begin
    V := VORBIS_INVERSE_DB[Ly];
    for J := Lx to AHalf - 1 do
      FSpec[ACh][J] := FSpec[ACh][J] * V;
  end;
end;

{ Adds the vectors of one partition to ATarget from AOffset on: ACount
  values, laid out as the residue's kind says. ALimit: the values ATarget
  has. False: the packet ended. }
function TVorbisDecoder.AddVectors(const B: TVorbisBook; var ATarget: array of Double;
  AOffset, ACount, AKind, ALimit: Integer): Boolean;
var
  E, I, J, Step, Base, N, P: Integer;
begin
  Result := False;
  if AKind = 0 then
  begin
    Step := ACount div B.Dims;
    for I := 0 to Step - 1 do
    begin
      E := BookEntry(B);
      if E < 0 then
        Exit;
      Base := E * B.Dims;
      for J := 0 to B.Dims - 1 do
      begin
        P := AOffset + I + J * Step;
        if P < ALimit then
          ATarget[P] := ATarget[P] + B.Values[Base + J];
      end;
    end;
  end
  else
  begin
    I := 0;
    while I < ACount do
    begin
      E := BookEntry(B);
      if E < 0 then
        Exit;
      Base := E * B.Dims;
      N := B.Dims;
      if N > ACount - I then
        N := ACount - I;
      if N > ALimit - (AOffset + I) then
        N := ALimit - (AOffset + I);
      for J := 0 to N - 1 do
        ATarget[AOffset + I + J] := ATarget[AOffset + I + J] + B.Values[Base + J];
      Inc(I, B.Dims);
    end;
  end;
  Result := True;
end;

{ The residue of the channels AChans (those of one part of the mapping).
  ASkip: the channel is silent and none coupled to it is not. The vectors
  are added to the spectra, which the caller has cleared. Kind 2 stores the
  channels as one vector, value by value in turn. }
procedure TVorbisDecoder.DecodeResidue(const R: TVorbisResidue;
  const AChans: array of Integer; const ASkip: array of Boolean; ACount, AHalf: Integer);
var
  Size, First, Stop, ToRead, Parts, ClassWords, Pass, Part, I, J, K, Temp, Cls, Book: Integer;
  Vectors: Integer;
  Any: Boolean;
  ClassBook: ^TVorbisBook;
begin
  if R.Kind = 2 then
  begin
    Any := False;
    for J := 0 to ACount - 1 do
      if not ASkip[J] then
        Any := True;
    if not Any then
      Exit;
    Size := AHalf * ACount;
    Vectors := 1;
    for I := 0 to Size - 1 do
      FInter[I] := 0;
  end
  else
  begin
    Size := AHalf;
    Vectors := ACount;
  end;
  First := Size;
  if R.First < Size then
    First := Integer(R.First);
  Stop := Size;
  if R.Stop < Size then
    Stop := Integer(R.Stop);
  ToRead := Stop - First;
  Parts := 0;
  if ToRead > 0 then
    Parts := ToRead div R.PartSize;
  ClassBook := @FBooks[R.ClassBook];
  ClassWords := ClassBook^.Dims;
  if Parts > 0 then
  begin
    for J := 0 to Vectors - 1 do
      if Length(FClass[J]) < Parts + ClassWords then
        SetLength(FClass[J], Parts + ClassWords);

    for Pass := 0 to 7 do
    begin
      Part := 0;
      while Part < Parts do
      begin
        if Pass = 0 then
          for J := 0 to Vectors - 1 do
            if (R.Kind = 2) or not ASkip[J] then
            begin
              Temp := BookEntry(ClassBook^);
              if Temp < 0 then
              begin
                Parts := 0;      // the packet ended: nothing more is read
                Break;
              end;
              for I := ClassWords - 1 downto 0 do
              begin
                FClass[J][Part + I] := Temp mod R.Classes;
                Temp := Temp div R.Classes;
              end;
            end;
        I := 0;
        while (I < ClassWords) and (Part < Parts) do
        begin
          for J := 0 to Vectors - 1 do
            if (R.Kind = 2) or not ASkip[J] then
            begin
              Cls := FClass[J][Part];
              Book := R.Books[Cls][Pass];
              if Book >= 0 then
              begin
                K := First + Part * R.PartSize;
                if R.Kind = 2 then
                  Any := AddVectors(FBooks[Book], FInter, K, R.PartSize, 1, Size)
                else
                  Any := AddVectors(FBooks[Book], FSpec[AChans[J]], K, R.PartSize, R.Kind, Size);
                if not Any then
                begin
                  Parts := 0;
                  Break;
                end;
              end;
            end;
          Inc(I);
          Inc(Part);
        end;
      end;
      if Parts = 0 then
        Break;
    end;
  end;

  if R.Kind = 2 then
    for J := 0 to ACount - 1 do
      if not ASkip[J] then
      begin
        K := AChans[J];
        for I := 0 to AHalf - 1 do
          FSpec[K][I] := FInter[I * ACount + J];
      end;
end;

{ The inverse transform of a channel's spectrum (half a block of values at
  the start of FSpec) into a block of samples at the same place.

  The sum the format defines is a transform of the fourth kind of half the
  block's size, read at shifted and mirrored places. That transform is one
  complex transform of a quarter of the block's size, with a turn of each
  value before and after it. }
procedure TVorbisDecoder.Transform(ACh, AWhich: Integer);
var
  N, M, Q, K, J, I, Len, Half, Step, A, B: Integer;
  Re, Im, Wr, Wi, Tr, Ti: Double;
begin
  N := FBlock[AWhich];
  M := N div 2;
  Q := N div 4;
  for K := 0 to Q - 1 do
  begin
    Re := FSpec[ACh][2 * K];
    Im := FSpec[ACh][M - 1 - 2 * K];
    Wr := FPreC[AWhich][K];
    Wi := FPreS[AWhich][K];
    J := FRev[AWhich][K];
    FWork[2 * J] := Re * Wr + Im * Wi;
    FWork[2 * J + 1] := Im * Wr - Re * Wi;
  end;

  Len := 2;
  while Len <= Q do
  begin
    Half := Len shr 1;
    Step := Q div Len;
    I := 0;
    while I < Q do
    begin
      for J := 0 to Half - 1 do
      begin
        Wr := FCos[AWhich][J * Step];
        Wi := -FSin[AWhich][J * Step];
        A := 2 * (I + J);
        B := A + 2 * Half;
        Tr := FWork[B] * Wr - FWork[B + 1] * Wi;
        Ti := FWork[B] * Wi + FWork[B + 1] * Wr;
        FWork[B] := FWork[A] - Tr;
        FWork[B + 1] := FWork[A + 1] - Ti;
        FWork[A] := FWork[A] + Tr;
        FWork[A + 1] := FWork[A + 1] + Ti;
      end;
      Inc(I, Len);
    end;
    Len := Len shl 1;
  end;

  for K := 0 to Q - 1 do
  begin
    Re := FWork[2 * K];
    Im := FWork[2 * K + 1];
    Wr := FPostC[AWhich][K];
    Wi := FPostS[AWhich][K];
    FU[2 * K] := Re * Wr + Im * Wi;
    FU[M - 1 - 2 * K] := Re * Wi - Im * Wr;
  end;

  for I := 0 to Q - 1 do
    FSpec[ACh][I] := FU[I + Q];
  for I := Q to M + Q - 1 do
    FSpec[ACh][I] := -FU[M + Q - 1 - I];
  for I := M + Q to N - 1 do
    FSpec[ACh][I] := -FU[I - M - Q];
end;

function TVorbisDecoder.Decode(AData: PByte; ASize: Integer; out ASamples: Integer): Boolean;
var
  ModeIndex, Which, N, Half, B0, I, J, K, Ch, Count, L, W: Integer;
  LeftStart, LeftEnd, RightStart, RightEnd: Integer;
  PrevLong, NextLong, HadPrev: Boolean;
  Map: ^TVorbisMapping;
  NoFloor, NoResidue, Skip: TVorbisChanFlags;
  Chans: TVorbisChanList;
  Mg, An, M2, A2: Double;
begin
  Result := False;
  ASamples := 0;
  if not FReady then
    Exit;
  NoFloor := Default(TVorbisChanFlags);
  NoResidue := Default(TVorbisChanFlags);
  Skip := Default(TVorbisChanFlags);
  Chans := Default(TVorbisChanList);
  StartBits(AData, ASize);
  if Bits(1) <> 0 then
    Exit;
  ModeIndex := Bits(ILog(Length(FModes) - 1));
  if FEop or (ModeIndex >= Length(FModes)) then
    Exit;
  Which := Ord(FModes[ModeIndex].Long);
  N := FBlock[Which];
  Half := N div 2;
  B0 := FBlock[0];
  PrevLong := False;
  NextLong := False;
  if Which = 1 then
  begin
    PrevLong := Bits(1) = 1;
    NextLong := Bits(1) = 1;
    if FEop then
      Exit;
  end;
  { a long block next to a short one has a short window on that side, in
    the middle of its half }
  if (Which = 1) and not PrevLong then
  begin
    LeftStart := (N - B0) div 4;
    LeftEnd := (N + B0) div 4;
  end
  else
  begin
    LeftStart := 0;
    LeftEnd := Half;
  end;
  if (Which = 1) and not NextLong then
  begin
    RightStart := (N * 3 - B0) div 4;
    RightEnd := (N * 3 + B0) div 4;
  end
  else
  begin
    RightStart := Half;
    RightEnd := N;
  end;

  Map := @FMappings[FModes[ModeIndex].Mapping];
  for Ch := 0 to FChannels - 1 do
  begin
    if FEop then
      NoFloor[Ch] := True
    else
      NoFloor[Ch] := not DecodeFloor(FFloors[Map^.SubFloor[Map^.Mux[Ch]]], Ch);
    NoResidue[Ch] := NoFloor[Ch];
  end;
  { a silent channel that is coupled to one with sound has a residue }
  for I := 0 to Map^.Steps - 1 do
    if not (NoResidue[Map^.Mag[I]] and NoResidue[Map^.Ang[I]]) then
    begin
      NoResidue[Map^.Mag[I]] := False;
      NoResidue[Map^.Ang[I]] := False;
    end;

  for Ch := 0 to FChannels - 1 do
    for I := 0 to Half - 1 do
      FSpec[Ch][I] := 0;
  for I := 0 to Map^.Submaps - 1 do
  begin
    Count := 0;
    for Ch := 0 to FChannels - 1 do
      if Map^.Mux[Ch] = I then
      begin
        Chans[Count] := Ch;
        Skip[Count] := NoResidue[Ch];
        Inc(Count);
      end;
    if (Count > 0) and not FEop then
      DecodeResidue(FResidues[Map^.SubResidue[I]], Chans, Skip, Count, Half);
  end;

  for I := Map^.Steps - 1 downto 0 do
  begin
    J := Map^.Mag[I];
    K := Map^.Ang[I];
    for L := 0 to Half - 1 do
    begin
      Mg := FSpec[J][L];
      An := FSpec[K][L];
      if Mg > 0 then
      begin
        if An > 0 then
        begin
          M2 := Mg;
          A2 := Mg - An;
        end
        else
        begin
          A2 := Mg;
          M2 := Mg + An;
        end;
      end
      else if An > 0 then
      begin
        M2 := Mg;
        A2 := Mg + An;
      end
      else
      begin
        A2 := Mg;
        M2 := Mg - An;
      end;
      FSpec[J][L] := M2;
      FSpec[K][L] := A2;
    end;
  end;

  for Ch := 0 to FChannels - 1 do
  begin
    if NoFloor[Ch] then
    begin
      for I := 0 to N - 1 do
        FSpec[Ch][I] := 0;
    end
    else
    begin
      RenderFloor(FFloors[Map^.SubFloor[Map^.Mux[Ch]]], Ch, Half);
      Transform(Ch, Which);
    end;
  end;

  { A packet hands out the samples from the middle of the block before to
    the middle of its own - the count the positions in the stream go by.
    First what the block before kept as final (a long block in front of a
    short one), then the two blocks under their windows - the falling half
    over the block before, the rising half over this one -, then what of
    this block lies between its window and its middle. }
  HadPrev := FPrevLen > 0;
  if HadPrev then
  begin
    L := FPrevLen - FPrevFlat;
    if L > LeftEnd - LeftStart then
      L := LeftEnd - LeftStart;
    W := Ord(L * 2 = FBlock[1]);
    if (W = 0) and (L * 2 <> FBlock[0]) then
      L := 0;
    Count := FPrevFlat + (Half - LeftStart);
    for Ch := 0 to FChannels - 1 do
    begin
      for J := 0 to FPrevFlat - 1 do
        FOut[Ch][J] := FPrev[Ch][J];
      for J := 0 to L - 1 do
        FOut[Ch][FPrevFlat + J] := FSpec[Ch][LeftStart + J] * FWin[W][J] +
          FPrev[Ch][FPrevFlat + J] * FWin[W][L - 1 - J];
      for J := L to Half - LeftStart - 1 do
        FOut[Ch][FPrevFlat + J] := FSpec[Ch][LeftStart + J];
    end;
    ASamples := Count;
  end;
  FPrevFlat := RightStart - Half;
  FPrevLen := RightEnd - Half;
  for Ch := 0 to FChannels - 1 do
    for J := 0 to FPrevLen - 1 do
      FPrev[Ch][J] := FSpec[Ch][Half + J];
  CheckGuards;
  Result := True;
end;
function TVorbisDecoder.Samples(ACh: Integer): PDouble;
begin
  Result := @FOut[ACh][0];
end;

{ --- for tests --------------------------------------------------------------- }

procedure VorbisSlowTransform(const AIn: array of Double; ASize: Integer;
  var AOut: array of Double);
var
  I, J, Half: Integer;
  Sum: Double;
begin
  Half := ASize div 2;
  for I := 0 to ASize - 1 do
  begin
    Sum := 0;
    for J := 0 to Half - 1 do
      Sum := Sum + AIn[J] * Cos(Pi / 2.0 / ASize * (2.0 * I + 1.0 + ASize / 2.0) * (2.0 * J + 1.0));
    AOut[I] := Sum;
  end;
end;

procedure VorbisFastTransform(const AIn: array of Double; ASize: Integer;
  var AOut: array of Double);
var
  D: TVorbisDecoder;
  I: Integer;
begin
  D := TVorbisDecoder.Create;
  try
    D.FChannels := 1;
    D.FBlock[0] := ASize;
    D.FBlock[1] := ASize;
    D.MakeTables;
    for I := 0 to ASize div 2 - 1 do
      D.FSpec[0][I] := AIn[I];
    D.Transform(0, 1);
    for I := 0 to ASize - 1 do
      AOut[I] := D.FSpec[0][I];
  finally
    D.Free;
  end;
end;

end.
