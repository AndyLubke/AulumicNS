{ ==============================================================================
  AulumicNS - file_ape
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of a Monkey's Audio file (.ape) for the tag library (AulumicTag, a
  fork of OvoTag (C) 2011 Marco Caselli).

  The file ends with an APE tag (version 2, or 1 without its header), maybe
  followed by an ID3v1 tag. Its items are handed out under the field names of
  a FLAC file (TITLE, ARTIST, ALBUMARTIST, TRACKNUMBER, REPLAYGAIN_TRACK_GAIN
  ...), so everything that reads or edits tags finds them where it looks; an
  item without a field of that kind keeps its own name, in capitals. A file
  with an ID3v1 tag alone shows its fields.

  A save keeps what was not edited: every item is remembered as it stands in
  the file and written back byte for byte unless the values of its field were
  changed. Items the fields do not show (binary items, links) are always
  written back. The new file is the old one up to its tag, the new tag, and
  the ID3v1 tag as it was; before the save counts as done, everything in
  front of the tag is compared with the old file byte for byte and the new
  tag is read back. A tag that was not read to its end is never saved.
  =============================================================================}
{$I ovotag.inc}
unit file_ape;

interface

uses
  Classes, SysUtils, AudioTag, baseTag, tag_vorbis;

const
  ApeFileMask: string = '*.ape;';

var
  { A tag larger than this is not read, shown or saved (a test lowers it) }
  ApeTagMaxBytes: Int64 = 64 * 1024 * 1024;

type
  { One item of the tag as it was read }
  TApeTagItem = record
    Raw: TBytes;             // its size, flags, name, zero byte and value
    Key: string;             // its name as the file has it
    Flags: Cardinal;
    Field: string;           // the field it is handed out as ('' = none)
    IsCover: Boolean;
    Values: array of string; // the values it gave to its field
  end;

  { Where the tags of a file are }
  TApeTagPlace = record
    Valid: Boolean;          // False: a tag whose numbers do not fit the file
    HasTag: Boolean;
    HasV1: Boolean;          // an ID3v1 tag at the very end
    V1Unsure: Boolean;       // ... of which nothing says that it is no sound
    Version: Cardinal;       // 2000, or 1000
    Count: Cardinal;         // the items the tag says it has
    AudioEnd: Int64;         // where the tag begins (or the ID3v1 tag, or the end)
    ItemsStart: Int64;
    ItemsEnd: Int64;
  end;

  { TApeTagReader }

  TApeTagReader = class(TTagReader)
  private
    fTags: TVorbisTags;
    fMediaProperty: TMediaProperty;
    fDurationMs: int64;
    fItems: array of TApeTagItem;
    fCovers: array of TBytes;
    fV1: TBytes;             // the ID3v1 tag of the file, as it is
    fAudioEnd: Int64;
    fFileSize: Int64;
    fSoundEnd: Int64;        // the tags begin no earlier (0: not known)
    fEndKnown: boolean;      // ... and it is the end of the sound
    fOldTag: boolean;        // a tag of the first version: text in no fixed encoding, flags without meaning
    fLoaded: array of string; // the fields as they were read: name, a zero byte, value
    // False: the tag holds something that was not read; a save would lose it
    fTagComplete: boolean;
    function FieldValues(const AField: string): TStringList;
    function CoversChanged: boolean;
    function Edited(const AField: string): boolean;
    procedure AddField(const AField, AValue: string);
  protected
    function GetDuration: int64; override;
    function GetTags: TTags; override;
    function DumpInfo: TMediaProperty; override;
  public
    function LoadFromFile(const AFileName: Tfilename): boolean; override;
    function SaveToFile(const AFileName: Tfilename): boolean; override;
    function isUpdateable: boolean; override;
  end;

// The field an item is handed out as, and the name a field is written under
function ApeFieldName(const AKey: string): string;
function ApeKeyName(const AField: string): string;
// Where the tags at the end of a file are. ASoundEnd: the tags begin no
// earlier (0: not known); AEndKnown: it is where the sound ends, as the head
// of the file counts it - bytes in front of it are never a tag.
function ApeTagPlace(AStream: TStream; ASoundEnd: Int64 = 0; AEndKnown: Boolean = False): TApeTagPlace;

implementation

uses
  CommonFunctions, ID3v1Genres, AuAudioTypes, ALReaderAPE;

const
  MARKER: array[0..7] of AnsiChar = 'APETAGEX';
  HEAD_BYTES = 32;
  V1_BYTES = 128;
  MAX_ITEMS = 65536;
  MAX_KEY = 255;
  MAX_SCAN_TEXT = 1024 * 1024;  // a longer text is passed over by a reader that wants the text alone
  FLAG_HAS_HEADER = Cardinal(1) shl 31;
  FLAG_IS_HEADER = Cardinal(1) shl 29;
  KIND_MASK = 6;             // bits 1 and 2: 0 text, 1 binary, 2 a link
  KIND_BINARY = 2;
  COVER_PREFIX = 'COVER ART (';

type
  TNamePair = record
    Key, Field: string;
  end;

const
  NAMES: array[0..9] of TNamePair = (
    (Key: 'Title';        Field: 'TITLE'),
    (Key: 'Artist';       Field: 'ARTIST'),
    (Key: 'Album';        Field: 'ALBUM'),
    (Key: 'Album Artist'; Field: 'ALBUMARTIST'),
    (Key: 'Year';         Field: 'DATE'),
    (Key: 'Track';        Field: 'TRACKNUMBER'),
    (Key: 'Disc';         Field: 'DISCNUMBER'),
    (Key: 'Genre';        Field: 'GENRE'),
    (Key: 'Comment';      Field: 'COMMENT'),
    (Key: 'Composer';     Field: 'COMPOSER'));

  { the pictures of an APE tag by their kind, in the order of the kinds of
    an ID3v2 picture }
  COVER_KINDS: array[0..20] of string = ('Other', 'Icon', 'Other Icon', 'Front', 'Back', 'Leaflet', 'Media',
    'Lead Artist', 'Artist', 'Conductor', 'Band', 'Composer', 'Lyricist', 'Recording Location',
    'During Recording', 'During Performance', 'Video Capture', 'Fish', 'Illustration', 'Band Logotype',
    'Publisher Logotype');

function ApeFieldName(const AKey: string): string;
var
  I: Integer;
begin
  for I := 0 to High(NAMES) do
    if SameText(NAMES[I].Key, AKey) then
      Exit(NAMES[I].Field);
  Result := UpperCase(Trim(AKey));
end;

function ApeKeyName(const AField: string): string;
var
  I: Integer;
begin
  for I := 0 to High(NAMES) do
    if SameText(NAMES[I].Field, AField) then
      Exit(NAMES[I].Key);
  // ReplayGain fields in small letters, as other programs write them
  if Pos('REPLAYGAIN_', UpperCase(AField)) = 1 then
    Result := LowerCase(AField)
  else
    Result := AField;
end;

// A name an item may have: 2 to 255 printable ASCII characters, none of the
// words that begin other tags
function ValidKey(const AKey: string): Boolean;
var
  I: Integer;
begin
  Result := False;
  if (Length(AKey) < 2) or (Length(AKey) > MAX_KEY) then
    Exit;
  for I := 1 to Length(AKey) do
    if (Ord(AKey[I]) < $20) or (Ord(AKey[I]) > $7E) then
      Exit;
  Result := not (SameText(AKey, 'ID3') or SameText(AKey, 'TAG') or SameText(AKey, 'OggS') or SameText(AKey, 'MP+'));
end;

function LE32(const B: TBytes; AAt: Integer): Cardinal;
begin
  Result := Cardinal(B[AAt]) or (Cardinal(B[AAt + 1]) shl 8) or (Cardinal(B[AAt + 2]) shl 16) or
            (Cardinal(B[AAt + 3]) shl 24);
end;

procedure PutLE32(var B: TBytes; AAt: Integer; AValue: Cardinal);
begin
  B[AAt]     := Byte(AValue);
  B[AAt + 1] := Byte(AValue shr 8);
  B[AAt + 2] := Byte(AValue shr 16);
  B[AAt + 3] := Byte(AValue shr 24);
end;

procedure Append(var ADest: TBytes; const ASrc: TBytes);
var
  N: Integer;
begin
  if Length(ASrc) = 0 then
    Exit;
  N := Length(ADest);
  SetLength(ADest, N + Length(ASrc));
  Move(ASrc[0], ADest[N], Length(ASrc));
end;

function IsMarker(const B: TBytes; AAt: Integer): Boolean;
begin
  Result := (Length(B) >= AAt + 8) and CompareMem(@B[AAt], @MARKER[0], 8);
end;

// True for text that is UTF-8 (plain ASCII included)
function IsUtf8(const S: string): Boolean;
var
  I, N, K: Integer;
  C: Byte;
begin
  Result := False;
  I := 1;
  while I <= Length(S) do
  begin
    C := Ord(S[I]);
    if C < $80 then N := 0
    else if (C and $E0) = $C0 then N := 1
    else if (C and $F0) = $E0 then N := 2
    else if (C and $F8) = $F0 then N := 3
    else Exit;
    if I + N > Length(S) then
      Exit;
    for K := 1 to N do
      if (Ord(S[I + K]) and $C0) <> $80 then
        Exit;
    Inc(I, N + 1);
  end;
  Result := True;
end;

// Text of a tag of the first version, or of a program that did not write
// UTF-8: taken as western European text
function TextOf(const S: string): string;
var
  R: RawByteString;
begin
  if IsUtf8(S) then
    Exit(S);
  R := S;
  SetCodePage(R, 1252, False);
  Result := UTF8Encode(UnicodeString(R));
end;

function ApeTagPlace(AStream: TStream; ASoundEnd: Int64; AEndKnown: Boolean): TApeTagPlace;
var
  Size, E: Int64;
  B: TBytes;
  TagSize, Flags: Cardinal;
  IsV1, FootBefore: Boolean;

  function BytesAt(APos: Int64; ACount: Integer): Boolean;
  begin
    Result := False;
    if (APos < 0) or (APos + ACount > Size) then
      Exit;
    SetLength(B, ACount);
    AStream.Position := APos;
    Result := AStream.Read(B[0], ACount) = ACount;
  end;

begin
  Result := Default(TApeTagPlace);
  Result.Valid := True;
  B := nil;
  Size := AStream.Size;
  E := Size;
  // an ID3v1 tag at the very end - unless the end is the foot of an APE tag
  if not (BytesAt(Size - HEAD_BYTES, HEAD_BYTES) and IsMarker(B, 0)) then
  begin
    IsV1 := BytesAt(Size - V1_BYTES, 3) and (B[0] = Ord('T')) and (B[1] = Ord('A')) and (B[2] = Ord('G'));
    FootBefore := IsV1 and BytesAt(Size - V1_BYTES - HEAD_BYTES, HEAD_BYTES) and IsMarker(B, 0);
    // three letters are little to go by: inside the sound they are sound,
    // unless the foot of an APE tag in front of them marks the place
    if IsV1 and (FootBefore or (not AEndKnown) or (Size - V1_BYTES >= ASoundEnd)) then
    begin
      Result.HasV1 := True;
      Result.V1Unsure := (not FootBefore) and (not AEndKnown);
      E := Size - V1_BYTES;
    end;
  end;
  Result.AudioEnd := E;
  if not (BytesAt(E - HEAD_BYTES, HEAD_BYTES) and IsMarker(B, 0)) then
    Exit;

  Result.HasTag  := True;
  Result.Version := LE32(B, 8);
  TagSize        := LE32(B, 12);
  Result.Count   := LE32(B, 16);
  Flags          := LE32(B, 20);
  // the size counts the items and this foot; every number against the file
  if ((Flags and FLAG_IS_HEADER) <> 0) or (TagSize < HEAD_BYTES) or (Int64(TagSize) > E) or
     (Int64(TagSize) > ApeTagMaxBytes) or (Result.Count > MAX_ITEMS) then
  begin
    Result.Valid := False;
    Exit;
  end;
  Result.ItemsEnd   := E - HEAD_BYTES;
  Result.ItemsStart := E - Int64(TagSize);
  Result.AudioEnd   := Result.ItemsStart;
  // the head of the tag, where there is one
  if BytesAt(Result.ItemsStart - HEAD_BYTES, HEAD_BYTES) and IsMarker(B, 0) then
    Dec(Result.AudioEnd, HEAD_BYTES);
  // a tag that says it begins inside the sound: its "items" would be sound
  if Result.AudioEnd < ASoundEnd then
    Result.Valid := False;
end;

{ TApeTagReader }

function TApeTagReader.GetDuration: int64;
begin
  Result := fDurationMs;
end;

function TApeTagReader.GetTags: TTags;
begin
  if not Assigned(fTags) then
    fTags := TVorbisTags.Create;
  Result := fTags;
end;

function TApeTagReader.DumpInfo: TMediaProperty;
begin
  Result := fMediaProperty;
end;

function TApeTagReader.isUpdateable: boolean;
begin
  Result := True;
end;

procedure TApeTagReader.AddField(const AField, AValue: string);
var
  Frame: TVorbisFrame;
begin
  if (AField = '') or (AValue = '') then
    Exit;
  Frame := TVorbisFrame.Create(AField);
  try
    Frame.AsString := AValue;
  except
    Frame.Free;
    raise;
  end;
  fTags.Add(Frame);                         // the tags own it from here on
end;

function TApeTagReader.LoadFromFile(const AFileName: Tfilename): boolean;
var
  F: TStream;
  Info: TApeInfo;
  Place: TApeTagPlace;
  Head, Value: TBytes;
  Pos_: Int64;
  N, I, K, KeyLen, Kind, P, Start: Integer;
  ValueSize, Flags: Cardinal;
  Item: TApeTagItem;
  Text, One, Up: string;
  Pic: TImageElement;
  Fr: TFrameElement;
  TextOnly_: Boolean;

  // the text of a fixed field of an ID3v1 tag
  function V1Text(AAt, ALen: Integer): string;
  var
    S: string;
    L: Integer;
  begin
    L := 0;
    while (L < ALen) and (fV1[AAt + L] <> 0) do
      Inc(L);
    S := '';
    SetString(S, PAnsiChar(@fV1[AAt]), L);
    Result := TextOf(Trim(S));
  end;

begin
  inherited LoadFromFile(AFileName);
  Result         := False;
  fMediaProperty := Default(TMediaProperty);
  fDurationMs    := 0;
  fItems         := nil;
  fCovers        := nil;
  fV1            := nil;
  fAudioEnd      := 0;
  fFileSize      := 0;
  fSoundEnd      := 0;
  fEndKnown      := False;
  fOldTag        := False;
  fLoaded        := nil;
  fTagComplete   := False;
  TextOnly_      := TagReadTextOnly;
  if Assigned(fTags) then
    FreeAndNil(fTags);
  fTags := TVorbisTags.Create;

  F := nil;
  try
    try
      F := AuOpenFile(FileName, fmOpenRead or fmShareDenyNone);
      fFileSize := F.Size;

      // What the sound is. A Monkey's Audio file of a kind that is not
      // played still has its tags; a file that is none has not.
      try
        ApeReadInfo(F, Info);
        fMediaProperty.Channels    := Info.Channels;
        fMediaProperty.ChannelMode := DecodeChannelNumber(Info.Channels);
        fMediaProperty.Sampling    := Info.SampleRate;
        fMediaProperty.BitDepth    := Info.Bits;
        if Info.SampleRate > 0 then
          fDurationMs := Trunc(Double(Info.TotalBlocks) / Info.SampleRate * 1000.0);
        // where the tags may begin: behind the sound, or at least behind
        // the start of the last frame
        fEndKnown := Info.DataEndKnown;
        if fEndKnown then
          fSoundEnd := Info.DataEnd
        else
          fSoundEnd := Info.Seek[High(Info.Seek)] + 1;
      except
        on E: EApeInvalid do
          Exit;
        on E: EApeFormat do
          ;
      end;

      Place     := ApeTagPlace(F, fSoundEnd, fEndKnown);
      fAudioEnd := Place.AudioEnd;
      fOldTag   := Place.HasTag and (Place.Version < 2000);
      if Place.HasV1 then
      begin
        SetLength(fV1, V1_BYTES);
        F.Position := fFileSize - V1_BYTES;
        if F.Read(fV1[0], V1_BYTES) <> V1_BYTES then
          Exit;
      end;

      if Place.HasTag and Place.Valid then
      begin
        // item by item: its size and flags, its name up to a zero byte, its value
        Pos_ := Place.ItemsStart;
        Head := nil;
        fTagComplete := True;
        for I := 1 to Place.Count do
        begin
          fTagComplete := False;
          if Place.ItemsEnd - Pos_ < 8 + 2 + 1 then
            Break;
          N := 8 + MAX_KEY + 1;
          if N > Place.ItemsEnd - Pos_ then
            N := Integer(Place.ItemsEnd - Pos_);
          SetLength(Head, N);
          F.Position := Pos_;
          if F.Read(Head[0], N) <> N then
            Break;
          ValueSize := LE32(Head, 0);
          Flags     := LE32(Head, 4);
          KeyLen := 0;
          while (8 + KeyLen < N) and (Head[8 + KeyLen] <> 0) do
            Inc(KeyLen);
          if (8 + KeyLen >= N) or (KeyLen < 1) then
            Break;                          // a name without its end
          if Int64(ValueSize) > Place.ItemsEnd - Pos_ - 8 - KeyLen - 1 then
            Break;                          // a value larger than what is left

          Item := Default(TApeTagItem);
          SetString(Item.Key, PAnsiChar(@Head[8]), KeyLen);
          Item.Flags := Flags;
          Kind := (Flags and KIND_MASK) shr 1;
          Up := UpperCase(Item.Key);
          // a picture is one by its name, whatever kind of value the item says it has
          Item.IsCover := (not fOldTag) and (Pos(COVER_PREFIX, Up) = 1);
          if Item.IsCover then
            Kind := 1;
          if fOldTag then
            Kind := 0;                      // the first version knows text alone
          if Kind = 0 then
            Item.Field := ApeFieldName(Item.Key);

          // a reader that wants the text alone leaves the other values in the file
          Value := nil;
          if ((Kind = 0) and not (TextOnly_ and (ValueSize > MAX_SCAN_TEXT))) or ((Kind <> 0) and not TextOnly_) then
          begin
            SetLength(Value, ValueSize);
            F.Position := Pos_ + 8 + KeyLen + 1;
            if (ValueSize > 0) and (F.Read(Value[0], ValueSize) <> Integer(ValueSize)) then
              Break;
            SetLength(Item.Raw, 8 + KeyLen + 1 + Integer(ValueSize));
            Move(Head[0], Item.Raw[0], 8 + KeyLen + 1);
            if ValueSize > 0 then
              Move(Value[0], Item.Raw[8 + KeyLen + 1], ValueSize);
          end;
          Pos_ := Pos_ + 8 + KeyLen + 1 + Int64(ValueSize);

          if Kind = 0 then
          begin
            // several values are divided by zero bytes
            Text := '';
            SetString(Text, PAnsiChar(Value), Length(Value));
            Start := 1;
            for P := 1 to Length(Text) + 1 do
              if (P > Length(Text)) or (Text[P] = #0) then
              begin
                One := TextOf(Copy(Text, Start, P - Start));
                Start := P + 1;
                if One = '' then
                  Continue;
                SetLength(Item.Values, Length(Item.Values) + 1);
                Item.Values[High(Item.Values)] := One;
                AddField(Item.Field, One);
              end;
          end
          else if Item.IsCover and not TextOnly_ then
          begin
            // a name (often a file name), a zero byte, the picture
            P := 0;
            while (P < Length(Value)) and (P < 1024) and (Value[P] <> 0) do
              Inc(P);
            if (P < Length(Value)) and (Value[P] = 0) then Inc(P) else P := 0;
            if Length(Value) - P > 0 then
            begin
              Pic := TImageElement.Create;
              try
                if (Length(Value) - P >= 4) and (Value[P] = $89) and (Value[P + 1] = Ord('P')) then
                  Pic.MIMEType := 'image/png'
                else
                  Pic.MIMEType := 'image/jpeg';
                Pic.PictureType := 0;
                for K := 0 to High(COVER_KINDS) do
                  if Up = UpperCase('Cover Art (' + COVER_KINDS[K] + ')') then
                    Pic.PictureType := K;
                Pic.Image.WriteBuffer(Value[P], Length(Value) - P);
                Pic.Image.Position := 0;
              except
                Pic.Free;
                raise;
              end;
              fTags.AddImage(Pic);          // the tags own it from here on
              SetLength(fCovers, Length(fCovers) + 1);
              fCovers[High(fCovers)] := Copy(Value, P, Length(Value) - P);
            end;
          end;

          SetLength(fItems, Length(fItems) + 1);
          fItems[High(fItems)] := Item;
          fTagComplete := True;
        end;
        // every item read, and nothing left between the last one and the foot
        if Pos_ <> Place.ItemsEnd then
          fTagComplete := False;
      end
      else if not Place.HasTag then
      begin
        // (an ID3v1 tag that may as well be sound is shown, and never moved)
        fTagComplete := not Place.V1Unsure;
        // an ID3v1 tag alone: its fields
        if Place.HasV1 then
        begin
          AddField('TITLE', V1Text(3, 30));
          AddField('ARTIST', V1Text(33, 30));
          AddField('ALBUM', V1Text(63, 30));
          AddField('DATE', V1Text(93, 4));
          if (fV1[125] = 0) and (fV1[126] <> 0) then
          begin
            AddField('COMMENT', V1Text(97, 28));
            AddField('TRACKNUMBER', IntToStr(fV1[126]));
          end
          else
            AddField('COMMENT', V1Text(97, 30));
          if fV1[127] <= High(v1Genres) then
            AddField('GENRE', v1Genres[fV1[127]]);
        end;
      end;

      for I := 0 to fTags.Count - 1 do
      begin
        Fr := fTags.Frames[I];
        if Assigned(Fr) and (not (Fr is TImageElement)) and (Fr.AsString <> '') then
        begin
          SetLength(fLoaded, Length(fLoaded) + 1);
          fLoaded[High(fLoaded)] := UpperCase(Trim(Fr.ID)) + #0 + Fr.AsString;
        end;
      end;

      Result := True;
    except
      on E: Exception do
        Result := False;
    end;
  finally
    F.Free;
  end;
end;

// The values the tags hold for AField now, in their order
function TApeTagReader.FieldValues(const AField: string): TStringList;
var
  I: Integer;
  F: TFrameElement;
begin
  Result := TStringList.Create;
  try
    for I := 0 to fTags.Count - 1 do
    begin
      F := fTags.Frames[I];
      if Assigned(F) and (not (F is TImageElement)) and SameText(Trim(F.ID), AField) and (F.AsString <> '') then
        Result.Add(F.AsString);
    end;
  except
    FreeAndNil(Result);
    raise;
  end;
end;

// True when the values of AField are not the ones that were read
function TApeTagReader.Edited(const AField: string): boolean;
var
  Now_: TStringList;
  I, J: Integer;
  Name: string;
begin
  Result := False;
  Name := UpperCase(AField) + #0;
  Now_ := FieldValues(AField);
  try
    J := 0;
    for I := 0 to High(fLoaded) do
      if Pos(Name, fLoaded[I]) = 1 then
      begin
        if (J >= Now_.Count) or (Now_[J] <> Copy(fLoaded[I], Length(Name) + 1, MaxInt)) then
          Exit(True);
        Inc(J);
      end;
    Result := J <> Now_.Count;
  finally
    Now_.Free;
  end;
end;

// True when the pictures of the tags are not the ones that were read
function TApeTagReader.CoversChanged: boolean;
var
  I: Integer;
  S: TStream;
  Buf: TBytes;
begin
  if fTags.ImageCount <> Length(fCovers) then
    Exit(True);
  Result := False;
  for I := 0 to High(fCovers) do
  begin
    if (fTags.Images[I] = nil) or (fTags.Images[I].Image = nil) then
      Exit(True);
    S := fTags.Images[I].Image;
    if S.Size <> Length(fCovers[I]) then
      Exit(True);
    Buf := nil;
    SetLength(Buf, S.Size);
    S.Position := 0;
    if Length(Buf) > 0 then
    begin
      S.ReadBuffer(Buf[0], Length(Buf));
      if not CompareMem(@Buf[0], @fCovers[I][0], Length(Buf)) then
        Exit(True);
    end;
    S.Position := 0;
  end;
end;

function TApeTagReader.SaveToFile(const AFileName: Tfilename): boolean;
const
  CHUNK = 1024 * 1024;
var
  Items: TBytes;
  Count: Integer;
  Done, Keys: TStringList;
  K, I, J: Integer;
  Now_: TStringList;
  Field, Name: string;
  Same, NewCovers, CoverDone, Fits: Boolean;
  F: TFrameElement;
  Src, Dst: TStream;
  Tag, Foot, BufA, BufB, V1Out: TBytes;
  Left: Int64;
  N: Integer;
  Place: TApeTagPlace;

  // One item: a name the tag does not have yet, its flags, its value
  procedure AddItem(const AKey: string; AFlags: Cardinal; const AValue: TBytes);
  var
    One: TBytes;
  begin
    if (not ValidKey(AKey)) or (Keys.IndexOf(AKey) >= 0) then
    begin
      Fits := False;                        // it cannot be stored: nothing is saved
      Exit;
    end;
    Keys.Add(AKey);
    One := nil;
    SetLength(One, 8 + Length(AKey) + 1 + Length(AValue));
    PutLE32(One, 0, Length(AValue));
    PutLE32(One, 4, AFlags);
    Move(AKey[1], One[8], Length(AKey));
    One[8 + Length(AKey)] := 0;
    if Length(AValue) > 0 then
      Move(AValue[0], One[8 + Length(AKey) + 1], Length(AValue));
    Append(Items, One);
    Inc(Count);
  end;

  // An item of the file as it was
  procedure KeepItem(AIndex: Integer);
  begin
    if (Length(fItems[AIndex].Raw) = 0) or (Keys.IndexOf(fItems[AIndex].Key) >= 0) then
    begin
      Fits := False;
      Exit;
    end;
    Keys.Add(fItems[AIndex].Key);
    Append(Items, fItems[AIndex].Raw);
    Inc(Count);
  end;

  // The values of AField as one item; AOld: an item of the file the field
  // came from, whose name and flags are kept
  procedure WriteField(const AField: string; AValues: TStringList; AOld: Integer);
  var
    V: TBytes;
    S: string;
    M: Integer;
  begin
    if AValues.Count = 0 then
      Exit;                                 // the field was emptied
    S := '';
    for M := 0 to AValues.Count - 1 do
    begin
      if M > 0 then S := S + #0;
      S := S + AValues[M];
    end;
    V := nil;
    SetLength(V, Length(S));
    Move(S[1], V[0], Length(S));
    if (AOld >= 0) and fOldTag then
      AddItem(fItems[AOld].Key, 0, V)       // the flags of the first version mean nothing
    else if AOld >= 0 then
      AddItem(fItems[AOld].Key, fItems[AOld].Flags and not Cardinal(KIND_MASK), V)
    else
      AddItem(ApeKeyName(AField), 0, V);
  end;

  // The first value of AField as an ID3v1 tag holds text: western European,
  // at most AMax bytes
  function V1Form(const AField: string; AMax: Integer): RawByteString;
  type
    TWestern = type AnsiString(1252);
  var
    L: TStringList;
    W: TWestern;
  begin
    Result := '';
    L := FieldValues(AField);
    try
      if L.Count = 0 then
        Exit;
      W := TWestern(UTF8Decode(L[0]));
      Result := Copy(W, 1, AMax);
      SetCodePage(Result, CP_NONE, False);
    finally
      L.Free;
    end;
  end;

  procedure PutV1(AAt, ALen: Integer; const AText: RawByteString);
  begin
    FillChar(V1Out[AAt], ALen, 0);
    if AText <> '' then
      Move(AText[1], V1Out[AAt], Length(AText));
  end;

  // The ID3v1 tag of the file with the fields that were edited; the others
  // byte for byte. A tag that says nothing any more is left out.
  procedure MakeV1;
  var
    M, Track: Integer;
    Comment, Genre: RawByteString;
    HadTrack, Empty: Boolean;
  begin
    V1Out := Copy(fV1);
    if Length(V1Out) <> V1_BYTES then
      Exit;
    if Edited('TITLE') then PutV1(3, 30, V1Form('TITLE', 30));
    if Edited('ARTIST') then PutV1(33, 30, V1Form('ARTIST', 30));
    if Edited('ALBUM') then PutV1(63, 30, V1Form('ALBUM', 30));
    if Edited('DATE') then PutV1(93, 4, V1Form('DATE', 4));
    if Edited('COMMENT') or Edited('TRACKNUMBER') then
    begin
      // a track number takes the last two bytes of the comment
      HadTrack := (fV1[125] = 0) and (fV1[126] <> 0);
      if Edited('TRACKNUMBER') then
      begin
        Genre := V1Form('TRACKNUMBER', 30);
        if Pos('/', Genre) > 0 then
          Genre := Copy(Genre, 1, Pos('/', Genre) - 1);
        Track := StrToIntDef(Trim(Genre), 0);
        if (Track < 0) or (Track > 255) then
          Track := 0;
      end
      else if HadTrack then
        Track := fV1[126]
      else
        Track := 0;
      if Edited('COMMENT') then
        Comment := V1Form('COMMENT', 30)
      else
      begin
        M := 0;
        while (M < 30) and ((M < 28) or not HadTrack) and (fV1[97 + M] <> 0) do
          Inc(M);
        Comment := '';
        SetString(Comment, PAnsiChar(@fV1[97]), M);
      end;
      if Track > 0 then
      begin
        PutV1(97, 30, Copy(Comment, 1, 28));
        V1Out[126] := Track;
      end
      else
        PutV1(97, 30, Comment);
    end;
    if Edited('GENRE') then
    begin
      V1Out[127] := 255;
      Genre := V1Form('GENRE', 255);
      for M := 0 to High(v1Genres) do
        if SameText(v1Genres[M], Genre) then
        begin
          V1Out[127] := M;
          Break;
        end;
    end;
    if not CompareMem(@V1Out[0], @fV1[0], V1_BYTES) then
    begin
      Empty := V1Out[127] > High(v1Genres);
      for M := 3 to 126 do
        if not (V1Out[M] in [0, 32]) then
          Empty := False;
      if Empty then
        V1Out := nil;
    end;
  end;

  // The pictures of the tags, each an item of its kind
  procedure WriteCovers;
  var
    M, Kind: Integer;
    PicStream: TStream;
    V: TBytes;
    Nm: string;
  begin
    for M := 0 to fTags.ImageCount - 1 do
    begin
      if fTags.Images[M] = nil then
        Continue;
      PicStream := fTags.Images[M].Image;
      if (PicStream = nil) or (PicStream.Size = 0) then
        Continue;
      Kind := fTags.Images[M].PictureType;
      if (Kind < 0) or (Kind > High(COVER_KINDS)) then
        Kind := 0;
      Nm := 'Cover Art (' + COVER_KINDS[Kind] + ')';
      // the name of a file, a zero byte, the picture
      V := nil;
      SetLength(V, Length(Nm) + 5 + PicStream.Size);
      Move(Nm[1], V[0], Length(Nm));
      if SameText(fTags.Images[M].MIMEType, 'image/png') then
        Move('.png'[1], V[Length(Nm)], 4)
      else
        Move('.jpg'[1], V[Length(Nm)], 4);
      V[Length(Nm) + 4] := 0;
      PicStream.Position := 0;
      PicStream.ReadBuffer(V[Length(Nm) + 5], PicStream.Size);
      PicStream.Position := 0;
      AddItem(Nm, KIND_BINARY, V);
    end;
  end;

begin
  Result := False;
  // What was not read to its end is never written back
  if (not fTagComplete) or FLoadFailed or (not Assigned(fTags)) or (fAudioEnd <= 0) then
    Exit;

  Items := nil;
  V1Out := nil;
  Count := 0;
  Fits  := True;
  Src   := nil;
  Dst   := nil;
  try
  try
    Done := TStringList.Create;
    Keys := TStringList.Create;
    try
      Done.CaseSensitive := False;
      Keys.CaseSensitive := False;          // the names of items are compared without their case
      NewCovers := CoversChanged;
      CoverDone := False;

      for K := 0 to High(fItems) do
      begin
        // the pictures: as they were, or the new ones where the first one stood
        if fItems[K].IsCover then
        begin
          if not NewCovers then
            KeepItem(K)
          else if not CoverDone then
          begin
            CoverDone := True;
            WriteCovers;
          end;
          Continue;
        end;

        // an item no field shows: always as it was
        Field := fItems[K].Field;
        if Field = '' then
        begin
          KeepItem(K);
          Continue;
        end;
        if Done.IndexOf(Field) >= 0 then
          Continue;                         // written with the first item of its field

        // the values the file had for this field, over all its items
        Now_ := FieldValues(Field);
        try
          Same := True;
          J := 0;
          for I := K to High(fItems) do
            if (not fItems[I].IsCover) and SameText(fItems[I].Field, Field) then
              for Name in fItems[I].Values do
              begin
                if (J >= Now_.Count) or (Now_[J] <> Name) then
                  Same := False;
                Inc(J);
              end;
          if J <> Now_.Count then
            Same := False;

          // (the text of a tag of the first version is in no fixed encoding:
          // kept as it is under the mark of the second, other programs
          // would misread it - it is written anew as it was read)
          if Same and not fOldTag then
          begin
            // not edited: every item of the field byte for byte
            for I := K to High(fItems) do
              if (not fItems[I].IsCover) and SameText(fItems[I].Field, Field) then
                KeepItem(I);
          end
          else
            WriteField(Field, Now_, K);
          Done.Add(Field);
        finally
          Now_.Free;
        end;
      end;

      // fields the file did not have
      for I := 0 to fTags.Count - 1 do
      begin
        F := fTags.Frames[I];
        if (not Assigned(F)) or (F is TImageElement) then
          Continue;
        Field := UpperCase(Trim(F.ID));
        if (Field = '') or (Done.IndexOf(Field) >= 0) then
          Continue;
        Now_ := FieldValues(Field);
        try
          WriteField(Field, Now_, -1);
        finally
          Now_.Free;
        end;
        Done.Add(Field);
      end;

      // pictures for a file that had none
      if NewCovers and (not CoverDone) then
        WriteCovers;
    finally
      Keys.Free;
      Done.Free;
    end;
    if (not Fits) or (Count > MAX_ITEMS) then
      Exit;

    // head, items, foot (a tag without items is no tag)
    Tag := nil;
    if Count > 0 then
    begin
      Foot := nil;
      SetLength(Foot, HEAD_BYTES);
      FillChar(Foot[0], HEAD_BYTES, 0);
      Move(MARKER[0], Foot[0], 8);
      PutLE32(Foot, 8, 2000);
      PutLE32(Foot, 12, Length(Items) + HEAD_BYTES);
      PutLE32(Foot, 16, Count);
      PutLE32(Foot, 20, FLAG_HAS_HEADER or FLAG_IS_HEADER);
      Append(Tag, Foot);
      Append(Tag, Items);
      PutLE32(Foot, 20, FLAG_HAS_HEADER);
      Append(Tag, Foot);
    end;

    // The new file: the old one up to its tag, the new tag, the ID3v1 tag
    MakeV1;
    BufA := nil;
    BufB := nil;
    SetLength(BufA, CHUNK);
    SetLength(BufB, CHUNK);
    Src := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
    if Src.Size <> fFileSize then
      Exit;                                 // not the file that was read
    Dst := AuOpenFile(AFileName, fmCreate);
    Left := fAudioEnd;
    Src.Position := 0;
    while Left > 0 do
    begin
      N := CHUNK;
      if N > Left then N := Integer(Left);
      if Src.Read(BufA[0], N) <> N then
        Exit;
      if Dst.Write(BufA[0], N) <> N then
        Exit;
      Dec(Left, N);
    end;
    if (Length(Tag) > 0) and (Dst.Write(Tag[0], Length(Tag)) <> Length(Tag)) then
      Exit;
    if (Length(V1Out) > 0) and (Dst.Write(V1Out[0], Length(V1Out)) <> Length(V1Out)) then
      Exit;
    FreeAndNil(Dst);

    // The check: as long as it must be, everything in front of the tag as in
    // the old file, and the tag where and as large as it was written
    Dst := AuOpenFile(AFileName, fmOpenRead or fmShareDenyWrite);
    if Dst.Size <> fAudioEnd + Length(Tag) + Length(V1Out) then
      Exit;
    Left := fAudioEnd;
    Src.Position := 0;
    Dst.Position := 0;
    while Left > 0 do
    begin
      N := CHUNK;
      if N > Left then N := Integer(Left);
      if (Src.Read(BufA[0], N) <> N) or (Dst.Read(BufB[0], N) <> N) or (not CompareMem(@BufA[0], @BufB[0], N)) then
        Exit;
      Dec(Left, N);
    end;
    Place := ApeTagPlace(Dst, fSoundEnd, fEndKnown);
    if (not Place.Valid) or (Place.HasTag <> (Count > 0)) or (Place.AudioEnd <> fAudioEnd) or
       (Place.HasV1 <> (Length(V1Out) > 0)) then
      Exit;
    if Place.HasTag and ((Place.Count <> Cardinal(Count)) or (Place.ItemsEnd - Place.ItemsStart <> Length(Items))) then
      Exit;
    Result := True;
  except
    // a save answers with False, it never raises: the caller then leaves
    // the file as it is
    on E: Exception do
      Result := False;
  end;
  finally
    Src.Free;
    Dst.Free;
  end;
end;

initialization
  RegisterTagReader(ApeFileMask, TApeTagReader);
end.
