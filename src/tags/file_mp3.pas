{ ==============================================================================
  AulumicNS - file_mp3
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of an MP3 file for the tag library (AulumicTag, a fork of OvoTag
  (C) 2011 Marco Caselli): the ID3v2 tag at the start of the file, or the
  ID3v1 tag at its end when there is no other.

  Sample rate, channels, bit rate and length come from the first frames of
  the file (ALReaderMP3.Mp3ReadQuickInfo), so reading the tags of a library
  never walks through the files. The length is exact when the file starts
  with the header frame of its encoder; without one it is worked out from
  the bit rate of the first frame.

  An MP3 file has no bit depth: BitDepth stays 0.

  A save writes the ID3v2 tag at the start of the file anew and copies
  everything behind the old one byte for byte: the sound, and whatever lies
  around it (a second tag at the start, ID3v1, APE and Lyrics3 tags at the
  end). The new tag takes the room of the old one when it fits, so the sound
  stays where it was; a tag that grew gets some room to spare. Before the
  save counts as done, everything behind the tag in the new file is compared
  with the old file. A file is not rewritten when its tag was not read to
  its end, when its tag header is damaged, or when it holds no sound.
  A file that only had an ID3v1 tag gets an ID3v2 tag in front; the ID3v1
  tag stays as it is.
  =============================================================================}
{$I ovotag.inc}
unit file_mp3;

interface

uses
  Classes, SysUtils, AudioTag, baseTag, tag_id3v2;

const
  Mp3FileMask: string = '*.mp3;';

type

  { TMp3TagReader }

  TMp3TagReader = class(TTagReader)
  private
    fTags: TID3Tags;
    fMediaProperty: TMediaProperty;
    fDurationMs: int64;
    // the file was read and holds sound
    fLoaded: boolean;
    // the tag could not be read: what it holds is not known, so nothing is
    // written in its place
    fTagUnread: boolean;
  protected
    function GetDuration: int64; override;
    function GetTags: TTags; override;
    function DumpInfo: TMediaProperty; override;
  public
    function LoadFromFile(const AFileName: Tfilename): boolean; override;
    function SaveToFile(const AFileName: Tfilename): boolean; override;
    function isUpdateable: boolean; override;
  end;

// Writes ASourceFile to ADestFile with ATags as the ID3v2 tag at its start
// (see the head of this unit). False when the file is not rewritten.
function SaveId3TagInFront(const ASourceFile, ADestFile: string; ATags: TID3Tags): boolean;

implementation

uses
  CommonFunctions, ALReaderMP3, ALDecMp3,
  AuAudioTypes;   // AuOpenFile (paths of 260 characters and more)

{ TMp3TagReader }

function TMp3TagReader.GetDuration: int64;
begin
  Result := fDurationMs;
end;

function TMp3TagReader.GetTags: TTags;
begin
  if not Assigned(fTags) then
    fTags := TID3Tags.Create;
  Result := fTags;
end;

function TMp3TagReader.DumpInfo: TMediaProperty;
begin
  Result := fMediaProperty;
end;

function TMp3TagReader.isUpdateable: boolean;
begin
  Result := True;
end;

const
  MAX_KEPT_PADDING = 1024 * 1024;   // of the old tag's room
  NEW_TAG_PADDING  = 2048;          // room to spare for a tag that grew

// The length of the ID3v2 tag at the start of AStream: 0 when there is none,
// -1 when there is one whose header cannot be right
function LeadingTagBytes(AStream: TStream): int64;
var
  B: array[0..9] of Byte;
  Foot: array[0..2] of AnsiChar;
begin
  Result := 0;
  AStream.Position := 0;
  if AStream.Read(B, 10) < 10 then
    Exit;
  if not ((B[0] = Ord('I')) and (B[1] = Ord('D')) and (B[2] = Ord('3'))) then
    Exit;
  if (B[3] = $FF) or (B[4] = $FF) or (((B[6] or B[7] or B[8] or B[9]) and $80) <> 0) then
    Exit(-1);
  Result := (int64(B[6]) shl 21) or (int64(B[7]) shl 14) or (int64(B[8]) shl 7) or B[9];
  Inc(Result, 10);
  // A footer counts only when it is there: the flag alone would take ten
  // bytes of the sound for it
  if ((B[5] and $10) <> 0) and (Result + 10 <= AStream.Size) then
  begin
    AStream.Position := Result;
    Foot := #0#0#0;
    if (AStream.Read(Foot, 3) = 3) and (Foot = '3DI') then
      Inc(Result, 10);
  end;
  if Result >= AStream.Size then
    Result := -1;
end;

// Where the sound begins inside what the tag header claims as tag: the first
// place from which MP3 or ADTS frames follow each other, at least three of
// them, up to the claimed end and beyond. AOldTag when there is no such place.
function SoundStartInside(AStream: TStream; AOldTag: int64): int64;
const
  LOOK_BEHIND = 16 * 1024;
  MAX_LOOK    = 64 * 1024 * 1024;
var
  Buf: array of Byte;
  Len, P: int64;

  function Mp3Chain(AFrom: int64): boolean;
  var
    Q: int64;
    N, FB: integer;
  begin
    Result := False;
    Q := AFrom;
    N := 0;
    while Q + 4 <= Len do
    begin
      if not Mp3HdrValid(@Buf[Q]) then Exit;
      if (N > 0) and (not Mp3HdrCompare(@Buf[AFrom], @Buf[Q])) then Exit;
      FB := Mp3HdrFrameBytes(@Buf[Q], 0) + Mp3HdrPadding(@Buf[Q]);
      if FB <= 4 then Exit;
      Q := Q + FB;
      Inc(N);
      if (Q >= AOldTag) and (N >= 3) then Exit(True);
    end;
  end;

  function AdtsChain(AFrom: int64): boolean;
  var
    Q: int64;
    N, FB: integer;
  begin
    Result := False;
    Q := AFrom;
    N := 0;
    while Q + 7 <= Len do
    begin
      if (Buf[Q] <> $FF) or ((Buf[Q + 1] and $F6) <> $F0) then Exit;
      if (N > 0) and ((Buf[Q + 1] <> Buf[AFrom + 1]) or ((Buf[Q + 2] and $FC) <> (Buf[AFrom + 2] and $FC))) then Exit;
      FB := ((Buf[Q + 3] and 3) shl 11) or (Buf[Q + 4] shl 3) or (Buf[Q + 5] shr 5);
      if FB < 7 then Exit;
      Q := Q + FB;
      Inc(N);
      if (Q >= AOldTag) and (N >= 3) then Exit(True);
    end;
  end;

begin
  Result := AOldTag;
  Len := AOldTag + LOOK_BEHIND;
  if Len > AStream.Size then Len := AStream.Size;
  if (AOldTag <= 10) or (Len > MAX_LOOK) then Exit;
  Buf := nil;
  SetLength(Buf, Len);
  AStream.Position := 0;
  if AStream.Read(Buf[0], Len) <> Len then Exit;
  P := 10;
  while P < AOldTag do
  begin
    if (Buf[P] = $FF) and (Mp3Chain(P) or AdtsChain(P)) then
      Exit(P);
    Inc(P);
  end;
end;

// ACount bytes of A from AFromA are the bytes of B from AFromB
function SameStreamBytes(A, B: TStream; AFromA, AFromB, ACount: int64): boolean;
var
  BufA, BufB: array of Byte;
  N: Integer;
begin
  Result := False;
  BufA := nil;
  BufB := nil;
  SetLength(BufA, 256 * 1024);
  SetLength(BufB, 256 * 1024);
  if (AFromA + ACount > A.Size) or (AFromB + ACount > B.Size) then
    Exit;
  A.Position := AFromA;
  B.Position := AFromB;
  while ACount > 0 do
  begin
    N := Length(BufA);
    if ACount < N then
      N := ACount;
    if (A.Read(BufA[0], N) <> N) or (B.Read(BufB[0], N) <> N) then
      Exit;
    if not CompareMem(@BufA[0], @BufB[0], N) then
      Exit;
    Dec(ACount, N);
  end;
  Result := True;
end;

function TMp3TagReader.LoadFromFile(const AFileName: Tfilename): boolean;
var
  fStream: TStream;
  Info: TMp3QuickInfo;
begin
  inherited LoadFromFile(AFileName);
  Result         := False;
  fMediaProperty := Default(TMediaProperty);
  fDurationMs    := 0;
  fLoaded        := False;
  fTagUnread     := False;

  if Assigned(fTags) then
    FreeAndNil(fTags);
  fTags := TID3Tags.Create;

  fStream := nil;
  try
    try
      fStream := AuOpenFile(FileName, fmOpenRead or fmShareDenyNone);
      // a read that fails is noticed: the file then does not count as read
      fStream := TCheckedReadStream.Create(fStream);

      // A file without a tag, or with a damaged one, still shows what it is
      try
        fStream.Position := 0;
        fTags.ReadFromStream(fStream);
      except
        on E: Exception do
        begin
          FreeAndNil(fTags);
          fTags := TID3Tags.Create;
          fTagUnread := True;
        end;
      end;

      Info := Mp3ReadQuickInfo(fStream);
      if not Info.Valid then
        Exit(False);
      fMediaProperty.Sampling    := Info.SampleRate;
      fMediaProperty.Channels    := Info.Channels;
      fMediaProperty.ChannelMode := DecodeChannelNumber(Info.Channels);
      fMediaProperty.BitRate     := Info.BitrateKbps;
      fMediaProperty.BitDepth    := 0;
      fDurationMs := Info.DurationMs;
      fLoaded := not TCheckedReadStream(fStream).ShortRead;
      Result := not TCheckedReadStream(fStream).ShortRead;
    except
      on E: Exception do
        Result := False;
    end;
  finally
    if Assigned(fStream) then
      FreeAndNil(fStream);
  end;
end;

function TMp3TagReader.SaveToFile(const AFileName: Tfilename): boolean;
begin
  // A file that was not read is never written back
  Result := fLoaded and (not fTagUnread) and SaveId3TagInFront(FileName, AFileName, fTags);
end;

function SaveId3TagInFront(const ASourceFile, ADestFile: string; ATags: TID3Tags): boolean;
var
  Source, Dest: TStream;
  TagData: TMemoryStream;
  OldTag, Rest, Need, Room: int64;
  fTags: TID3Tags;
  V1Mark: array[0..2] of AnsiChar;
  EmptyHead: AnsiString;
begin
  Result  := False;
  Source  := nil;
  Dest    := nil;
  TagData := nil;
  fTags   := ATags;

  // A tag that was not read to its end is never written back
  if (not Assigned(fTags)) or fTags.HasSkippedFrames or fTags.HasUnreadableData then
    Exit(False);

  try
    try
      Source := AuOpenFile(ASourceFile, fmOpenRead or fmShareDenyNone);
      OldTag := LeadingTagBytes(Source);
      if OldTag < 0 then
        Exit(False);
      // A repair drops what could not be read up to the claimed end of the
      // tag. A header that claims too much would take sound with it, so the
      // tag ends where the sound begins.
      if fTags.Recovered then
        OldTag := SoundStartInside(Source, OldTag);
      Rest := Source.Size - OldTag;
      if Rest <= 0 then
        Exit(False);

      TagData := TMemoryStream.Create;
      if (fTags.Count > 0) or fTags.HasRawForWrite then
      begin
        // in the room of the old tag when it fits
        Need := int64(fTags.RealSize) + 10;
        Room := OldTag - Need;
        if fTags.HasRawForWrite then
          fTags.Padding := 0
        else if (Room >= 0) and (Room <= MAX_KEPT_PADDING) then
          fTags.Padding := Integer(Room)
        else
          fTags.Padding := NEW_TAG_PADDING;
        fTags.WriteToStream(TagData);
        if fTags.LastWriteDroppedFrames then
          Exit(False);
      end
      else if (Source.Size - OldTag >= 128) then
      begin
        // No field is left. With an ID3v1 tag at the end of the file, a
        // reader that finds no ID3v2 tag would show the values of that one
        // again: an ID3v2 tag without fields stays in front.
        Source.Position := Source.Size - 128;
        V1Mark := #0#0#0;
        if (Source.Read(V1Mark, 3) = 3) and (V1Mark = 'TAG') then
        begin
          EmptyHead := 'ID3'#3#0#0 + AnsiChar((NEW_TAG_PADDING shr 21) and $7F) +
            AnsiChar((NEW_TAG_PADDING shr 14) and $7F) + AnsiChar((NEW_TAG_PADDING shr 7) and $7F) +
            AnsiChar(NEW_TAG_PADDING and $7F) + StringOfChar(#0, NEW_TAG_PADDING);
          TagData.WriteBuffer(EmptyHead[1], Length(EmptyHead));
        end;
      end;

      Dest := AuOpenFile(ADestFile, fmCreate or fmOpenReadWrite);
      if TagData.Size > 0 then
      begin
        TagData.Position := 0;
        Dest.CopyFrom(TagData, TagData.Size);
      end;
      Source.Position := OldTag;
      Dest.CopyFrom(Source, Rest);

      // everything behind the tag must be what it was
      if Dest.Size <> TagData.Size + Rest then
        Exit(False);
      Result := SameStreamBytes(Source, Dest, OldTag, TagData.Size, Rest);
    except
      on E: Exception do
        Result := False;
    end;
  finally
    if Assigned(Source) then
      FreeAndNil(Source);
    if Assigned(Dest) then
      FreeAndNil(Dest);
    if Assigned(TagData) then
      FreeAndNil(TagData);
  end;
end;

initialization
  RegisterTagReader(Mp3FileMask, TMp3TagReader);
end.
