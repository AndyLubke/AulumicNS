unit ALReaderWAV;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaderWAV
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Used by ALReaders to read WAV files.
  The file name is UTF-8 (opened as it is, no conversion).

  A WAV header counts its sound in 32 bits, which ends at 4 GB. Larger files
  are read in both forms they come in: RF64 (the header says 'RF64' and a
  'ds64' chunk holds the sizes as 64-bit numbers), and files with an ordinary
  header whose size wrapped around (WavDataBytes works out the real size).
==============================================================================}

interface

uses
  SysUtils, Classes,
  AuAudioTypes,  // LongPath (paths of 260 characters and more)
  ALAudioTypes;  // TChannelRoles

type
  TWavReader = class
  private
    FFileStream: TStream;
    FDataStart: int64;
    FDataSize: int64;
    FBytesRead: int64;

    FSampleRate: cardinal;
    FChannels: word;
    FBitsPerSample: word;
    // Cached frame size in bytes for whole-frame read alignment
    FBlockAlign: integer;
    // Supports 32-bit IEEE Float WAVs (converted to 32-bit Int PCM)
    FIsFloat: boolean;
    // Which speakers the channels are for, as the extensible form of the
    // header says it (0: the header does not say)
    FChannelMask: cardinal;
  public
    constructor Create(const FileName: string);
    destructor Destroy; override;

    function ReadData(Buffer: Pointer; Count: integer): integer;
    function GetProgress: double;
    procedure Seek(Percent: double);
    // What each channel carries, from the channel mask of the header; nil
    // when the header has none or the mask does not name as many channels as
    // the file has
    function Roles: TChannelRoles;

    property SampleRate: cardinal read FSampleRate;
    property Channels: word read FChannels;
    property BitsPerSample: word read FBitsPerSample;
    property DataSize: int64 read FDataSize;
  end;

// How many bytes of sound the data chunk of a WAV file holds. AClaimed: the
// size in the chunk's header; ADataStart: where the sound begins; ADs64Data:
// the 64-bit size of an RF64 file (0: none). In a file of more than 4 GB
// with an ordinary header the size has wrapped around: the sound then
// reaches as many times 4 GB further as the file has room for (what lies
// behind it - tags - is shorter than that). Never beyond the end of the file.
function WavDataBytes(AClaimed: Cardinal; ADataStart, AFileSize, ADs64Data: Int64): Int64;

implementation

uses uAppStrings, Math;

const
  WAV_FORMAT_PCM        = $0001;
  WAV_FORMAT_IEEE_FLOAT = $0003;
  WAV_FORMAT_EXTENSIBLE = $FFFE;

function WavDataBytes(AClaimed: Cardinal; ADataStart, AFileSize, ADs64Data: Int64): Int64;
const
  FOUR_GB = Int64($100000000);
var
  Left: Int64;
begin
  Left := AFileSize - ADataStart;
  if Left < 0 then
    Left := 0;
  if (ADs64Data > 0) and (AClaimed = $FFFFFFFF) then
    Result := ADs64Data
  else if AFileSize > $FFFFFFFF then
  begin
    if (AClaimed = $FFFFFFFF) or (AClaimed = 0) then
      Result := Left
    else
    begin
      Result := AClaimed;
      while Result + FOUR_GB <= Left do
        Inc(Result, FOUR_GB);
    end;
  end
  else
    Result := AClaimed;
  if Result > Left then
    Result := Left;
end;

constructor TWavReader.Create(const FileName: string);
type
  TFourCC = array[0..3] of ansichar;
var
  ChunkID: TFourCC;
  ChunkSize: cardinal;
  RiffType: TFourCC;
  AudioFormat, SubFormatTag: word;
  FileSizeCached, SkipBytes, Ds64Data, Ds64Riff: int64;
  HasFmtChunk: boolean;
begin
  inherited Create;

  // Initialize local variables
  ChunkID      := Default(TFourCC);
  ChunkSize    := 0;
  RiffType     := Default(TFourCC);
  AudioFormat  := 0;
  SubFormatTag := 0;
  HasFmtChunk  := False;
  Ds64Data     := 0;
  Ds64Riff     := 0;

  if not AuFileExists(FileName) then
    raise Exception.Create(ERR_FILE_NOT_FOUND + ' ' + FileName);

  FFileStream    := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
  FileSizeCached := FFileStream.Size;
  FBytesRead     := 0;
  FBlockAlign    := 0;
  FIsFloat       := False;

  // 1. Mandatory Headers (ReadBuffer)
  FFileStream.ReadBuffer(ChunkID, 4);
  FFileStream.ReadBuffer(ChunkSize, 4);
  FFileStream.ReadBuffer(RiffType, 4);

  if ((ChunkID <> 'RIFF') and (ChunkID <> 'RF64')) or (RiffType <> 'WAVE') then
    raise Exception.Create(ERR_DECODE_NOTWAV);

  FSampleRate := 0;
  FDataSize   := 0;
  FDataStart  := 0;

  // Uses cached FileSizeCached instead of querying OS FileSeek per chunk
  while FFileStream.Position < FileSizeCached do
  begin
    // 2. Graceful Scanning (Standard Read)
    if FFileStream.Read(ChunkID, 4) < 4 then
      Break;
    if FFileStream.Read(ChunkSize, 4) < 4 then
      Break;

    if ChunkID = 'fmt ' then
    begin
      if ChunkSize < 16 then
        raise Exception.Create(ERR_DECODE_WAVINVALID);

      // 3. Mandatory Audio Parameters (ReadBuffer)
      FFileStream.ReadBuffer(AudioFormat, 2);
      FFileStream.ReadBuffer(FChannels, 2);
      FFileStream.ReadBuffer(FSampleRate, 4);
      FFileStream.Seek(6, soFromCurrent); // Skip ByteRate and BlockAlign
      FFileStream.ReadBuffer(FBitsPerSample, 2);

      // Strictly whitelist PCM ($0001) and IEEE_FLOAT ($0003)
      if AudioFormat = WAV_FORMAT_PCM then
      begin
        FIsFloat    := False;
        HasFmtChunk := True;
      end
      else if AudioFormat = WAV_FORMAT_IEEE_FLOAT then
      begin
        FIsFloat    := True;
        HasFmtChunk := True;
      end
      else if (AudioFormat = WAV_FORMAT_EXTENSIBLE) and (ChunkSize >= 40) then
      begin
        // Skip cbSize (2) and wValidBitsPerSample (2); dwChannelMask follows
        FFileStream.Seek(4, soFromCurrent);
        FFileStream.ReadBuffer(FChannelMask, 4);
        // Read first 2 bytes of SubFormat GUID (0x0001 = PCM, 0x0003 = IEEE Float)
        FFileStream.ReadBuffer(SubFormatTag, 2);
        if SubFormatTag = WAV_FORMAT_PCM then
        begin
          FIsFloat    := False;
          HasFmtChunk := True;
        end
        else if SubFormatTag = WAV_FORMAT_IEEE_FLOAT then
        begin
          FIsFloat    := True;
          HasFmtChunk := True;
        end
        else
          raise Exception.Create(ERR_DECODE_WAVINVALID);

        // Skip remaining 14 bytes of GUID plus any extra fmt bytes
        SkipBytes := Int64(ChunkSize) - 26;
        if (ChunkSize and 1) <> 0 then
          Inc(SkipBytes);
        if SkipBytes > 0 then
        begin
          if FFileStream.Position + SkipBytes > FileSizeCached then
            Break;
          FFileStream.Position := FFileStream.Position + SkipBytes;
        end;
        Continue;
      end
      else
        raise Exception.Create(ERR_DECODE_WAVINVALID);

      SkipBytes := Int64(ChunkSize) - 16;
      // RIFF word-alignment padding byte for odd-sized chunks
      if (ChunkSize and 1) <> 0 then
        Inc(SkipBytes);
      if SkipBytes > 0 then
      begin
        // The position as a 64-bit number: a size of 2 GB and more must
        // never become a step backwards. A chunk that reaches beyond the
        // file ends the chunks.
        if FFileStream.Position + SkipBytes > FileSizeCached then
          Break;
        FFileStream.Position := FFileStream.Position + SkipBytes;
      end;
    end
    else if ChunkID = 'data' then
    begin
      FDataStart := FFileStream.Position;
      // the size as it really is, and never beyond the end of the file
      FDataSize  := WavDataBytes(ChunkSize, FDataStart, FileSizeCached, Ds64Data);
      Break;
    end
    else
    begin
      // RF64: the sizes as 64-bit numbers, in front of everything else
      if (ChunkID = 'ds64') and (ChunkSize >= 16) and (FFileStream.Position + 16 <= FileSizeCached) then
      begin
        FFileStream.ReadBuffer(Ds64Riff, 8);
        FFileStream.ReadBuffer(Ds64Data, 8);
        if Ds64Data < 0 then
          Ds64Data := 0;
        FFileStream.Position := FFileStream.Position - 16;
      end;
      // Skip odd-chunk RIFF padding byte so subsequent 'data'
      // chunk headers are never misaligned by 1 byte!
      SkipBytes := ChunkSize;
      if (ChunkSize and 1) <> 0 then
        Inc(SkipBytes);
      if FFileStream.Position + SkipBytes > FileSizeCached then
        Break;
      FFileStream.Position := FFileStream.Position + SkipBytes;
    end;
  end;

  // Validate parsed format, channels, and bit depth
  if (not HasFmtChunk) or (FChannels < 1) or (FSampleRate = 0) then
    raise Exception.Create(ERR_DECODE_WAVINVALID);

  if FIsFloat then
  begin
    if FBitsPerSample <> 32 then
      raise Exception.Create(ERR_DECODE_WAVINVALID);
  end
  else if not (FBitsPerSample in [16, 24, 32]) then
    raise Exception.Create(ERR_DECODE_WAVINVALID);

  // Trim FDataSize to an exact multiple of FBlockAlign
  FBlockAlign := Integer(FChannels) * (Integer(FBitsPerSample) div 8);
  if (FBlockAlign <= 0) or (FDataSize < FBlockAlign) then
    raise Exception.Create(ERR_DECODE_WAVINVALID);

  FDataSize := FDataSize - (FDataSize mod FBlockAlign);
  if FDataSize <= 0 then
    raise Exception.Create(ERR_DECODE_WAVINVALID);

  FFileStream.Position := FDataStart;
end;

function TWavReader.Roles: TChannelRoles;
begin
  Result := RolesOfChannelMask(FChannelMask, FChannels);
end;

destructor TWavReader.Destroy;
begin
  if Assigned(FFileStream) then
    FFileStream.Free;
  inherited;
end;

function TWavReader.ReadData(Buffer: Pointer; Count: integer): integer;
var
  I, SampleCount, Remainder: integer;
  PFlt: PSingle;
  PInt: PInteger;
  ValDbl: double;
begin
  if (FBytesRead + Count) > FDataSize then
    Count := FDataSize - FBytesRead;

  // Round Count down to whole frames
  if FBlockAlign > 1 then
    Count := Count - (Count mod FBlockAlign);

  if Count <= 0 then
    Exit(0);

  Result := FFileStream.Read(Buffer^, Count);
  if Result <= 0 then
    Exit(0);

  // If a short read returned a partial frame, rewind the
  // trailing bytes so gapless buffer splices never lose frame alignment!
  if (FBlockAlign > 1) and ((Result mod FBlockAlign) <> 0) then
  begin
    Remainder := Result mod FBlockAlign;
    Dec(Result, Remainder);
    FFileStream.Seek(-Remainder, soFromCurrent);
    if Result <= 0 then
      Exit(0);
  end;

  Inc(FBytesRead, Result);

  // Convert 32-bit IEEE Float WAV samples (-1.0..+1.0) in-place
  // to 32-bit Signed Integer PCM so they play cleanly instead of digital noise!
  if FIsFloat and (FBitsPerSample = 32) then
  begin
    SampleCount := Result div 4;
    PFlt        := PSingle(Buffer);
    PInt        := PInteger(Buffer);
    for I := 0 to SampleCount - 1 do
    begin
      if IsNan(PFlt^) or IsInfinite(PFlt^) then
        ValDbl := 0.0
      else
        ValDbl := PFlt^ * 2147483647.0;

      if ValDbl > 2147483647.0 then
        PInt^ := 2147483647
      else if ValDbl < -2147483648.0 then
        PInt^ := -2147483648
      else
        PInt^ := Round(ValDbl);

      Inc(PFlt);
      Inc(PInt);
    end;
  end;
end;

procedure TWavReader.Seek(Percent: double);
var
  ClampedPercent: double;
  Target: int64;
begin
  ClampedPercent := EnsureRange(Percent, 0.0, 1.0);
  Target         := Round(ClampedPercent * FDataSize);

  // Align to sample boundary
  if FBlockAlign > 0 then
    Target := Target - (Target mod FBlockAlign);

  if Target > FDataSize then
    Target := FDataSize;
  if Target < 0 then
    Target := 0;

  FBytesRead           := Target;
  FFileStream.Position := FDataStart + Target;
end;

function TWavReader.GetProgress: double;
begin
  if FDataSize <= 0 then
    Result := 0.0
  else
    Result := double(FBytesRead) / double(FDataSize);

  if Result > 1.0 then
    Result := 1.0;
end;

end.
