unit ALReaderAPE;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaderAPE
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Used by ALReaders to read Monkey's Audio files (.ape): the frames from the
  file, decoded by ALDecApe.
  The samples come out as the engine takes them from every PCM reader:
  interleaved, little-endian, 16 or 24 bit signed (8 bit as 16).

  Played: file version 3.99 (what Monkey's Audio writes since 2004), 8, 16
  and 24 bit, one or two channels. Earlier versions, 32 bit, floating point
  and more channels are refused with their own messages.
  The file name is UTF-8.
==============================================================================}

interface

uses
  SysUtils, Classes, ALDecApe;

type
  { what the head of a Monkey's Audio file says }
  TApeInfo = record
    Version: Integer;          // 3990 = 3.99
    Level: Integer;            // APE_LEVEL_*
    Flags: Integer;
    SampleRate: Cardinal;
    Channels: Integer;
    Bits: Integer;
    BlocksPerFrame: Int64;     // samples per channel in a frame
    FinalBlocks: Int64;        // ... in the last frame
    Frames: Int64;
    TotalBlocks: Int64;
    DataEnd: Int64;            // where the last frame ends
    DataEndKnown: Boolean;     // ... as the head counts it (else: no later than there)
    Seek: array of Int64;      // where each frame begins
  end;

  EApeFormat = class(Exception);
  { ... a file that is no Monkey's Audio file, or a damaged one }
  EApeInvalid = class(EApeFormat);

  TApeReader = class
  private
    FFile: TStream;
    FInfo: TApeInfo;
    FDecoder: TApeDecoder;
    FBitsPerSample: Word;      // of the output
    FOutBytes: Integer;
    FFramesRead: Int64;
    FFrame: Int64;             // the frame to decode next
    FFrameBuf: array of Byte;  // a frame as the file has it
    FPcm: array of Byte;       // a decoded frame, as the decoder writes it
    FHave: Integer;            // decoded samples per channel waiting in FPcm
    FHavePos: Integer;         // the first of them not handed out yet
    FSkip: Integer;            // samples to drop after a seek
    FDamaged: Integer;         // frames given as silence so far
    FDamagedRun: Integer;      // of them, those in a row up to now
    function DecodeNext: Boolean;
    function GetSampleRate: Cardinal;
    function GetChannels: Word;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;

    function ReadData(Buffer: Pointer; Count: Integer): Integer;
    function GetProgress: Double;
    procedure Seek(Percent: Double);
    function DataSize: Int64;
    { frames that could not be decoded and were given as silence so far }
    property DamagedFrames: Integer read FDamaged;

    property SampleRate: Cardinal read GetSampleRate;
    property Channels: Word read GetChannels;
    property BitsPerSample: Word read FBitsPerSample;
    property Info: TApeInfo read FInfo;
  end;

{ The head of a Monkey's Audio file. Raises EApeFormat with the message for
  the user when the file is none, is damaged, or is of a kind that is not
  played. }
procedure ApeReadInfo(AStream: TStream; out AInfo: TApeInfo);

implementation

uses
  Math, uAppStrings,
  AuAudioTypes;  // AuOpenFile (paths of 260 characters and more)

const
  MAX_DAMAGED_RUN = 16;    // damaged frames in a row that are given as silence
  MAX_FRAME_BYTES = 128 * 1024 * 1024;
  MAX_BLOCKS_PER_FRAME = 10 * 1000 * 1000;
  MAX_FRAMES = 1 shl 22;        // far more than a file of weeks has
  SCAN_BYTES = 1024 * 1024;     // how far the start of the file is looked for
  DESCRIPTOR_BYTES = 52;
  HEADER_BYTES = 24;

  FLAG_FLOATING_POINT = 1 shl 12;

function LE16(const B: array of Byte; AAt: Integer): Integer;
begin
  Result := B[AAt] or (B[AAt + 1] shl 8);
end;

function LE32(const B: array of Byte; AAt: Integer): Cardinal;
begin
  Result := Cardinal(B[AAt]) or (Cardinal(B[AAt + 1]) shl 8) or (Cardinal(B[AAt + 2]) shl 16) or (Cardinal(B[AAt + 3]) shl 24);
end;

procedure ApeReadInfo(AStream: TStream; out AInfo: TApeInfo);
var
  Size, Junk, Pos, Add, V, DescBytes, HeadBytes, SeekBytes, HeadData, FrameData, Terminating, TableEnd: Int64;
  Head: array of Byte;
  D: array[0..DESCRIPTOR_BYTES - 1] of Byte;
  H: array[0..HEADER_BYTES - 1] of Byte;
  Table: array of Byte;
  N, I: Integer;
  Prev, Cur: Cardinal;
  Float, Short: Boolean;
begin
  AInfo := Default(TApeInfo);
  Size := AStream.Size;

  { the file begins with "MAC ", maybe behind an ID3v2 tag and its padding }
  Junk := 0;
  Head := nil;
  SetLength(Head, 10);
  AStream.Position := 0;
  if AStream.Read(Head[0], 10) < 10 then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  if (Head[0] = Ord('I')) and (Head[1] = Ord('D')) and (Head[2] = Ord('3')) then
  begin
    Junk := ((Head[6] and 127) shl 21) + ((Head[7] and 127) shl 14) + ((Head[8] and 127) shl 7) + (Head[9] and 127) + 10;
    if (Head[5] and 16) <> 0 then Inc(Junk, 10);
  end;
  if Junk >= Size then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  N := Integer(Min(Int64(SCAN_BYTES + 4), Size - Junk));
  SetLength(Head, N);
  AStream.Position := Junk;
  N := AStream.Read(Head[0], N);
  Pos := -1;
  Float := False;
  for I := 0 to N - 4 do
    if (Head[I] = Ord('M')) and (Head[I + 1] = Ord('A')) and (Head[I + 2] = Ord('C'))
      and ((Head[I + 3] = Ord(' ')) or (Head[I + 3] = Ord('F'))) then
    begin
      Pos := I;
      Float := Head[I + 3] = Ord('F');
      Break;
    end;
  if Pos < 0 then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  Inc(Junk, Pos);

  AStream.Position := Junk;
  if AStream.Read(D[0], 8) < 8 then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  AInfo.Version := LE16(D, 4);
  { the versions before 3.99 store their numbers another way (before 3.98
    their head too): they are not decoded }
  if AInfo.Version < 3990 then raise EApeFormat.Create(ERR_DECODE_APE_OLD);
  if (AInfo.Version > 3990) and (AInfo.Version <> 4110) then raise EApeFormat.Create(ERR_DECODE_APE_FORMAT);
  if AStream.Read(D[8], DESCRIPTOR_BYTES - 8) < DESCRIPTOR_BYTES - 8 then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  DescBytes := LE32(D, 8);
  HeadBytes := LE32(D, 12);
  SeekBytes := LE32(D, 16);
  HeadData := LE32(D, 20);
  FrameData := Int64(LE32(D, 24)) or (Int64(LE32(D, 28)) shl 32);
  Terminating := LE32(D, 32);
  { (every size is compared with what the file has left before it is added) }
  if (DescBytes < DESCRIPTOR_BYTES) or (DescBytes > Size - Junk) or (HeadBytes < HEADER_BYTES)
    or (HeadBytes > Size - Junk - DescBytes) or (SeekBytes > Size - Junk - DescBytes - HeadBytes)
    or (HeadData > Size - Junk - DescBytes - HeadBytes - SeekBytes) then
    raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);

  AStream.Position := Junk + DescBytes;
  if AStream.Read(H[0], HEADER_BYTES) < HEADER_BYTES then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  AInfo.Level := LE16(H, 0);
  AInfo.Flags := LE16(H, 2);
  AInfo.BlocksPerFrame := LE32(H, 4);
  AInfo.FinalBlocks := LE32(H, 8);
  AInfo.Frames := LE32(H, 12);
  AInfo.Bits := LE16(H, 16);
  AInfo.Channels := LE16(H, 18);
  AInfo.SampleRate := LE32(H, 20);

  if Float or ((AInfo.Flags and FLAG_FLOATING_POINT) <> 0) or (AInfo.Bits = 32) or (AInfo.Channels > 2) then
    raise EApeFormat.Create(ERR_DECODE_APE_FORMAT);
  if (AInfo.Channels < 1) or ((AInfo.Bits <> 8) and (AInfo.Bits <> 16) and (AInfo.Bits <> 24))
    or (AInfo.SampleRate = 0) or (AInfo.Frames = 0) or (AInfo.BlocksPerFrame <= 0)
    or (AInfo.BlocksPerFrame > MAX_BLOCKS_PER_FRAME) or (AInfo.FinalBlocks <= 0)
    or (AInfo.FinalBlocks > AInfo.BlocksPerFrame) then
    raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  case AInfo.Level of
    APE_LEVEL_FAST, APE_LEVEL_NORMAL, APE_LEVEL_HIGH, APE_LEVEL_EXTRA_HIGH, APE_LEVEL_INSANE: ;
  else
    raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  end;
  { every frame has its place in the table and at least a byte behind the
    table: asked before anything is set aside for the frames }
  TableEnd := Junk + DescBytes + HeadBytes + SeekBytes;
  if (AInfo.Frames > MAX_FRAMES) or (AInfo.Frames > SeekBytes div 4) or (AInfo.Frames > Size - TableEnd) then
    raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  AInfo.TotalBlocks := (AInfo.Frames - 1) * AInfo.BlocksPerFrame + AInfo.FinalBlocks;
  { a file that ends before the frames its head counts: a download that broke off }
  Short := (FrameData > 0) and (FrameData > Size - TableEnd - HeadData);

  { where each frame begins: 32-bit numbers that start again from zero in a
    file above 4 GB }
  Table := nil;
  SetLength(Table, AInfo.Frames * 4);
  AStream.Position := Junk + DescBytes + HeadBytes;
  if AStream.Read(Table[0], Length(Table)) < Length(Table) then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
  SetLength(AInfo.Seek, AInfo.Frames);
  Add := 0;
  Prev := 0;
  for I := 0 to AInfo.Frames - 1 do
  begin
    Cur := LE32(Table, I * 4);
    if Cur < Prev then Inc(Add, Int64($100000000));
    V := Add + Cur + Junk;
    if V < TableEnd then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
    if V >= Size then
    begin
      { in a whole file that is damage; a file cut short is the frames in
        front of this one, each of the full length }
      if (not Short) or (I = 0) then raise EApeInvalid.Create(ERR_DECODE_APE_INVALID);
      AInfo.Frames := I;
      SetLength(AInfo.Seek, I);
      AInfo.FinalBlocks := AInfo.BlocksPerFrame;
      AInfo.TotalBlocks := AInfo.Frames * AInfo.BlocksPerFrame;
      Break;
    end;
    AInfo.Seek[I] := V;
    Prev := Cur;
  end;

  { where the last frame ends: as the head counts it, else the end of the
    file without what followed the sound in the original file }
  AInfo.DataEnd := 0;
  if (FrameData > 0) and (not Short) then
    AInfo.DataEnd := TableEnd + HeadData + FrameData;
  AInfo.DataEndKnown := AInfo.DataEnd > AInfo.Seek[AInfo.Frames - 1];
  if not AInfo.DataEndKnown then
  begin
    AInfo.DataEnd := Size;
    if (not Short) and (Terminating < Size - AInfo.Seek[AInfo.Frames - 1]) then Dec(AInfo.DataEnd, Terminating);
  end;
end;

constructor TApeReader.Create(const FileName: string);
begin
  inherited Create;
  if not AuFileExists(FileName) then
    raise Exception.Create(ERR_FILE_NOT_FOUND + ' ' + FileName);
  FFile := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
  try
    ApeReadInfo(FFile, FInfo);
  except
    on E: EApeFormat do
      raise Exception.Create(E.Message);
  end;
  try
    FDecoder := TApeDecoder.Create(FInfo.Level, FInfo.Bits, FInfo.Channels);
  except
    on E: EApeError do
      raise Exception.Create(ERR_DECODE_APE_FORMAT);
  end;
  { 8 bit goes out as 16 }
  if FInfo.Bits = 24 then FOutBytes := 3 else FOutBytes := 2;
  FBitsPerSample := FOutBytes * 8;
  SetLength(FPcm, FInfo.BlocksPerFrame * FDecoder.BlockAlign);
end;

destructor TApeReader.Destroy;
begin
  FDecoder.Free;
  FFile.Free;
  inherited;
end;

function TApeReader.GetSampleRate: Cardinal;
begin
  Result := FInfo.SampleRate;
end;

function TApeReader.GetChannels: Word;
begin
  Result := FInfo.Channels;
end;

function TApeReader.DataSize: Int64;
begin
  Result := FInfo.TotalBlocks * FOutBytes * FInfo.Channels;
end;

// The next frame into FPcm. False at the end of the file, or when too many
// frames in a row could not be decoded (the track ends there).
function TApeReader.DecodeNext: Boolean;
var
  Start, Size, Count: Int64;
  Rem, Blocks, Got: Integer;
  Good: Boolean;
begin
  Result := False;
  FHave := 0;
  FHavePos := 0;
  if FFrame >= FInfo.Frames then Exit;
  if FFrame = FInfo.Frames - 1 then Blocks := FInfo.FinalBlocks else Blocks := FInfo.BlocksPerFrame;
  Start := FInfo.Seek[FFrame];
  if FFrame < FInfo.Frames - 1 then Size := FInfo.Seek[FFrame + 1] - Start else Size := FInfo.DataEnd - Start;
  Inc(FFrame);

  Good := (Size > 0) and (Size <= MAX_FRAME_BYTES);
  if Good then
  begin
    { the frame's numbers are 32-bit words counted from the first frame: the
      bytes from the border in front of it, and one word more }
    Rem := Integer((Start - FInfo.Seek[0]) and 3);
    Count := Size + Rem + 4;
    if Length(FFrameBuf) < Count + APE_FRAME_PADDING then SetLength(FFrameBuf, Count + APE_FRAME_PADDING);
    FFile.Position := Start - Rem;
    Got := FFile.Read(FFrameBuf[0], Count);
    if Got < 0 then Got := 0;
    FillChar(FFrameBuf[Got], Count + APE_FRAME_PADDING - Got, 0);
    Good := (Got >= Count - 4) and FDecoder.DecodeFrame(@FFrameBuf[0], Integer(Count), Rem, Blocks, @FPcm[0]);
  end;

  if Good then
    FDamagedRun := 0
  else
  begin
    { a damaged frame (a bad sector, a broken download) is silence of its
      length; the next frame plays as it is. Too many in a row end the
      track: a file whose frames all fail is not played as silence from end
      to end }
    Inc(FDamagedRun);
    if FDamagedRun > MAX_DAMAGED_RUN then
    begin
      FFrame := FInfo.Frames;      // the end: reading again gives nothing
      Exit;
    end;
    Inc(FDamaged);
    if FInfo.Bits = 8 then FillChar(FPcm[0], Blocks * FDecoder.BlockAlign, 128)
    else FillChar(FPcm[0], Blocks * FDecoder.BlockAlign, 0);
  end;
  FHave := Blocks;
  Result := True;
end;

function TApeReader.ReadData(Buffer: Pointer; Count: Integer): Integer;
var
  OutFrame, N, I: Integer;
  FramesWanted: Int64;
  POut, PIn: PByte;
  V: Integer;
begin
  Result := 0;
  OutFrame := FOutBytes * FInfo.Channels;
  if (Count <= 0) or (OutFrame <= 0) then Exit;
  FramesWanted := Count div OutFrame;
  if FFramesRead + FramesWanted > FInfo.TotalBlocks then FramesWanted := FInfo.TotalBlocks - FFramesRead;
  POut := PByte(Buffer);

  while FramesWanted > 0 do
  begin
    if FHavePos >= FHave then
      if not DecodeNext then Break;

    // after a seek: the samples of the frame before the target
    if FSkip > 0 then
    begin
      N := Min(FSkip, FHave - FHavePos);
      Inc(FHavePos, N);
      Dec(FSkip, N);
      Continue;
    end;

    N := Integer(Min(FramesWanted, Int64(FHave - FHavePos)));
    PIn := @FPcm[FHavePos * FDecoder.BlockAlign];
    if FInfo.Bits = 8 then
      { unsigned 8 bit as signed 16 }
      for I := 0 to N * FInfo.Channels - 1 do
      begin
        V := (Integer(PIn[I]) - 128) * 256;
        POut[I * 2] := Byte(V and $FF);
        POut[I * 2 + 1] := Byte((V shr 8) and $FF);
      end
    else
      Move(PIn^, POut^, N * OutFrame);
    Inc(POut, N * OutFrame);
    Inc(FHavePos, N);
    Inc(FFramesRead, N);
    Dec(FramesWanted, N);
    Inc(Result, N * OutFrame);
  end;
end;

procedure TApeReader.Seek(Percent: Double);
var
  Target: Int64;
begin
  Target := Round(EnsureRange(Percent, 0.0, 1.0) * FInfo.TotalBlocks);
  if Target > FInfo.TotalBlocks then Target := FInfo.TotalBlocks;
  if Target < 0 then Target := 0;
  // every frame stands for itself: start at the one that holds the target
  FFrame := Target div FInfo.BlocksPerFrame;
  FSkip := Integer(Target mod FInfo.BlocksPerFrame);
  FHave := 0;
  FHavePos := 0;
  FFramesRead := Target;
  FDamagedRun := 0;              // the damaged frames in front of the target are not on the way any more
end;

function TApeReader.GetProgress: Double;
begin
  if FInfo.TotalBlocks <= 0 then
    Result := 0.0
  else
    Result := Double(FFramesRead) / Double(FInfo.TotalBlocks);
  if Result > 1.0 then Result := 1.0;
end;

end.
