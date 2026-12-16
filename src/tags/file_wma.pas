{ ==============================================================================
  AulumicNS - file_wma
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of a Windows Media Audio file (.wma, an ASF file) for the tag
  library (AulumicTag, a fork of OvoTag (C) 2011 Marco Caselli).

  The tags lie in three objects of the file's header: the content
  description (title, author, copyright, description, each once), the
  extended content description (attributes with a name, a kind and a value of
  at most 65535 bytes) and, inside the header extension, the metadata library
  (the same with values of any length: large pictures, long texts). They are
  handed out under the field names of a FLAC file (TITLE, ARTIST, ALBUM,
  ALBUMARTIST, TRACKNUMBER, REPLAYGAIN_TRACK_GAIN ...), so everything that
  reads or edits tags finds them where it looks; a text attribute without a
  field of that kind keeps its own name, in capitals. Pictures are the
  attributes WM/Picture.

  A save keeps what was not edited: every attribute is remembered as it
  stands in the file and written back byte for byte unless the values of its
  field were changed, and attributes the fields do not show (numbers,
  switches, binary values, attributes of one stream) are always written back.
  The new file is a new header - every other object of it as it was - and
  everything behind the header as it was. The header's own size, the count
  of its objects and the file size it names follow; nothing else in an ASF
  file names a place by its distance from the start of the file. Before the
  save counts as done, everything behind the header is compared with the old
  file byte for byte, the new file is opened as an ASF file with the same
  packets and the same sound format, and its tags are read back and compared
  with what was to be written.

  Never saved: a header that was not read to its end (an object that does not
  fit, attributes that end before or behind their object, two objects of one
  kind), and a file with copy protection.
  =============================================================================}
{$I ovotag.inc}
unit file_wma;

interface

uses
  Classes, SysUtils, AudioTag, baseTag, tag_vorbis;

const
  WmaFileMask: string = '*.wma;';

var
  { A header larger than this is read for its fields but never saved (a test
    lowers it) }
  WmaTagMaxBytes: Int64 = 64 * 1024 * 1024;

type
  TWmaTexts = array of string;

  { One attribute as it was read }
  TWmaTagItem = record
    Raw: TBytes;             // its record as it stands in the file
    InLib: Boolean;          // it lies in the metadata library
    Lang: Word;              // its language there (0: none)
    Name: string;            // its name as the file has it
    Kind: Word;              // 0 text, 1 bytes, 2 a switch, 3 / 4 / 5 a number
    Field: string;           // the field it is handed out as ('' = none)
    IsCover: Boolean;
    Alias: Integer;          // 1 .. 4: it names a text of the content description (0: it does not)
    Shown: Boolean;          // it gave Value to its field
    OldTrack: Boolean;       // the track number counted from zero, read as a number of the file
    Value: string;
  end;

  { An object of the header: where it begins and its whole size }
  TWmaObject = record
    Guid: array[0..15] of Byte;
    Pos, Size: Int64;
  end;

  { TWmaTagReader }

  TWmaTagReader = class(TTagReader)
  private
    fTags: TVorbisTags;
    fMediaProperty: TMediaProperty;
    fDurationMs: int64;
    fItems: array of TWmaTagItem;
    fCovers: array of TBytes;
    fCoverMeta: array of string;   // kind, kind of file and description of each picture as read
    fHeader: TBytes;         // the header of the file as it was read
    fHeaderSize: Int64;
    fFileSize: Int64;
    fProtected: boolean;
    fPacketSize: Integer;
    fPacketCount: Int64;
    fDataStart, fDataEnd: Int64;
    fFormatTag: Word;
    fTop, fKids: array of TWmaObject;
    fCdIx, fEcdIx, fExtIx, fFpIx, fLibIx: Integer;
    fCdRaw: array[0..4] of TBytes;     // the five texts of the content description, as their bytes
    fCdText: array[0..4] of string;
    fLoaded: array of string; // the fields as they were read: name, a zero byte, value
    // False: the header holds something that was not read; a save would lose it
    fTagComplete: boolean;
    fS: TStream;             // what the header is read from
    function Get(APos: Int64; ACount: Integer; out B: TBytes): boolean;
    procedure ParseHeader;
    procedure ParseContentDescription(const AObj: TWmaObject);
    procedure ParseAttributes(const AObj: TWmaObject; ALib: Boolean);
    procedure TakeItem(var AItem: TWmaTagItem; const AValue: TBytes; AHasValue: Boolean; AStream: Word);
    function FieldValues(const AField: string): TStringList;
    function JoinedValue(const AField: string): string;
    function CoversChanged: boolean;
    function Edited(const AField: string): boolean;
    procedure AddField(const AField, AValue: string);
    function FieldList: TStringList;
  protected
    function GetDuration: int64; override;
    function GetTags: TTags; override;
    function DumpInfo: TMediaProperty; override;
  public
    function LoadFromFile(const AFileName: Tfilename): boolean; override;
    function SaveToFile(const AFileName: Tfilename): boolean; override;
    function isUpdateable: boolean; override;
    { the header was read to its end and the file may be saved }
    property TagComplete: boolean read fTagComplete;
  end;

// The field an attribute is handed out as, and the name a field is written under
function WmaFieldName(const AName: string): string;
function WmaAttributeName(const AField: string): string;

implementation

uses
  CommonFunctions, AuAudioTypes, ALAsf;

const
  OBJECT_HEAD = 24;          // the name of an object and its size
  HEADER_HEAD = 30;          // ... of the header: the count of its objects and two bytes more
  EXTENSION_HEAD = 46;       // ... of the header extension: a name, a number, the size of what follows
  MAX_OBJECTS = 4096;
  MAX_NAME_BYTES = 1024;     // the name of an attribute, as UTF-16 with its zero
  MAX_SHORT_VALUE = 65535;   // what a value of the extended content description may hold
  MAX_SCAN_TEXT = 1024 * 1024;  // a longer text is passed over by a reader that wants the text alone
  KIND_TEXT = 0;
  KIND_BYTES = 1;
  KIND_DWORD = 3;
  KIND_QWORD = 4;
  KIND_WORD = 5;
  PICTURE_NAME = 'WM/Picture';
  TRACK_NAME = 'WM/TrackNumber';
  OLD_TRACK_NAME = 'WM/Track';   // the track number counted from zero
  GUID_EXTENSION_RESERVED = 'ABD3D211-A9BA-11CF-8EE6-00C00C205365';

  { the texts of the content description and the fields they are }
  CD_FIELDS: array[0..4] of string = ('TITLE', 'ARTIST', 'COPYRIGHT', 'COMMENT', '');

type
  TAliasName = record
    Name: string;
    Text: Integer;
  end;

const
  { attributes that say what a text of the content description says, by
    their names in capitals }
  ALIASES: array[0..5] of TAliasName = (
    (Name: 'TITLE'; Text: 0), (Name: 'AUTHOR'; Text: 1), (Name: 'ARTIST'; Text: 1),
    (Name: 'COPYRIGHT'; Text: 2), (Name: 'DESCRIPTION'; Text: 3), (Name: 'COMMENT'; Text: 3));
type
  TNamePair = record
    Name, Field: string;
  end;

const
  NAMES: array[0..13] of TNamePair = (
    (Name: 'WM/AlbumTitle';              Field: 'ALBUM'),
    (Name: 'WM/AlbumArtist';             Field: 'ALBUMARTIST'),
    (Name: 'WM/Year';                    Field: 'DATE'),
    (Name: 'WM/TrackNumber';             Field: 'TRACKNUMBER'),
    (Name: 'WM/PartOfSet';               Field: 'DISCNUMBER'),
    (Name: 'WM/Genre';                   Field: 'GENRE'),
    (Name: 'WM/Composer';                Field: 'COMPOSER'),
    (Name: 'WM/Conductor';               Field: 'CONDUCTOR'),
    (Name: 'WM/Writer';                  Field: 'LYRICIST'),
    (Name: 'WM/Lyrics';                  Field: 'LYRICS'),
    (Name: 'WM/ContentGroupDescription'; Field: 'GROUPING'),
    (Name: 'WM/BeatsPerMinute';          Field: 'BPM'),
    (Name: 'WM/ISRC';                    Field: 'ISRC'),
    (Name: 'WM/EncodedBy';               Field: 'ENCODEDBY'));

function Mapped(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := True;
  for I := 0 to High(NAMES) do
    if SameText(NAMES[I].Name, AName) then
      Exit;
  Result := False;
end;

function WmaFieldName(const AName: string): string;
var
  I: Integer;
begin
  for I := 0 to High(NAMES) do
    if SameText(NAMES[I].Name, AName) then
      Exit(NAMES[I].Field);
  Result := UpperCase(Trim(AName));
end;

function WmaAttributeName(const AField: string): string;
var
  I: Integer;
begin
  for I := 0 to High(NAMES) do
    if SameText(NAMES[I].Field, AField) then
      Exit(NAMES[I].Name);
  // ReplayGain fields in small letters, as other programs write them
  if Pos('REPLAYGAIN_', UpperCase(AField)) = 1 then
    Result := LowerCase(AField)
  else
    Result := AField;
end;

function LE16(const B: TBytes; AAt: Integer): Word;
begin
  Result := Word(B[AAt]) or (Word(B[AAt + 1]) shl 8);
end;

function LE32(const B: TBytes; AAt: Integer): Cardinal;
begin
  Result := Cardinal(B[AAt]) or (Cardinal(B[AAt + 1]) shl 8) or (Cardinal(B[AAt + 2]) shl 16) or
            (Cardinal(B[AAt + 3]) shl 24);
end;

function LE64(const B: TBytes; AAt: Integer): QWord;
begin
  Result := QWord(LE32(B, AAt)) or (QWord(LE32(B, AAt + 4)) shl 32);
end;

procedure PutLE16(var B: TBytes; AAt: Integer; AValue: Word);
begin
  B[AAt]     := Byte(AValue);
  B[AAt + 1] := Byte(AValue shr 8);
end;

procedure PutLE32(var B: TBytes; AAt: Integer; AValue: Cardinal);
begin
  B[AAt]     := Byte(AValue);
  B[AAt + 1] := Byte(AValue shr 8);
  B[AAt + 2] := Byte(AValue shr 16);
  B[AAt + 3] := Byte(AValue shr 24);
end;

procedure PutLE64(var B: TBytes; AAt: Integer; AValue: QWord);
begin
  PutLE32(B, AAt, Cardinal(AValue and $FFFFFFFF));
  PutLE32(B, AAt + 4, Cardinal(AValue shr 32));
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

{ The bytes as a string, to keep them in a string list }
function RawText(const B: TBytes): RawByteString;
begin
  Result := '';
  if Length(B) > 0 then
    SetString(Result, PAnsiChar(@B[0]), Length(B));
end;

{ A string list in the order of its bytes (the usual order of a list
  compares by the language and may call different bytes equal) }
function CompareBytesOf(AList: TStringList; A, B: Integer): Integer;
begin
  Result := CompareStr(AList[A], AList[B]);
end;

type
  { A sorted list of field names that compares them as SameText does: the
    usual list asks the language rules of Windows for every comparison,
    which made a save of a header with thousands of fields take seconds }
  TWmaNameList = class(TStringList)
  protected
    function DoCompareText(const S1, S2: string): PtrInt; override;
  end;

function TWmaNameList.DoCompareText(const S1, S2: string): PtrInt;
begin
  Result := CompareText(S1, S2);
end;

{ What a picture is besides its bytes }
function CoverMetaOf(AImage: TImageElement): string;
begin
  Result := IntToStr(AImage.PictureType) + #0 + AImage.MIMEType + #0 + AImage.Description;
end;

function SameBytes(const A, B: TBytes): Boolean;begin
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

// The text of UTF-16 bytes, up to their first zero
function TextOfUtf16(const B: TBytes; AAt, ABytes: Integer): string;
var
  W: UnicodeString;
  N, I: Integer;
begin
  N := ABytes div 2;
  W := '';
  SetLength(W, N);
  for I := 0 to N - 1 do
  begin
    W[I + 1] := WideChar(Word(B[AAt + 2 * I]) or (Word(B[AAt + 2 * I + 1]) shl 8));
    if W[I + 1] = #0 then
    begin
      SetLength(W, I);
      Break;
    end;
  end;
  Result := UTF8Encode(W);
end;

// A text as UTF-16 bytes with the zero that ends it
function Utf16Of(const S: string): TBytes;
var
  W: UnicodeString;
  I: Integer;
begin
  W := UTF8Decode(S);
  Result := nil;
  SetLength(Result, 2 * (Length(W) + 1));
  for I := 1 to Length(W) do
  begin
    Result[2 * (I - 1)]     := Byte(Ord(W[I]));
    Result[2 * (I - 1) + 1] := Byte(Ord(W[I]) shr 8);
  end;
  Result[2 * Length(W)]     := 0;
  Result[2 * Length(W) + 1] := 0;
end;

function IsGuid(const AObj: TWmaObject; const AText: string): Boolean;
var
  G: TAsfGuid;
begin
  G := AsfGuid(AText);
  Result := CompareMem(@AObj.Guid[0], @G[0], 16);
end;

// The head of an object: its name and its size
function ObjectHead(const AText: string; ASize: Int64): TBytes;
var
  G: TAsfGuid;
begin
  Result := nil;
  SetLength(Result, OBJECT_HEAD);
  G := AsfGuid(AText);
  Move(G[0], Result[0], 16);
  PutLE64(Result, 16, QWord(ASize));
end;

// What a picture attribute holds: its kind, the size of the picture, the
// kind of file and a description as texts with their zeros, the picture
function SplitPicture(const AValue: TBytes; out AKind: Integer; out AMime, ADescription: string;
  out AAt, ASize: Integer): Boolean;
var
  P, Start: Integer;
  Said: Cardinal;

  function TextEnd: Boolean;
  begin
    Start := P;
    while (P + 1 < Length(AValue)) and ((AValue[P] <> 0) or (AValue[P + 1] <> 0)) do
      Inc(P, 2);
    Result := P + 1 < Length(AValue);
    if Result then
      Inc(P, 2);
  end;

begin
  Result := False;
  AKind := 0;
  AMime := '';
  ADescription := '';
  AAt := 0;
  ASize := 0;
  if Length(AValue) < 5 + 2 + 2 + 1 then
    Exit;
  AKind := AValue[0];
  Said := LE32(AValue, 1);
  P := 5;
  Start := 5;
  if not TextEnd then
    Exit;
  AMime := TextOfUtf16(AValue, Start, P - Start);
  if not TextEnd then
    Exit;
  ADescription := TextOfUtf16(AValue, Start, P - Start);
  if (Said = 0) or (Int64(Said) <> Int64(Length(AValue)) - P) then
    Exit;
  AAt := P;
  ASize := Integer(Said);
  Result := True;
end;

{ TWmaTagReader }

function TWmaTagReader.GetDuration: int64;
begin
  Result := fDurationMs;
end;

function TWmaTagReader.GetTags: TTags;
begin
  if not Assigned(fTags) then
    fTags := TVorbisTags.Create;
  Result := fTags;
end;

function TWmaTagReader.DumpInfo: TMediaProperty;
begin
  Result := fMediaProperty;
end;

function TWmaTagReader.isUpdateable: boolean;
begin
  Result := True;
end;

procedure TWmaTagReader.AddField(const AField, AValue: string);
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

// Bytes of the header; False when they do not lie inside it
function TWmaTagReader.Get(APos: Int64; ACount: Integer; out B: TBytes): boolean;
begin
  B := nil;
  Result := False;
  if (APos < 0) or (ACount < 0) or (APos > fHeaderSize - ACount) then
    Exit;
  SetLength(B, ACount);
  if ACount = 0 then
    Exit(True);
  fS.Position := APos;
  Result := fS.Read(B[0], ACount) = ACount;
end;

// The five texts: their lengths, then the texts
procedure TWmaTagReader.ParseContentDescription(const AObj: TWmaObject);
var
  Lens, B: TBytes;
  I: Integer;
  At, Sum: Int64;
begin
  fTagComplete := False;
  if not Get(AObj.Pos + OBJECT_HEAD, 10, Lens) then
    Exit;
  Sum := 0;
  for I := 0 to 4 do
    Inc(Sum, LE16(Lens, 2 * I));
  if Sum <> AObj.Size - OBJECT_HEAD - 10 then
    Exit;                                   // texts that end before or behind their object
  At := AObj.Pos + OBJECT_HEAD + 10;
  for I := 0 to 4 do
  begin
    if not Get(At, LE16(Lens, 2 * I), B) then
      Exit;
    fCdRaw[I] := B;
    fCdText[I] := TextOfUtf16(B, 0, Length(B));
    Inc(At, Length(B));
  end;
  fTagComplete := True;
end;

// What an attribute gives to the fields
procedure TWmaTagReader.TakeItem(var AItem: TWmaTagItem; const AValue: TBytes; AHasValue: Boolean; AStream: Word);
var
  Up, Mime, Description: string;
  Kind, At, Size, I: Integer;
  Number: QWord;
  Pic: TImageElement;
begin
  Up := UpperCase(AItem.Name);
  // an attribute of one stream is no tag of the file
  if AStream <> 0 then
    Exit;
  if (AItem.Kind = KIND_BYTES) and SameText(AItem.Name, PICTURE_NAME) then
  begin
    if (not AHasValue) or (not SplitPicture(AValue, Kind, Mime, Description, At, Size)) then
      Exit;                                 // no picture that can be shown: kept as it is
    AItem.IsCover := True;
    Pic := TImageElement.Create;
    try
      Pic.MIMEType := Mime;
      if Pic.MIMEType = '' then
        if (Size >= 4) and (AValue[At] = $89) and (AValue[At + 1] = Ord('P')) then
          Pic.MIMEType := 'image/png'
        else
          Pic.MIMEType := 'image/jpeg';
      Pic.Description := Description;
      Pic.PictureType := Kind;
      Pic.Image.WriteBuffer(AValue[At], Size);
      Pic.Image.Position := 0;
    except
      Pic.Free;
      raise;
    end;
    fTags.AddImage(Pic);                    // the tags own it from here on
    SetLength(fCoverMeta, Length(fCoverMeta) + 1);
    fCoverMeta[High(fCoverMeta)] := CoverMetaOf(Pic);
    SetLength(fCovers, Length(fCovers) + 1);
    fCovers[High(fCovers)] := Copy(AValue, At, Size);
    Exit;
  end;
  if not AHasValue then
    Exit;
  // an attribute that names a text of the content description: shown only
  // where that text is empty (decided when the whole header is read)
  for I := 0 to High(ALIASES) do
    if Up = ALIASES[I].Name then
    begin
      AItem.Alias := ALIASES[I].Text + 1;
      if AItem.Kind = KIND_TEXT then
        AItem.Value := TextOfUtf16(AValue, 0, Length(AValue));
      Exit;
    end;
  case AItem.Kind of
    KIND_TEXT:
      begin
        AItem.Value := TextOfUtf16(AValue, 0, Length(AValue));
        // the track number counted from zero, as text
        if SameText(AItem.Name, OLD_TRACK_NAME) then
        begin
          I := StrToIntDef(Trim(AItem.Value), -1);
          if (I < 0) or (I >= High(Integer)) then
            Exit;
          AItem.Value := IntToStr(I + 1);
          AItem.OldTrack := True;
        end;
      end;
    KIND_DWORD, KIND_QWORD, KIND_WORD:
      begin
        // a number is a field only where its name is one of the known ones
        if not (Mapped(AItem.Name) or SameText(AItem.Name, OLD_TRACK_NAME)) then
          Exit;
        if (AItem.Kind = KIND_DWORD) and (Length(AValue) = 4) then
          Number := LE32(AValue, 0)
        else if (AItem.Kind = KIND_QWORD) and (Length(AValue) = 8) then
          Number := LE64(AValue, 0)
        else if (AItem.Kind = KIND_WORD) and (Length(AValue) = 2) then
          Number := LE16(AValue, 0)
        else
          Exit;
        if SameText(AItem.Name, OLD_TRACK_NAME) then
        begin
          if Number = High(QWord) then
            Exit;
          Inc(Number);
          AItem.OldTrack := True;
        end;
        AItem.Value := IntToStr(Number);
      end;
  else
    Exit;
  end;
  if AItem.Value = '' then
    Exit;
  if SameText(AItem.Name, OLD_TRACK_NAME) then
    AItem.Field := 'TRACKNUMBER'
  else
    AItem.Field := WmaFieldName(AItem.Name);
  AItem.Shown := AItem.Field <> '';
end;

// The attributes of the extended content description (a name, a kind, a
// value of at most 65535 bytes) or of the metadata library (a language, a
// stream, then the same with a value of any length)
procedure TWmaTagReader.ParseAttributes(const AObj: TWmaObject; ALib: Boolean);
var
  B, Head, Value: TBytes;
  Count, I, NameLen, HeadLen, RecLen: Integer;
  ValueLen: Int64;
  At, Stop: Int64;
  Item: TWmaTagItem;
  Stream: Word;
  Wanted, TextOnly_: Boolean;
  Filled: Integer;
begin
  fTagComplete := False;
  TextOnly_ := TagReadTextOnly;
  Stop := AObj.Pos + AObj.Size;
  At := AObj.Pos + OBJECT_HEAD;
  if (Stop - At < 2) or not Get(At, 2, B) then
    Exit;
  Count := LE16(B, 0);
  Inc(At, 2);
  // room for every attribute the object says it holds, at once (one at a
  // time, the list would be copied for every attribute)
  Filled := Length(fItems);
  SetLength(fItems, Filled + Count);
  try
  for I := 1 to Count do
  begin
    Item := Default(TWmaTagItem);
    Item.InLib := ALib;
    Stream := 0;
    if ALib then
    begin
      // language, stream, the length of the name, the kind, the length of the value; name; value
      if (Stop - At < 12) or not Get(At, 12, Head) then
        Exit;
      Item.Lang := LE16(Head, 0);
      Stream := LE16(Head, 2);
      NameLen := LE16(Head, 4);
      Item.Kind := LE16(Head, 6);
      ValueLen := LE32(Head, 8);
      HeadLen := 12 + NameLen;
    end
    else
    begin
      // the length of the name; name; the kind, the length of the value; value
      if (Stop - At < 2) or not Get(At, 2, Head) then
        Exit;
      NameLen := LE16(Head, 0);
      if (Stop - At < 2 + NameLen + 4) or not Get(At + 2 + NameLen, 4, B) then
        Exit;
      Item.Kind := LE16(B, 0);
      ValueLen := LE16(B, 2);
      HeadLen := 2 + NameLen + 4;
    end;
    if (NameLen < 2) or (NameLen > MAX_NAME_BYTES) or Odd(NameLen) then
      Exit;                                 // no name
    if ValueLen > Stop - At - HeadLen then
      Exit;                                 // a value larger than what is left
    if ALib then
    begin
      if not Get(At + 12, NameLen, B) then
        Exit;
    end
    else if not Get(At + 2, NameLen, B) then
      Exit;
    Item.Name := TextOfUtf16(B, 0, NameLen);
    if Item.Name = '' then
      Exit;

    // a reader that wants the text alone leaves the other values in the file
    Wanted := ValueLen <= WmaTagMaxBytes;
    if TextOnly_ then
      Wanted := (Item.Kind <> KIND_BYTES) and (ValueLen <= MAX_SCAN_TEXT);
    Value := nil;
    if Wanted then
    begin
      RecLen := HeadLen + Integer(ValueLen);
      if not Get(At, RecLen, Item.Raw) then
        Exit;
      Value := Copy(Item.Raw, HeadLen, Integer(ValueLen));
    end;
    TakeItem(Item, Value, Wanted, Stream);
    fItems[Filled] := Item;
    Inc(Filled);
    At := At + HeadLen + ValueLen;
  end;
  // every attribute read, and nothing left between the last one and the end
  fTagComplete := At = Stop;
  finally
    SetLength(fItems, Filled);
  end;
end;

// The objects of the header one after the other, and those inside the
// header extension
procedure TWmaTagReader.ParseHeader;
var
  B: TBytes;
  Count, I, K: Integer;
  At, Stop, Said: Int64;
  Obj: TWmaObject;
  Whole, Good: Boolean;

  // An object at At that ends no later than ALimit
  function TakeObject(ALimit: Int64): Boolean;
  begin
    Result := False;
    if (ALimit - At < OBJECT_HEAD) or not Get(At, OBJECT_HEAD, B) then
      Exit;
    Obj := Default(TWmaObject);
    Move(B[0], Obj.Guid[0], 16);
    Obj.Pos := At;
    if LE64(B, 16) > QWord(High(Int64)) then
      Exit;
    Obj.Size := Int64(LE64(B, 16));
    Result := (Obj.Size >= OBJECT_HEAD) and (Obj.Size <= ALimit - At);
  end;

begin
  Obj := Default(TWmaObject);
  fTop := nil;
  fKids := nil;
  fCdIx := -1;
  fEcdIx := -1;
  fExtIx := -1;
  fFpIx := -1;
  fLibIx := -1;
  Whole := False;
  if not Get(0, HEADER_HEAD, B) then
    Exit;
  Count := Integer(LE32(B, 24) and $7FFFFFFF);
  At := HEADER_HEAD;
  Whole := Count <= MAX_OBJECTS;
  if Whole then
    for I := 1 to Count do
    begin
      if not TakeObject(fHeaderSize) then
      begin
        Whole := False;
        Break;
      end;
      SetLength(fTop, Length(fTop) + 1);
      fTop[High(fTop)] := Obj;
      K := High(fTop);
      if IsGuid(Obj, ASF_GUID_CONTENT_DESCRIPTION) then
      begin
        if fCdIx >= 0 then Whole := False else fCdIx := K;
      end
      else if IsGuid(Obj, ASF_GUID_EXTENDED_CONTENT) then
      begin
        if fEcdIx >= 0 then Whole := False else fEcdIx := K;
      end
      else if IsGuid(Obj, ASF_GUID_HEADER_EXTENSION) then
      begin
        if fExtIx >= 0 then Whole := False else fExtIx := K;
      end
      else if IsGuid(Obj, ASF_GUID_FILE_PROPERTIES) then
      begin
        if fFpIx >= 0 then Whole := False else fFpIx := K;
      end
      else if IsGuid(Obj, ASF_GUID_METADATA_LIBRARY) then
        Whole := False;                     // its place is the header extension
      At := At + Obj.Size;
    end;
  if At <> fHeaderSize then
    Whole := False;
  // the file size is named in the file properties: eight bytes at 40
  if (fFpIx < 0) or (fTop[fFpIx].Size < 48) then
    Whole := False;

  // inside the header extension
  if fExtIx >= 0 then
  begin
    Good := (fTop[fExtIx].Size >= EXTENSION_HEAD) and Get(fTop[fExtIx].Pos, EXTENSION_HEAD, B);
    if Good then
    begin
      Said := LE32(B, 42);
      Good := Said = fTop[fExtIx].Size - EXTENSION_HEAD;
    end;
    if Good then
    begin
      At := fTop[fExtIx].Pos + EXTENSION_HEAD;
      Stop := fTop[fExtIx].Pos + fTop[fExtIx].Size;
      while At < Stop do
      begin
        if (Length(fKids) >= MAX_OBJECTS) or not TakeObject(Stop) then
        begin
          Good := False;
          Break;
        end;
        SetLength(fKids, Length(fKids) + 1);
        fKids[High(fKids)] := Obj;
        if IsGuid(Obj, ASF_GUID_METADATA_LIBRARY) then
        begin
          if fLibIx >= 0 then Good := False else fLibIx := High(fKids);
        end
        else if IsGuid(Obj, ASF_GUID_CONTENT_DESCRIPTION) or IsGuid(Obj, ASF_GUID_EXTENDED_CONTENT) then
          Good := False;                    // their place is the header itself
        At := At + Obj.Size;
      end;
    end;
    if not Good then
      Whole := False;
  end;

  // the tags, each object for itself: one that makes no sense still leaves
  // the fields of the others to be shown
  Good := True;
  if fCdIx >= 0 then
  begin
    ParseContentDescription(fTop[fCdIx]);
    Good := Good and fTagComplete;
  end;
  if fEcdIx >= 0 then
  begin
    ParseAttributes(fTop[fEcdIx], False);
    Good := Good and fTagComplete;
  end;
  if fLibIx >= 0 then
  begin
    ParseAttributes(fKids[fLibIx], True);
    Good := Good and fTagComplete;
  end;
  fTagComplete := Whole and Good;
end;

// The fields of the tags as a sorted list: name, a zero byte, value
function TWmaTagReader.FieldList: TStringList;
var
  I: Integer;
  Fr: TFrameElement;
begin
  Result := TStringList.Create;
  try
    Result.CaseSensitive := True;
    for I := 0 to fTags.Count - 1 do
    begin
      Fr := fTags.Frames[I];
      if Assigned(Fr) and (not (Fr is TImageElement)) and (Fr.AsString <> '') then
        Result.Add(UpperCase(Trim(Fr.ID)) + #1 + Fr.AsString);
    end;
    // in the order of the bytes: two lists sorted so are the same when their
    // texts are
    Result.CustomSort(@CompareBytesOf);
  except
    FreeAndNil(Result);
    raise;
  end;
end;

function TWmaTagReader.LoadFromFile(const AFileName: Tfilename): boolean;
var
  F: TStream;
  A: TAsfReader;
  Mem: TMemoryStream;
  I, N: Integer;
  Fr: TFrameElement;
  HaveTrack: Boolean;
begin
  inherited LoadFromFile(AFileName);
  Result         := False;
  fMediaProperty := Default(TMediaProperty);
  fDurationMs    := 0;
  fItems         := nil;
  fCovers        := nil;
  fCoverMeta     := nil;
  fHeader        := nil;
  fHeaderSize    := 0;
  fFileSize      := 0;
  fProtected     := False;
  fLoaded        := nil;
  fTagComplete   := False;
  for I := 0 to 4 do
  begin
    fCdRaw[I] := nil;
    fCdText[I] := '';
  end;
  if Assigned(fTags) then
    FreeAndNil(fTags);
  fTags := TVorbisTags.Create;

  F := nil;
  Mem := nil;
  try
    try
      F := AuOpenFile(FileName, fmOpenRead or fmShareDenyNone);
      fFileSize := F.Size;
      // what the file is: one that is no ASF file has no tags of this kind
      A := TAsfReader.Create(F, False);
      try
        fHeaderSize  := A.HeaderSize;
        fProtected   := A.Protected_;
        fPacketSize  := A.PacketSize;
        fPacketCount := A.PacketCount;
        fDataStart   := A.DataStart;
        fDataEnd     := A.DataEnd;
        fFormatTag   := A.Audio.FormatTag;
        if A.Audio.StreamNumber <> 0 then
        begin
          fMediaProperty.Channels    := A.Audio.Channels;
          fMediaProperty.ChannelMode := DecodeChannelNumber(A.Audio.Channels);
          fMediaProperty.Sampling    := A.Audio.SampleRate;
          // only the lossless kind has a bit depth
          if A.Audio.FormatTag = ASF_TAG_WMA_LOSSLESS then
            fMediaProperty.BitDepth  := A.Audio.BitsPerSample;
          fMediaProperty.BitRate     := Integer((Int64(A.Audio.AvgBytesPerSec) * 8 + 500) div 1000);
        end;
        // the header may say a millisecond less than the sound lasts, which
        // would show a whole second less: to the nearest hundredth
        fDurationMs := ((A.Duration100ns div 10000 + 5) div 10) * 10;
      finally
        A.Free;
      end;

      // The header: whole in memory where it may be saved, else read from
      // the file piece by piece (a reader that wants the text alone)
      fS := F;
      if (not TagReadTextOnly) and (fHeaderSize <= WmaTagMaxBytes) then
      begin
        SetLength(fHeader, fHeaderSize);
        F.Position := 0;
        if F.Read(fHeader[0], fHeaderSize) <> fHeaderSize then
          Exit;
        // a stream over the bytes themselves: no second copy of the header
        Mem := TBytesStream.Create(fHeader);
        fS := Mem;
      end;
      try
        ParseHeader;
      finally
        fS := nil;
        FreeAndNil(Mem);
      end;
      if Length(fHeader) = 0 then
        fTagComplete := False;

      // the track number counted from zero is a field only in a file
      // without the usual one
      HaveTrack := False;
      for I := 0 to High(fItems) do
        if fItems[I].Shown and SameText(fItems[I].Name, TRACK_NAME) then
          HaveTrack := True;
      if HaveTrack then
        for I := 0 to High(fItems) do
          if fItems[I].Shown and SameText(fItems[I].Name, OLD_TRACK_NAME) then
          begin
            fItems[I].Shown := False;
            fItems[I].Field := '';
          end;
      // an attribute that names a text of the content description stands in
      // for it where the content description says nothing
      for I := 0 to High(fItems) do
        if (fItems[I].Alias > 0) and (fItems[I].Value <> '') and (fCdText[fItems[I].Alias - 1] = '') then
        begin
          fItems[I].Field := CD_FIELDS[fItems[I].Alias - 1];
          fItems[I].Shown := True;
        end;
      // the fields: those of the content description, then the attributes
      for I := 0 to 4 do
        AddField(CD_FIELDS[I], fCdText[I]);
      for I := 0 to High(fItems) do
        if fItems[I].Shown then
          AddField(fItems[I].Field, fItems[I].Value);

      SetLength(fLoaded, fTags.Count);
      N := 0;
      for I := 0 to fTags.Count - 1 do
      begin
        Fr := fTags.Frames[I];
        if Assigned(Fr) and (not (Fr is TImageElement)) and (Fr.AsString <> '') then
        begin
          fLoaded[N] := UpperCase(Trim(Fr.ID)) + #0 + Fr.AsString;
          Inc(N);
        end;
      end;
      SetLength(fLoaded, N);

      Result := True;
    except
      on E: Exception do
        Result := False;
    end;
  finally
    Mem.Free;
    F.Free;
  end;
end;

// The values the tags hold for AField now, in their order
function TWmaTagReader.FieldValues(const AField: string): TStringList;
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

// The values of AField as the one text the content description holds
function TWmaTagReader.JoinedValue(const AField: string): string;
var
  L: TStringList;
  I: Integer;
begin
  Result := '';
  L := FieldValues(AField);
  try
    for I := 0 to L.Count - 1 do
    begin
      if I > 0 then
        Result := Result + '; ';
      Result := Result + L[I];
    end;
  finally
    L.Free;
  end;
end;

// True when the values of AField are not the ones that were read
function TWmaTagReader.Edited(const AField: string): boolean;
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
function TWmaTagReader.CoversChanged: boolean;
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
    if (I > High(fCoverMeta)) or (CoverMetaOf(fTags.Images[I]) <> fCoverMeta[I]) then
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

function TWmaTagReader.SaveToFile(const AFileName: Tfilename): boolean;
const
  CHUNK = 1024 * 1024;
var
  ExtOut, LibOut, NewTop, NewKids, Head, One, BufA, BufB, CdNew: TBytes;
  ExtCount, LibCount, NewCount, FpAt, ExtLen, LibLen: Integer;
  Done, Kept, Hidden, Seen, OldMap, NowMap: TStringList;
  OldJoin, NowJoin: TWmaTexts;
  AliasEdited: array[0..4] of Boolean;
  K, I, J: Integer;
  Now_, Want, Got: TStringList;
  Field: string;
  Same, NewCovers, CoverDone, Fits, TrackEdited, CdEdited, CdAny, HadExt, HadLib: Boolean;
  F: TFrameElement;
  Src, Dst: TStream;
  Left, NewSize: Int64;
  N: Integer;
  A: TAsfReader;
  Check: TWmaTagReader;
  Second: TAsfGuid;
  SavedTextOnly: Boolean;

  // Bytes behind the ALen used of ABuf, which grows by half its size at a
  // time (one copy of everything for each attribute was slow with many)
  procedure AddOut(var ABuf: TBytes; var ALen: Integer; const ASrc: TBytes);
  begin
    if Length(ASrc) = 0 then
      Exit;
    if ALen + Length(ASrc) > Length(ABuf) then
      SetLength(ABuf, ALen + Length(ASrc) + Length(ABuf) div 2 + 4096);
    Move(ASrc[0], ABuf[ALen], Length(ASrc));
    Inc(ALen, Length(ASrc));
  end;

  // An attribute: into the extended content description when its value fits
  // there and ALib does not ask for the metadata library
  procedure AddItem(const AName: string; AKind: Word; const AValue: TBytes; ALib: Boolean; ALang: Word = 0);
  var
    Nm, Rec: TBytes;
  begin
    Nm := Utf16Of(AName);
    if (AName = '') or (Length(Nm) > MAX_NAME_BYTES) then
    begin
      Fits := False;                        // it cannot be stored: nothing is saved
      Exit;
    end;
    Rec := nil;
    if ALib or (ALang <> 0) or (Length(AValue) > MAX_SHORT_VALUE) then
    begin
      SetLength(Rec, 12);
      PutLE16(Rec, 0, ALang);
      PutLE16(Rec, 2, 0);
      PutLE16(Rec, 4, Length(Nm));
      PutLE16(Rec, 6, AKind);
      PutLE32(Rec, 8, Length(AValue));
      Append(Rec, Nm);
      Append(Rec, AValue);
      AddOut(LibOut, LibLen, Rec);
      Inc(LibCount);
    end
    else
    begin
      SetLength(Rec, 2);
      PutLE16(Rec, 0, Length(Nm));
      Append(Rec, Nm);
      SetLength(Rec, Length(Rec) + 4);
      PutLE16(Rec, Length(Rec) - 4, AKind);
      PutLE16(Rec, Length(Rec) - 2, Length(AValue));
      Append(Rec, AValue);
      AddOut(ExtOut, ExtLen, Rec);
      Inc(ExtCount);
    end;
  end;

  // An attribute of the file as it was
  procedure KeepItem(AIndex: Integer);
  begin
    if Length(fItems[AIndex].Raw) = 0 then
    begin
      Fits := False;
      Exit;
    end;
    // an attribute no field shows: the read-back must find it again
    if (not fItems[AIndex].Shown) and (not fItems[AIndex].IsCover) then
      Hidden.Add(RawText(fItems[AIndex].Raw));
    if fItems[AIndex].InLib then
    begin
      AddOut(LibOut, LibLen, fItems[AIndex].Raw);
      Inc(LibCount);
    end
    else
    begin
      AddOut(ExtOut, ExtLen, fItems[AIndex].Raw);
      Inc(ExtCount);
    end;
  end;

  // The values of AField, each an attribute; AOld: an attribute of the file
  // the field came from, whose name and place are kept
  procedure WriteField(const AField: string; AValues: TStringList; AOld: Integer);
  var
    M, L: Integer;
    Name: string;
    Lib: Boolean;
    Langs: array of Word;
  begin
    // the languages of the attributes the values came from, in their order:
    // the n-th value keeps the language of the n-th
    Langs := nil;
    if AOld >= 0 then
      for M := AOld to High(fItems) do
        if fItems[M].Shown and SameText(fItems[M].Field, AField) then
        begin
          SetLength(Langs, Length(Langs) + 1);
          Langs[High(Langs)] := fItems[M].Lang;
        end;
    Name := WmaAttributeName(AField);
    Lib := False;
    if AOld >= 0 then
    begin
      Lib := fItems[AOld].InLib;
      // (the track number counted from zero is written as the usual one)
      if not SameText(fItems[AOld].Name, OLD_TRACK_NAME) then
        Name := fItems[AOld].Name;
    end;
    for M := 0 to AValues.Count - 1 do
    begin
      L := 0;
      if M <= High(Langs) then
        L := Langs[M];
      AddItem(Name, KIND_TEXT, Utf16Of(AValues[M]), Lib, L);
    end;
  end;

  // The pictures of the tags, each an attribute
  procedure WriteCovers;
  var
    M, Kind: Integer;
    PicStream: TStream;
    V, T: TBytes;
    Values: array of TBytes;
    InLib: Boolean;
  begin
    // a picture too large for the extended content description goes into the
    // metadata library; then all of them do, so they are read back in their
    // order
    Values := nil;
    InLib := False;
    for M := 0 to fTags.ImageCount - 1 do
    begin
      if fTags.Images[M] = nil then
        Continue;
      PicStream := fTags.Images[M].Image;
      if (PicStream = nil) or (PicStream.Size = 0) then
        Continue;
      Kind := fTags.Images[M].PictureType;
      if (Kind < 0) or (Kind > 255) then
        Kind := 0;
      // its kind, its size, the kind of file, a description, the picture
      V := nil;
      SetLength(V, 5);
      V[0] := Kind;
      PutLE32(V, 1, PicStream.Size);
      if fTags.Images[M].MIMEType <> '' then
        Append(V, Utf16Of(fTags.Images[M].MIMEType))
      else
        Append(V, Utf16Of('image/jpeg'));
      Append(V, Utf16Of(fTags.Images[M].Description));
      T := nil;
      SetLength(T, PicStream.Size);
      PicStream.Position := 0;
      PicStream.ReadBuffer(T[0], PicStream.Size);
      PicStream.Position := 0;
      Append(V, T);
      if Length(V) > MAX_SHORT_VALUE then
        InLib := True;
      SetLength(Values, Length(Values) + 1);
      Values[High(Values)] := V;
    end;
    for M := 0 to High(Values) do
      AddItem(PICTURE_NAME, KIND_BYTES, Values[M], InLib);
  end;

  // The values of the fields, each field's joined by zero bytes, into AMap
  // (sorted: field -> index into AJoin)
  procedure Join(AMap: TStringList; var AJoin: TWmaTexts; var ACount: Integer; const AField, AValue: string);
  var
    X: Integer;
  begin
    if AMap.Find(AField, X) then
    begin
      X := PtrInt(AMap.Objects[X]);
      AJoin[X] := AJoin[X] + #0 + AValue;
    end
    else
    begin
      AJoin[ACount] := AValue;
      AMap.AddObject(AField, TObject(PtrInt(ACount)));
      Inc(ACount);
    end;
  end;

  function Joined(AMap: TStringList; const AJoin: TWmaTexts; const AField: string): string;
  var
    X: Integer;
  begin
    if AMap.Find(AField, X) then
      Result := AJoin[PtrInt(AMap.Objects[X])]
    else
      Result := '';
  end;

  function NewSorted: TStringList;
  begin
    Result := TWmaNameList.Create;
    Result.CaseSensitive := False;
    Result.Sorted := True;
    Result.Duplicates := dupIgnore;
  end;

  function OldObject(const AObj: TWmaObject): TBytes;
  begin
    Result := Copy(fHeader, AObj.Pos, AObj.Size);
  end;

  // The content description with the texts as they are now
  function MakeContentDescription: TBytes;
  var
    M: Integer;
    Texts: array[0..4] of TBytes;
    Body: TBytes;
    S: string;
  begin
    Body := nil;
    SetLength(Body, 10);
    for M := 0 to 4 do
    begin
      Texts[M] := fCdRaw[M];
      if (CD_FIELDS[M] <> '') and Edited(CD_FIELDS[M]) then
      begin
        S := JoinedValue(CD_FIELDS[M]);
        if S = '' then
          Texts[M] := nil
        else
          Texts[M] := Utf16Of(S);
      end;
      if Length(Texts[M]) > MAX_SHORT_VALUE then
      begin
        Fits := False;
        Texts[M] := nil;
      end;
      PutLE16(Body, 2 * M, Length(Texts[M]));
    end;
    for M := 0 to 4 do
      Append(Body, Texts[M]);
    Result := ObjectHead(ASF_GUID_CONTENT_DESCRIPTION, OBJECT_HEAD + Length(Body));
    Append(Result, Body);
  end;

  // The attributes as an object of the header
  function MakeAttributes(const AGuid: string; ACount: Integer; const ARecords: TBytes): TBytes;
  var
    C: TBytes;
  begin
    Result := ObjectHead(AGuid, OBJECT_HEAD + 2 + Length(ARecords));
    C := nil;
    SetLength(C, 2);
    PutLE16(C, 0, ACount);
    Append(Result, C);
    Append(Result, ARecords);
  end;

  // The header extension with what lies inside it
  function MakeExtension(const AHead, AKids: TBytes): TBytes;
  begin
    Result := Copy(AHead, 0, EXTENSION_HEAD);
    PutLE64(Result, 16, EXTENSION_HEAD + Length(AKids));
    PutLE32(Result, 42, Length(AKids));
    Append(Result, AKids);
  end;

  procedure AddTop(const AObject: TBytes);
  begin
    Append(NewTop, AObject);
    Inc(NewCount);
  end;

begin
  Result := False;
  // What was not read to its end is never written back
  if (not fTagComplete) or FLoadFailed or (not Assigned(fTags)) or (Length(fHeader) = 0) or fProtected then
    Exit;

  ExtOut := nil;
  LibOut := nil;
  ExtLen := 0;
  LibLen := 0;
  ExtCount := 0;
  LibCount := 0;
  Fits  := True;
  Src   := nil;
  Dst   := nil;
  Want  := nil;
  Hidden := nil;
  Seen  := nil;
  OldMap := nil;
  NowMap := nil;
  try
  try
    Hidden := TStringList.Create;
    Done := NewSorted;
    Kept := NewSorted;
    OldMap := NewSorted;
    NowMap := NewSorted;
    try
      NewCovers := CoversChanged;
      CoverDone := False;
      TrackEdited := Edited('TRACKNUMBER');
      for I := 0 to 4 do
        AliasEdited[I] := (CD_FIELDS[I] <> '') and Edited(CD_FIELDS[I]);
      // the values each field had and has, in one walk each: a field is
      // edited when they differ
      OldJoin := nil;
      NowJoin := nil;
      SetLength(OldJoin, Length(fItems) + 1);
      J := 0;
      for I := 0 to High(fItems) do
        if fItems[I].Shown then
          Join(OldMap, OldJoin, J, fItems[I].Field, fItems[I].Value);
      SetLength(NowJoin, fTags.Count + 1);
      J := 0;
      for I := 0 to fTags.Count - 1 do
      begin
        F := fTags.Frames[I];
        if Assigned(F) and (not (F is TImageElement)) and (Trim(F.ID) <> '') and (F.AsString <> '') then
          Join(NowMap, NowJoin, J, Trim(F.ID), F.AsString);
      end;
      // the fields of the content description are written there
      for I := 0 to 3 do
        Done.Add(CD_FIELDS[I]);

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

        // an attribute that names a text of the content description: as it
        // was while that field is not edited. When it is, the attribute goes
        // only where it said what the field said - it stood in for the empty
        // content description, or it is a copy of its text; one with a value
        // of its own stays
        if fItems[K].Alias > 0 then
        begin
          if (not AliasEdited[fItems[K].Alias - 1]) or
             not (fItems[K].Shown or ((fItems[K].Kind = KIND_TEXT) and
                  (fItems[K].Value = fCdText[fItems[K].Alias - 1]))) then
            KeepItem(K);
          Continue;
        end;

        // an attribute no field shows: always as it was - but the track
        // number counted from zero goes when the track number is edited
        if not fItems[K].Shown then
        begin
          if not (TrackEdited and fItems[K].OldTrack) then
            KeepItem(K);
          Continue;
        end;
        Field := fItems[K].Field;
        if Kept.IndexOf(Field) >= 0 then
        begin
          KeepItem(K);                      // its field was not edited
          Continue;
        end;
        if Done.IndexOf(Field) >= 0 then
          Continue;                         // written with the first attribute of its field

        // the values the file had for this field, over all its attributes,
        // against those it has now
        Same := Joined(OldMap, OldJoin, Field) = Joined(NowMap, NowJoin, Field);
        Now_ := nil;
        if not Same then
          Now_ := FieldValues(Field);
        try
          if Same then
          begin
            // not edited: every attribute of the field byte for byte, each
            // in its own place
            Kept.Add(Field);
            KeepItem(K);
          end
          else
          begin
            WriteField(Field, Now_, K);
            Done.Add(Field);
          end;
        finally
          Now_.Free;
        end;
      end;

      // fields the file did not have
      Done.AddStrings(Kept);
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
      NowMap.Free;
      OldMap.Free;
      Kept.Free;
      Done.Free;
    end;
    SetLength(ExtOut, ExtLen);
    SetLength(LibOut, LibLen);
    if (not Fits) or (ExtCount > 65535) or (LibCount > 65535) then
      Exit;

    // The header anew: every object in its place, the three of the tags as
    // they are now
    CdEdited := False;
    CdAny := False;
    for I := 0 to 3 do
    begin
      if Edited(CD_FIELDS[I]) then
        CdEdited := True;
      if JoinedValue(CD_FIELDS[I]) <> '' then
        CdAny := True;
    end;
    CdNew := nil;
    if CdEdited then
      CdNew := MakeContentDescription;
    if not Fits then
      Exit;

    // an object of the tags that this save empties is left out; one that
    // was empty stays
    HadExt := False;
    HadLib := False;
    for I := 0 to High(fItems) do
      if fItems[I].InLib then HadLib := True else HadExt := True;

    NewTop := nil;
    NewCount := 0;
    FpAt := -1;
    for I := 0 to High(fTop) do
      if (I = fCdIx) and CdEdited then
      begin
        if CdAny or (Length(fCdRaw[4]) > 0) then
          AddTop(CdNew);
      end
      else if I = fEcdIx then
      begin
        if (ExtCount > 0) or not HadExt then
          AddTop(MakeAttributes(ASF_GUID_EXTENDED_CONTENT, ExtCount, ExtOut));
      end
      else if I = fExtIx then
      begin
        NewKids := nil;
        for K := 0 to High(fKids) do
          if K = fLibIx then
          begin
            if (LibCount > 0) or not HadLib then
              Append(NewKids, MakeAttributes(ASF_GUID_METADATA_LIBRARY, LibCount, LibOut));
          end
          else
            Append(NewKids, OldObject(fKids[K]));
        if (fLibIx < 0) and (LibCount > 0) then
          Append(NewKids, MakeAttributes(ASF_GUID_METADATA_LIBRARY, LibCount, LibOut));
        AddTop(MakeExtension(OldObject(fTop[I]), NewKids));
      end
      else
      begin
        if I = fFpIx then
          FpAt := Length(NewTop);
        AddTop(OldObject(fTop[I]));
      end;
    // objects the file did not have
    if (fCdIx < 0) and CdEdited and CdAny then
      AddTop(CdNew);
    if (fEcdIx < 0) and (ExtCount > 0) then
      AddTop(MakeAttributes(ASF_GUID_EXTENDED_CONTENT, ExtCount, ExtOut));
    if (fExtIx < 0) and (LibCount > 0) then
    begin
      // a header extension: its name, a second name and the number 6 as
      // every file has them
      One := ObjectHead(ASF_GUID_HEADER_EXTENSION, EXTENSION_HEAD);
      SetLength(One, EXTENSION_HEAD);
      Second := AsfGuid(GUID_EXTENSION_RESERVED);
      Move(Second[0], One[OBJECT_HEAD], 16);
      PutLE16(One, 40, 6);
      PutLE32(One, 42, 0);
      AddTop(MakeExtension(One, MakeAttributes(ASF_GUID_METADATA_LIBRARY, LibCount, LibOut)));
    end;
    if FpAt < 0 then
      Exit;

    Head := Copy(fHeader, 0, HEADER_HEAD);
    PutLE64(Head, 16, HEADER_HEAD + Length(NewTop));
    PutLE32(Head, 24, NewCount);
    Append(Head, NewTop);
    if Length(Head) > WmaTagMaxBytes then
      Exit;
    NewSize := fFileSize - fHeaderSize + Length(Head);
    // the file size the file properties name - where they named the old one
    if LE64(Head, HEADER_HEAD + FpAt + 40) = QWord(fFileSize) then
      PutLE64(Head, HEADER_HEAD + FpAt + 40, QWord(NewSize));

    // what the new file must show when it is read back: the content
    // description holds one text a field
    Want := FieldList;
    for I := Want.Count - 1 downto 0 do
      for K := 0 to 3 do
        if (Pos(CD_FIELDS[K] + #1, Want[I]) = 1) and Edited(CD_FIELDS[K]) then
        begin
          Want.Delete(I);
          Break;
        end;
    for K := 0 to 3 do
      if Edited(CD_FIELDS[K]) and (JoinedValue(CD_FIELDS[K]) <> '') then
        Want.Add(CD_FIELDS[K] + #1 + JoinedValue(CD_FIELDS[K]));
    Want.Sort;

    // The new file: the new header, then the old file from the end of its header
    BufA := nil;
    BufB := nil;
    SetLength(BufA, CHUNK);
    SetLength(BufB, CHUNK);
    Src := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
    if Src.Size <> fFileSize then
      Exit;                                 // not the file that was read
    One := nil;
    SetLength(One, fHeaderSize);
    Src.Position := 0;
    if (Src.Read(One[0], fHeaderSize) <> fHeaderSize) or not SameBytes(One, fHeader) then
      Exit;
    Dst := AuOpenFile(AFileName, fmCreate);
    if Dst.Write(Head[0], Length(Head)) <> Length(Head) then
      Exit;
    Left := fFileSize - fHeaderSize;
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
    FreeAndNil(Dst);

    // The check: as long as it must be, and everything behind the header as
    // in the old file
    Dst := AuOpenFile(AFileName, fmOpenRead or fmShareDenyWrite);
    if Dst.Size <> NewSize then
      Exit;
    Left := fFileSize - fHeaderSize;
    Src.Position := fHeaderSize;
    Dst.Position := Length(Head);
    while Left > 0 do
    begin
      N := CHUNK;
      if N > Left then N := Integer(Left);
      if (Src.Read(BufA[0], N) <> N) or (Dst.Read(BufB[0], N) <> N) or (not CompareMem(@BufA[0], @BufB[0], N)) then
        Exit;
      Dec(Left, N);
    end;
    // ... an ASF file with the packets and the sound format of the old one
    A := TAsfReader.Create(Dst, False);
    try
      if (A.HeaderSize <> Length(Head)) or (A.PacketSize <> fPacketSize) or (A.PacketCount <> fPacketCount) or
         (A.DataStart - A.HeaderSize <> fDataStart - fHeaderSize) or
         (A.DataEnd - A.HeaderSize <> fDataEnd - fHeaderSize) or (A.Audio.FormatTag <> fFormatTag) or
         A.Protected_ then
        Exit;
    finally
      A.Free;
    end;
    FreeAndNil(Dst);
    // ... and its tags, read back, are the fields and pictures that were to
    // be written
    SavedTextOnly := TagReadTextOnly;
    TagReadTextOnly := False;
    Check := nil;
    Got := nil;
    try
      Check := TWmaTagReader.Create(AFileName);
      if Check.LoadFailed or (not Check.fTagComplete) then
        Exit;
      Got := Check.FieldList;
      if Got.Text <> Want.Text then
        Exit;
      if Check.fTags.ImageCount <> fTags.ImageCount then
        Exit;
      for I := 0 to fTags.ImageCount - 1 do
      begin
        if (Check.fTags.Images[I] = nil) or (fTags.Images[I] = nil) or
           (Check.fTags.Images[I].Image.Size <> fTags.Images[I].Image.Size) or
           (CoverMetaOf(Check.fTags.Images[I]) <> CoverMetaOf(fTags.Images[I])) then
          Exit;
        if I > High(Check.fCovers) then
          Exit;
        SetLength(BufA, Length(Check.fCovers[I]));
        fTags.Images[I].Image.Position := 0;
        if Length(BufA) > 0 then
        begin
          fTags.Images[I].Image.ReadBuffer(BufA[0], Length(BufA));
          if not CompareMem(@BufA[0], @Check.fCovers[I][0], Length(BufA)) then
            Exit;
        end;
        fTags.Images[I].Image.Position := 0;
      end;
      // every attribute no field shows is there again, as its bytes
      Seen := TStringList.Create;
      for I := 0 to High(Check.fItems) do
        if (not Check.fItems[I].Shown) and (not Check.fItems[I].IsCover) then
          Seen.Add(RawText(Check.fItems[I].Raw));
      if Seen.Count <> Hidden.Count then
        Exit;
      Seen.CustomSort(@CompareBytesOf);
      Hidden.CustomSort(@CompareBytesOf);
      for I := 0 to Seen.Count - 1 do
        if Seen[I] <> Hidden[I] then
          Exit;
    finally
      TagReadTextOnly := SavedTextOnly;
      Got.Free;
      Check.Free;
    end;
    Result := True;
  except
    // a save answers with False, it never raises: the caller then leaves
    // the file as it is
    on E: Exception do
      Result := False;
  end;
  finally
    Seen.Free;
    Hidden.Free;
    Want.Free;
    Src.Free;
    Dst.Free;
  end;
end;

initialization
  RegisterTagReader(WmaFileMask, TWmaTagReader);
end.
