{ ==============================================================================
  AulumicNS - file_ogg
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of an Ogg file with Vorbis or Opus (.ogg, .oga, .opus) for the tag
  library (AulumicTag, a fork of OvoTag (C) 2011 Marco Caselli).

  The second packet of the stream holds the comments: a vendor text and a list
  of NAME=value lines, the names being the field names of a FLAC file. A
  picture is the comment METADATA_BLOCK_PICTURE, a FLAC picture block as
  base64. An Opus stream keeps its gains as R128_TRACK_GAIN / R128_ALBUM_GAIN
  (256ths of a dB, towards -23 LUFS); they are handed out as
  REPLAYGAIN_TRACK_GAIN / REPLAYGAIN_ALBUM_GAIN in dB towards -18 LUFS and
  written back in their own form.

  A save keeps what was not edited: every comment is remembered as its bytes
  and written back unless the values of its field were changed; vendor text
  and whatever follows the list stay as they are. The new file is the first
  page of the old one, new pages for the comment packet (and the setup packet
  of Vorbis, byte for byte), and every page of sound as it was - only its
  page number and its checksum are set anew when the number of pages in front
  changed. Before the save counts as done, the header packets are read back
  and every page of sound is compared with the old file. A file whose layout
  is not that plain (another stream beside or behind this one, a damaged page,
  bytes between pages) is read and never saved; neither is a comment packet
  that was not read to its end.
  =============================================================================}
{$I ovotag.inc}
unit file_ogg;

interface

uses
  Classes, SysUtils, AudioTag, baseTag, tag_vorbis;

const
  OggFileMask: string = '*.ogg;*.oga;*.opus;';

var
  { A comment packet larger than this is not written (a test lowers it) }
  OggTagMaxBytes: Int64 = 48 * 1024 * 1024;

type
  { One comment of the packet as it was read }
  TOggComment = record
    Raw: TBytes;             // NAME=value as the file has it
    Name: string;            // the name as the file has it ('' = a line without one)
    Field: string;           // the field it is handed out as ('' = none)
    Value: string;           // the value it gave to its field ('' = none)
    Hides: string;           // the field whose shown value it lies behind ('' = none)
    IsCover: Boolean;
  end;

  { TOggTagReader }

  TOggTagReader = class(TTagReader)
  private
    fTags: TVorbisTags;
    fMediaProperty: TMediaProperty;
    fDurationMs: int64;
    fOpus: boolean;
    fItems: array of TOggComment;
    fCovers: array of TBytes;
    fVendor: TBytes;         // the vendor text as its bytes
    fTail: TBytes;           // what follows the list in the packet
    fIdPacket, fOldComment, fSetup: TBytes;
    fFileSize: Int64;
    fSerial: Cardinal;
    // the layout, where it is plain enough for a save
    fLayoutOk: boolean;
    fFirstPageSize: Integer;
    fSoundStart: Int64;      // where the first page behind the header packets begins
    fHeaderPages: Cardinal;  // the pages in front of it
    // False: the packet holds something that was not read; a save would lose it
    fTagComplete: boolean;
    function FieldValues(const AField: string): TStringList;
    function CoversChanged: boolean;
    procedure AddField(const AField, AValue: string);
    procedure ParseComments(ASigLen: Integer; ATextOnly: Boolean);
    procedure CheckLayout(AStream: TStream);
  protected
    function GetDuration: int64; override;
    function GetTags: TTags; override;
    function DumpInfo: TMediaProperty; override;
  public
    function LoadFromFile(const AFileName: Tfilename): boolean; override;
    function SaveToFile(const AFileName: Tfilename): boolean; override;
    function isUpdateable: boolean; override;
  end;

// A gain in dB as an Opus stream stores it, and back. False: no number.
function OggGainToR128(const AText: string; out AValue: string): Boolean;
function OggGainFromR128(const AText: string; out AValue: string): Boolean;

implementation

uses
  Math, base64, CommonFunctions, AuAudioTypes, ALOgg;

const
  SIG_VORBIS_COMMENT: array[0..6] of Byte = (3, Ord('v'), Ord('o'), Ord('r'), Ord('b'), Ord('i'), Ord('s'));
  SIG_VORBIS_SETUP: array[0..6] of Byte = (5, Ord('v'), Ord('o'), Ord('r'), Ord('b'), Ord('i'), Ord('s'));
  SIG_OPUS_TAGS: array[0..7] of AnsiChar = 'OpusTags';
  FIELD_PICTURE = 'METADATA_BLOCK_PICTURE';
  FIELD_OLD_COVER = 'COVERART';
  FIELD_TRACK_GAIN = 'REPLAYGAIN_TRACK_GAIN';
  FIELD_ALBUM_GAIN = 'REPLAYGAIN_ALBUM_GAIN';
  R128_TRACK = 'R128_TRACK_GAIN';
  R128_ALBUM = 'R128_ALBUM_GAIN';
  R128_TO_REPLAYGAIN_DB = 5.0;   // -18 LUFS against -23 LUFS
  PAGE_HEAD = 27;
  MAX_SEGS = 255;
  MAX_COMMENTS = 65536;

type
  TRawPage = record
    Bytes: TBytes;           // head, segment table and body
    Flags: Byte;
    Serial, Seq: Cardinal;
    SegCount, BodyAt: Integer;
  end;

function LE32(const B: TBytes; AAt: Integer): Cardinal;
begin
  Result := Cardinal(B[AAt]) or (Cardinal(B[AAt + 1]) shl 8) or (Cardinal(B[AAt + 2]) shl 16) or
    (Cardinal(B[AAt + 3]) shl 24);
end;

procedure PutLE32(var B: TBytes; AAt: Integer; AValue: Cardinal);
begin
  B[AAt]     := AValue and $FF;
  B[AAt + 1] := (AValue shr 8) and $FF;
  B[AAt + 2] := (AValue shr 16) and $FF;
  B[AAt + 3] := (AValue shr 24) and $FF;
end;

procedure PutBE32(var B: TBytes; AAt: Integer; AValue: Cardinal);
begin
  B[AAt]     := (AValue shr 24) and $FF;
  B[AAt + 1] := (AValue shr 16) and $FF;
  B[AAt + 2] := (AValue shr 8) and $FF;
  B[AAt + 3] := AValue and $FF;
end;

procedure Append(var ADest: TBytes; const ASrc: TBytes);
var
  L: Integer;
begin
  if Length(ASrc) = 0 then
    Exit;
  L := Length(ADest);
  SetLength(ADest, L + Length(ASrc));
  Move(ASrc[0], ADest[L], Length(ASrc));
end;

function BytesOfText(const S: RawByteString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

function SameBytes(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

function StartsWith(const B: TBytes; ASig: PByte; ALen: Integer): Boolean;
begin
  Result := (Length(B) >= ALen) and CompareMem(@B[0], ASig, ALen);
end;

function IsUtf8(const S: string): Boolean;
var
  I, More: Integer;
  C: Byte;
begin
  Result := True;
  I := 1;
  while I <= Length(S) do
  begin
    C := Ord(S[I]);
    if C < $80 then More := 0
    else if (C and $E0) = $C0 then More := 1
    else if (C and $F0) = $E0 then More := 2
    else if (C and $F8) = $F0 then More := 3
    else Exit(False);
    Inc(I);
    while More > 0 do
    begin
      if (I > Length(S)) or ((Ord(S[I]) and $C0) <> $80) then
        Exit(False);
      Inc(I);
      Dec(More);
    end;
  end;
end;

// Text that is no UTF-8 is taken as western European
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

// A name a comment may have: printable ASCII without '='
function ValidName(const AName: string): Boolean;
var
  I: Integer;
begin
  Result := AName <> '';
  for I := 1 to Length(AName) do
    if (Ord(AName[I]) < $20) or (Ord(AName[I]) > $7D) or (AName[I] = '=') then
      Exit(False);
end;

function DotSettings: TFormatSettings;
begin
  Result := DefaultFormatSettings;
  Result.DecimalSeparator := '.';
  Result.ThousandSeparator := #0;
end;

function OggGainFromR128(const AText: string; out AValue: string): Boolean;
var
  N: Integer;
begin
  AValue := '';
  Result := TryStrToInt(Trim(AText), N) and (N >= -32768) and (N <= 32767);
  if Result then
    AValue := FormatFloat('0.00', N / 256.0 + R128_TO_REPLAYGAIN_DB, DotSettings) + ' dB';
end;

function OggGainToR128(const AText: string; out AValue: string): Boolean;
var
  S: string;
  D: Double;
  N: Int64;
begin
  AValue := '';
  S := Trim(AText);
  if SameText(Copy(S, Length(S) - 1, 2), 'dB') then
    S := Trim(Copy(S, 1, Length(S) - 2));
  S := StringReplace(S, ',', '.', []);
  Result := TryStrToFloat(S, D, DotSettings) and (not IsNan(D)) and (not IsInfinite(D)) and (Abs(D) < 1000);
  if not Result then
    Exit;
  N := Round((D - R128_TO_REPLAYGAIN_DB) * 256.0);
  if N < -32768 then N := -32768;
  if N > 32767 then N := 32767;
  AValue := IntToStr(N);
end;

// The page that begins at APos. False: none that fits the file.
function ReadPageAt(AStream: TStream; APos: Int64; out APage: TRawPage): Boolean;
var
  Head: array[0..PAGE_HEAD + MAX_SEGS - 1] of Byte;
  Size, I: Integer;
begin
  Result := False;
  Head[0] := 0;
  APage := Default(TRawPage);
  if (APos < 0) or (AStream.Size - APos < PAGE_HEAD) then
    Exit;
  AStream.Position := APos;
  if AStream.Read(Head[0], PAGE_HEAD) <> PAGE_HEAD then
    Exit;
  if (Head[0] <> Ord('O')) or (Head[1] <> Ord('g')) or (Head[2] <> Ord('g')) or (Head[3] <> Ord('S')) or
     (Head[4] <> 0) then
    Exit;
  APage.SegCount := Head[26];
  if AStream.Size - APos - PAGE_HEAD < APage.SegCount then
    Exit;
  if (APage.SegCount > 0) and (AStream.Read(Head[PAGE_HEAD], APage.SegCount) <> APage.SegCount) then
    Exit;
  Size := PAGE_HEAD + APage.SegCount;
  APage.BodyAt := Size;
  for I := 0 to APage.SegCount - 1 do
    Inc(Size, Head[PAGE_HEAD + I]);
  if AStream.Size - APos < Size then
    Exit;
  SetLength(APage.Bytes, Size);
  Move(Head[0], APage.Bytes[0], APage.BodyAt);
  if (Size > APage.BodyAt) and
     (AStream.Read(APage.Bytes[APage.BodyAt], Size - APage.BodyAt) <> Size - APage.BodyAt) then
    Exit;
  APage.Flags  := Head[5];
  APage.Serial := LE32(APage.Bytes, 14);
  APage.Seq    := LE32(APage.Bytes, 18);
  Result := True;
end;

// The checksum a page must carry
function PageCrc(var APage: TRawPage): Cardinal;
var
  Stored: Cardinal;
begin
  Stored := LE32(APage.Bytes, 22);
  PutLE32(APage.Bytes, 22, 0);
  Result := OggCrc(0, @APage.Bytes[0], Length(APage.Bytes));
  PutLE32(APage.Bytes, 22, Stored);
end;

function CrcOk(var APage: TRawPage): Boolean;
begin
  Result := PageCrc(APage) = LE32(APage.Bytes, 22);
end;

// The packets in pages of their own, numbered from AFirstSeq: every page as
// full as it gets, the last one ending with the last packet
function MakePages(const APackets: array of TBytes; ASerial, AFirstSeq: Cardinal; out ACount: Cardinal): TBytes;
var
  Lacing: array[0..MAX_SEGS - 1] of Byte;
  Segs, BodyLen, P, At, Take: Integer;
  Body, Page: TBytes;
  Continued, EndsOne, Open: Boolean;
  Seq: Cardinal;

  procedure Emit;
  begin
    Page := nil;
    SetLength(Page, PAGE_HEAD + Segs + BodyLen);
    FillChar(Page[0], PAGE_HEAD, 0);
    Page[0] := Ord('O'); Page[1] := Ord('g'); Page[2] := Ord('g'); Page[3] := Ord('S');
    if Continued then
      Page[5] := 1;
    // the position: 0 for a page that ends a header packet, none for one that ends no packet
    if not EndsOne then
      FillChar(Page[6], 8, $FF);
    PutLE32(Page, 14, ASerial);
    PutLE32(Page, 18, Seq);
    Page[26] := Segs;
    Move(Lacing[0], Page[PAGE_HEAD], Segs);
    if BodyLen > 0 then
      Move(Body[0], Page[PAGE_HEAD + Segs], BodyLen);
    PutLE32(Page, 22, OggCrc(0, @Page[0], Length(Page)));
    Append(Result, Page);
    {$push}{$R-}{$Q-}
    Inc(Seq);
    {$pop}
    Inc(ACount);
    Segs := 0;
    BodyLen := 0;
    Continued := Open;
    EndsOne := False;
  end;

begin
  Result := nil;
  ACount := 0;
  Seq := AFirstSeq;
  Segs := 0;
  BodyLen := 0;
  Continued := False;
  EndsOne := False;
  Open := False;
  Body := nil;
  SetLength(Body, MAX_SEGS * 255);
  for P := 0 to High(APackets) do
  begin
    At := 0;
    repeat
      Take := Min(255, Length(APackets[P]) - At);
      if Take > 0 then
        Move(APackets[P][At], Body[BodyLen], Take);
      Inc(BodyLen, Take);
      Inc(At, Take);
      Lacing[Segs] := Take;
      Inc(Segs);
      Open := Take = 255;
      if not Open then
        EndsOne := True;
      if Segs = MAX_SEGS then
        Emit;
    until not Open;
  end;
  if Segs > 0 then
    Emit;
end;

{ TOggTagReader }

function TOggTagReader.GetDuration: int64;
begin
  Result := fDurationMs;
end;

function TOggTagReader.GetTags: TTags;
begin
  if not Assigned(fTags) then
    fTags := TVorbisTags.Create;
  Result := fTags;
end;

function TOggTagReader.DumpInfo: TMediaProperty;
begin
  Result := fMediaProperty;
end;

function TOggTagReader.isUpdateable: boolean;
begin
  Result := True;
end;

procedure TOggTagReader.AddField(const AField, AValue: string);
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

// The comments of fOldComment, behind its ASigLen bytes of signature
procedure TOggTagReader.ParseComments(ASigLen: Integer; ATextOnly: Boolean);
var
  B: TBytes;
  P, Eq, I, K: Integer;
  Len, Count: Cardinal;
  Item: TOggComment;
  Text, Decoded, Shown: string;
  HasTrack, HasAlbum: Boolean;
  Mem: TMemoryStream;
  Pic: TImageElement;
  Img: TStream;
begin
  B := fOldComment;
  P := ASigLen;
  fTagComplete := False;
  if Length(B) - P < 4 then
    Exit;
  Len := LE32(B, P);
  Inc(P, 4);
  if Int64(Len) > Length(B) - P then
    Exit;
  fVendor := Copy(B, P, Len);
  Inc(P, Len);
  if Length(B) - P < 4 then
    Exit;
  Count := LE32(B, P);
  Inc(P, 4);
  if (Count > MAX_COMMENTS) or (Int64(Count) * 4 > Length(B) - P) then
    Exit;

  for I := 1 to Count do
  begin
    if Length(B) - P < 4 then
      Exit;
    Len := LE32(B, P);
    Inc(P, 4);
    if Int64(Len) > Length(B) - P then
      Exit;
    Item := Default(TOggComment);
    Item.Raw := Copy(B, P, Len);
    Inc(P, Len);
    Eq := 0;
    while (Eq < Length(Item.Raw)) and (Item.Raw[Eq] <> Ord('=')) do
      Inc(Eq);
    if (Eq > 0) and (Eq < Length(Item.Raw)) then
    begin
      SetString(Item.Name, PAnsiChar(@Item.Raw[0]), Eq);
      if ValidName(Item.Name) then
      begin
        Item.Field := UpperCase(Item.Name);
        Item.IsCover := (Item.Field = FIELD_PICTURE) or (Item.Field = FIELD_OLD_COVER);
        if not Item.IsCover then
        begin
          Text := '';
          if Length(Item.Raw) > Eq + 1 then
            SetString(Text, PAnsiChar(@Item.Raw[Eq + 1]), Length(Item.Raw) - Eq - 1);
          Item.Value := TextOf(Text);
        end;
      end
      else
        Item.Name := '';
    end;
    SetLength(fItems, Length(fItems) + 1);
    fItems[High(fItems)] := Item;
  end;

  // what follows the list: the end mark of Vorbis, and padding
  fTail := Copy(B, P, Length(B) - P);
  if fOpus then
    fTagComplete := True
  else
    fTagComplete := (Length(fTail) > 0) and ((fTail[0] and 1) = 1);

  // the gains of an Opus stream under the names everything looks for; a
  // gain under such a name in the file itself then stays where it is, unseen
  if fOpus then
  begin
    HasTrack := False;
    HasAlbum := False;
    for I := 0 to High(fItems) do
      if (fItems[I].Field = R128_TRACK) and OggGainFromR128(fItems[I].Value, Shown) then
      begin
        fItems[I].Field := FIELD_TRACK_GAIN;
        fItems[I].Value := Shown;
        HasTrack := True;
      end
      else if (fItems[I].Field = R128_ALBUM) and OggGainFromR128(fItems[I].Value, Shown) then
      begin
        fItems[I].Field := FIELD_ALBUM_GAIN;
        fItems[I].Value := Shown;
        HasAlbum := True;
      end;
    for I := 0 to High(fItems) do
      if (SameText(fItems[I].Name, FIELD_TRACK_GAIN) and HasTrack) or
         (SameText(fItems[I].Name, FIELD_ALBUM_GAIN) and HasAlbum) then
      begin
        fItems[I].Hides := UpperCase(fItems[I].Name);
        fItems[I].Field := '';
        fItems[I].Value := '';
      end;
  end;

  for I := 0 to High(fItems) do
  begin
    if not fItems[I].IsCover then
    begin
      AddField(fItems[I].Field, fItems[I].Value);
      Continue;
    end;
    if ATextOnly then
      Continue;
    // a picture: a FLAC picture block as base64, or the picture alone
    K := Length(fItems[I].Name) + 1;
    Text := '';
    if Length(fItems[I].Raw) > K then
      SetString(Text, PAnsiChar(@fItems[I].Raw[K]), Length(fItems[I].Raw) - K);
    Decoded := '';
    try
      Decoded := DecodeStringBase64(Trim(Text), False);
    except
      Decoded := '';
    end;
    K := fTags.ImageCount;
    if Decoded <> '' then
    begin
      if fItems[I].Field = FIELD_PICTURE then
      begin
        Mem := TMemoryStream.Create;
        try
          Mem.WriteBuffer(Decoded[1], Length(Decoded));
          Mem.Position := 0;
          fTags.ReadImageFromStream(Mem);
        finally
          Mem.Free;
        end;
      end
      else
      begin
        Pic := TImageElement.Create;
        try
          if (Length(Decoded) >= 4) and (Decoded[1] = #$89) and (Decoded[2] = 'P') then
            Pic.MIMEType := 'image/png'
          else
            Pic.MIMEType := 'image/jpeg';
          Pic.PictureType := 3;
          Pic.Image.WriteBuffer(Decoded[1], Length(Decoded));
          Pic.Image.Position := 0;
        except
          Pic.Free;
          raise;
        end;
        fTags.AddImage(Pic);
      end;
    end;
    if fTags.ImageCount = K + 1 then
    begin
      Img := fTags.Images[K].Image;
      SetLength(fCovers, Length(fCovers) + 1);
      SetLength(fCovers[High(fCovers)], Img.Size);
      Img.Position := 0;
      if Img.Size > 0 then
        Img.ReadBuffer(fCovers[High(fCovers)][0], Img.Size);
      Img.Position := 0;
    end
    else
    begin
      // no picture that can be shown: a comment like any other no field shows
      fItems[I].IsCover := False;
      fItems[I].Field := '';
    end;
  end;
end;

// Whether the file is laid out plainly enough for a save: from its first
// byte, pages of this stream alone, numbered from 0, each with its checksum;
// the first packet alone on the first page, and the header packets ending a
// page
procedure TOggTagReader.CheckLayout(AStream: TStream);
var
  Pg: TRawPage;
  Pos_: Int64;
  Seq: Cardinal;
  Need, Done, I, At, L: Integer;
  Cur: TBytes;
  Open: Boolean;
  Want: array[0..2] of TBytes;
begin
  fLayoutOk := False;
  Pg := Default(TRawPage);
  Want[0] := fIdPacket;
  Want[1] := fOldComment;
  Want[2] := fSetup;
  if fOpus then Need := 2 else Need := 3;
  Pos_ := 0;
  Seq := 0;
  Done := 0;
  Open := False;
  Cur := nil;
  while Done < Need do
  begin
    if (not ReadPageAt(AStream, Pos_, Pg)) or (Pg.Serial <> fSerial) or (Pg.Seq <> Seq) or (not CrcOk(Pg)) then
      Exit;
    if ((Pg.Flags and 1) <> 0) <> Open then
      Exit;
    if ((Pg.Flags and 2) <> 0) <> (Seq = 0) then
      Exit;
    At := Pg.BodyAt;
    for I := 0 to Pg.SegCount - 1 do
    begin
      if Done = Need then
        Exit;                               // sound on a page of the header packets
      L := Pg.Bytes[PAGE_HEAD + I];
      if Length(Cur) + L > Length(Want[Done]) then
        Exit;
      if L > 0 then
      begin
        SetLength(Cur, Length(Cur) + L);
        Move(Pg.Bytes[At], Cur[Length(Cur) - L], L);
        Inc(At, L);
      end;
      Open := L = 255;
      if not Open then
      begin
        if not SameBytes(Cur, Want[Done]) then
          Exit;
        Inc(Done);
        Cur := nil;
      end;
    end;
    if Seq = 0 then
    begin
      if (Done <> 1) or Open then
        Exit;
      fFirstPageSize := Length(Pg.Bytes);
    end;
    Inc(Pos_, Length(Pg.Bytes));
    Inc(Seq);
  end;
  fSoundStart  := Pos_;
  fHeaderPages := Seq;
  fLayoutOk    := True;
end;

function TOggTagReader.LoadFromFile(const AFileName: Tfilename): boolean;
var
  F: TStream;
  Ogg: TOggReader;
  Pk: TOggPacket;
  Rate, PreSkip: Integer;
  Last: Int64;
  TextOnly_: Boolean;
  I: Integer;

  function Take: TBytes;
  begin
    Result := nil;
    SetLength(Result, Pk.Size);
    if Pk.Size > 0 then
      Move(Pk.Data^, Result[0], Pk.Size);
  end;

begin
  inherited LoadFromFile(AFileName);
  Result         := False;
  fMediaProperty := Default(TMediaProperty);
  fDurationMs    := 0;
  fOpus          := False;
  fItems         := nil;
  fCovers        := nil;
  fVendor        := nil;
  fTail          := nil;
  fIdPacket      := nil;
  fOldComment    := nil;
  fSetup         := nil;
  fFileSize      := 0;
  fSerial        := 0;
  fLayoutOk      := False;
  fFirstPageSize := 0;
  fSoundStart    := 0;
  fHeaderPages   := 0;
  fTagComplete   := False;
  TextOnly_      := TagReadTextOnly;
  if Assigned(fTags) then
    FreeAndNil(fTags);
  fTags := TVorbisTags.Create;

  F := nil;
  Ogg := nil;
  try
    try
      F := AuOpenFile(FileName, fmOpenRead or fmShareDenyNone);
      fFileSize := F.Size;
      Ogg := TOggReader.Create(F, False);
      fSerial := Ogg.Serial;
      // an Ogg file with something else: no tags are read, none are saved
      if not (Ogg.Kind in [okVorbis, okOpus]) then
        Exit(True);
      fOpus := Ogg.Kind = okOpus;

      if not Ogg.ReadPacket(Pk) then
        Exit;
      fIdPacket := Take;
      Rate := 0;
      PreSkip := 0;
      if fOpus then
      begin
        if Length(fIdPacket) < 19 then
          Exit;
        fMediaProperty.Channels := fIdPacket[9];
        PreSkip := fIdPacket[10] or (fIdPacket[11] shl 8);
        Rate := 48000;                      // what an Opus stream is decoded to
      end
      else
      begin
        if Length(fIdPacket) < 30 then
          Exit;
        fMediaProperty.Channels := fIdPacket[11];
        Rate := Integer(LE32(fIdPacket, 12) and $7FFFFFFF);
      end;
      fMediaProperty.ChannelMode := DecodeChannelNumber(fMediaProperty.Channels);
      fMediaProperty.Sampling    := Rate;
      fMediaProperty.BitDepth    := 0;

      if not Ogg.ReadPacket(Pk) then
        Exit(True);                         // no comment packet: nothing to show, nothing saved
      fOldComment := Take;
      if not fOpus then
      begin
        if (not Ogg.ReadPacket(Pk)) or (Pk.Size < 7) or (not CompareMem(Pk.Data, @SIG_VORBIS_SETUP[0], 7)) then
          Exit(True);
        fSetup := Take;
      end;

      Last := Ogg.LastGranule;
      if (Last > PreSkip) and (Rate > 0) then
      begin
        fDurationMs := Trunc((Last - PreSkip) / Rate * 1000.0);
        if fDurationMs > 0 then
          // the sound alone: a picture in the comments is no part of the bit rate
          fMediaProperty.BitRate := Round(Max(Ogg.DataEnd - Length(fIdPacket) - Length(fOldComment) -
            Length(fSetup), 0) * 8.0 / fDurationMs);
      end;

      if fOpus and StartsWith(fOldComment, @SIG_OPUS_TAGS[0], 8) then
        ParseComments(8, TextOnly_)
      else if (not fOpus) and StartsWith(fOldComment, @SIG_VORBIS_COMMENT[0], 7) then
        ParseComments(7, TextOnly_);

      // a reader of the text alone never saves
      if fTagComplete and (not TextOnly_) and (not Ogg.MoreStreams) and (Ogg.Gaps = 0) then
        CheckLayout(F);
      if not fTagComplete then
        for I := 0 to High(fItems) do
          fItems[I].Raw := nil;

      Result := True;
    except
      on E: Exception do
        Result := False;
    end;
  finally
    Ogg.Free;
    F.Free;
  end;
end;

// The values the tags hold for AField now, in their order
function TOggTagReader.FieldValues(const AField: string): TStringList;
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

// True when the pictures of the tags are not the ones that were read
function TOggTagReader.CoversChanged: boolean;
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

function TOggTagReader.SaveToFile(const AFileName: Tfilename): boolean;
const
  CHUNK = 1024 * 1024;
var
  List: TBytes;
  Count: Cardinal;
  Done, Kept: TStringList;
  K, I, J: Integer;
  Now_: TStringList;
  Field: string;
  Same, NewCovers, CoverDone, Fits, Gone: Boolean;
  F: TFrameElement;
  Src, Dst: TStream;
  Packet, Pages, BufA, BufB: TBytes;
  NewPages, Seq: Cardinal;
  Shift: Int64;
  Pos_, NewSound, Left: Int64;
  N: Integer;
  Pg, Pg2: TRawPage;
  Ogg: TOggReader;
  Pk: TOggPacket;

  procedure AddRaw(const ARaw: TBytes);
  var
    L: Integer;
  begin
    L := Length(List);
    SetLength(List, L + 4 + Length(ARaw));
    PutLE32(List, L, Length(ARaw));
    if Length(ARaw) > 0 then
      Move(ARaw[0], List[L + 4], Length(ARaw));
    Inc(Count);
  end;

  // An item of the file as it was
  procedure KeepItem(AIndex: Integer);
  begin
    AddRaw(fItems[AIndex].Raw);
  end;

  // The values of AField, a comment each; AOld: an item of the file the
  // field came from, whose name is kept
  procedure WriteField(const AField: string; AValues: TStringList; AOld: Integer);
  var
    Name, Value: string;
    M: Integer;
  begin
    if AOld >= 0 then
      Name := fItems[AOld].Name
    else
      Name := AField;
    for M := 0 to AValues.Count - 1 do
    begin
      Value := AValues[M];
      if fOpus and (SameText(AField, FIELD_TRACK_GAIN) or SameText(AField, FIELD_ALBUM_GAIN)) then
      begin
        if SameText(AField, FIELD_TRACK_GAIN) then Name := R128_TRACK else Name := R128_ALBUM;
        if not OggGainToR128(AValues[M], Value) then
          Fits := False;                    // no number: nothing is saved
      end;
      if not ValidName(Name) then
      begin
        Fits := False;
        Exit;
      end;
      AddRaw(BytesOfText(Name + '=' + Value));
    end;
  end;

  // The pictures of the tags, each a FLAC picture block as base64
  procedure WriteCovers;
  var
    M, At: Integer;
    PicStream: TStream;
    Block: TBytes;
    Mime, Desc, Raw: RawByteString;
  begin
    for M := 0 to fTags.ImageCount - 1 do
    begin
      if fTags.Images[M] = nil then
        Continue;
      PicStream := fTags.Images[M].Image;
      if (PicStream = nil) or (PicStream.Size = 0) then
        Continue;
      Mime := fTags.Images[M].MIMEType;
      Desc := fTags.Images[M].Description;
      Block := nil;
      SetLength(Block, 32 + Length(Mime) + Length(Desc) + PicStream.Size);
      FillChar(Block[0], Length(Block), 0);
      PutBE32(Block, 0, Cardinal(fTags.Images[M].PictureType));
      PutBE32(Block, 4, Length(Mime));
      At := 8;
      if Length(Mime) > 0 then
        Move(Mime[1], Block[At], Length(Mime));
      Inc(At, Length(Mime));
      PutBE32(Block, At, Length(Desc));
      Inc(At, 4);
      if Length(Desc) > 0 then
        Move(Desc[1], Block[At], Length(Desc));
      Inc(At, Length(Desc));
      Inc(At, 16);                          // width, height, depth, colours: not said
      PutBE32(Block, At, PicStream.Size);
      Inc(At, 4);
      PicStream.Position := 0;
      PicStream.ReadBuffer(Block[At], PicStream.Size);
      PicStream.Position := 0;
      Raw := '';
      SetString(Raw, PAnsiChar(@Block[0]), Length(Block));
      AddRaw(BytesOfText(FIELD_PICTURE + '=' + EncodeStringBase64(Raw)));
    end;
  end;

  // True when the values of AField are not the ones its comments gave it
  function FieldEdited(const AField: string): Boolean;
  var
    Vals: TStringList;
    M, N: Integer;
  begin
    Result := False;
    Vals := FieldValues(AField);
    try
      N := 0;
      for M := 0 to High(fItems) do
        if (not fItems[M].IsCover) and SameText(fItems[M].Field, AField) and (fItems[M].Value <> '') then
        begin
          if (N >= Vals.Count) or (Vals[N] <> fItems[M].Value) then
            Result := True;
          Inc(N);
        end;
      if N <> Vals.Count then
        Result := True;
    finally
      Vals.Free;
    end;
  end;

  // A page of sound of the new file is the old one but for its number and checksum
  function SamePage(var AOld, ANew: TRawPage): Boolean;
  begin
    Result := (Length(AOld.Bytes) = Length(ANew.Bytes)) and
      CompareMem(@AOld.Bytes[0], @ANew.Bytes[0], 18) and
      ((Length(AOld.Bytes) = 26) or
       CompareMem(@AOld.Bytes[26], @ANew.Bytes[26], Length(AOld.Bytes) - 26));
  end;

  function NextIs(AOgg: TOggReader; const AWant: TBytes): Boolean;
  begin
    Result := AOgg.ReadPacket(Pk) and (Pk.Size = Length(AWant)) and
      ((Pk.Size = 0) or CompareMem(Pk.Data, @AWant[0], Pk.Size));
  end;

begin
  Result := False;
  // What was not read to its end is never written back, and a file that is
  // not laid out plainly is left as it is
  if (not fTagComplete) or (not fLayoutOk) or FLoadFailed or TextOnly or (not Assigned(fTags)) then
    Exit;

  List  := nil;
  Count := 0;
  Fits  := True;
  Src   := nil;
  Dst   := nil;
  Ogg   := nil;
  try
  try
    Done := TStringList.Create;
    Kept := TStringList.Create;
    try
      Done.CaseSensitive := False;
      Kept.CaseSensitive := False;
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

        // a comment no field shows: always as it was
        Field := fItems[K].Field;
        if Field = '' then
        begin
          // an Opus file's gain under the ReplayGain name lies unseen behind
          // its own: it goes when that gain is taken away, or it would show again
          Gone := False;
          if fItems[K].Hides <> '' then
          begin
            Now_ := FieldValues(fItems[K].Hides);
            Gone := Now_.Count = 0;
            Now_.Free;
          end;
          if not Gone then
            KeepItem(K);
          Continue;
        end;
        if fItems[K].Value = '' then
        begin
          // a comment with a name and no value: kept while its field is not edited
          if not FieldEdited(Field) then
            KeepItem(K);
          Continue;
        end;
        if Kept.IndexOf(Field) >= 0 then
        begin
          KeepItem(K);                      // a field that was not edited: each comment where it stood
          Continue;
        end;
        if Done.IndexOf(Field) >= 0 then
          Continue;                         // written with the first comment of its field

        // the values the file had for this field, over all its comments
        Now_ := FieldValues(Field);
        try
          Same := True;
          J := 0;
          for I := K to High(fItems) do
            if (not fItems[I].IsCover) and SameText(fItems[I].Field, Field) and (fItems[I].Value <> '') then
            begin
              if (J >= Now_.Count) or (Now_[J] <> fItems[I].Value) then
                Same := False;
              Inc(J);
            end;
          if J <> Now_.Count then
            Same := False;

          if Same then
          begin
            // not edited: every comment of the field byte for byte
            KeepItem(K);
            Kept.Add(Field);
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
      Kept.Free;
      Done.Free;
    end;
    if (not Fits) or (Count > MAX_COMMENTS) then
      Exit;

    // the packet: its signature, the vendor text, the list, and what followed it
    Packet := nil;
    if fOpus then
      Packet := Copy(fOldComment, 0, 8)
    else
      Packet := Copy(fOldComment, 0, 7);
    N := Length(Packet);
    SetLength(Packet, N + 4 + Length(fVendor) + 4);
    PutLE32(Packet, N, Length(fVendor));
    if Length(fVendor) > 0 then
      Move(fVendor[0], Packet[N + 4], Length(fVendor));
    PutLE32(Packet, N + 4 + Length(fVendor), Count);
    Append(Packet, List);
    Append(Packet, fTail);
    if (Length(Packet) > OggTagMaxBytes) or (Length(Packet) > OGG_MAX_PACKET) then
      Exit;

    BufA := nil;
    BufB := nil;
    SetLength(BufA, CHUNK);
    SetLength(BufB, CHUNK);
    Src := AuOpenFile(FileName, fmOpenRead or fmShareDenyWrite);
    if Src.Size <> fFileSize then
      Exit;                                 // not the file that was read

    if SameBytes(Packet, fOldComment) then
    begin
      // nothing was edited: the file as it is
      Dst := AuOpenFile(AFileName, fmCreate);
      Src.Position := 0;
      Left := fFileSize;
      while Left > 0 do
      begin
        N := CHUNK;
        if N > Left then N := Integer(Left);
        if (Src.Read(BufA[0], N) <> N) or (Dst.Write(BufA[0], N) <> N) then
          Exit;
        Dec(Left, N);
      end;
      FreeAndNil(Dst);
      Dst := AuOpenFile(AFileName, fmOpenRead or fmShareDenyWrite);
      if Dst.Size <> fFileSize then
        Exit;
      Src.Position := 0;
      Left := fFileSize;
      while Left > 0 do
      begin
        N := CHUNK;
        if N > Left then N := Integer(Left);
        if (Src.Read(BufA[0], N) <> N) or (Dst.Read(BufB[0], N) <> N) or (not CompareMem(@BufA[0], @BufB[0], N)) then
          Exit;
        Dec(Left, N);
      end;
      Exit(True);
    end;

    // The new file: the first page, the header packets in new pages, the sound
    if fOpus then
      Pages := MakePages([Packet], fSerial, 1, NewPages)
    else
      Pages := MakePages([Packet, fSetup], fSerial, 1, NewPages);
    Shift := Int64(NewPages) + 1 - Int64(fHeaderPages);
    NewSound := Int64(fFirstPageSize) + Length(Pages);

    Dst := AuOpenFile(AFileName, fmCreate);
    Src.Position := 0;
    if (Src.Read(BufA[0], fFirstPageSize) <> fFirstPageSize) or (Dst.Write(BufA[0], fFirstPageSize) <> fFirstPageSize) then
      Exit;
    if Dst.Write(Pages[0], Length(Pages)) <> Length(Pages) then
      Exit;
    // page by page: this stream alone, one page behind the other to the end
    // of the file. A page whose checksum is wrong is damaged sound; with a
    // new number it would need a new checksum, which would hide the damage.
    Pos_ := fSoundStart;
    while Pos_ < fFileSize do
    begin
      if (not ReadPageAt(Src, Pos_, Pg)) or (Pg.Serial <> fSerial) or ((Pg.Flags and 2) <> 0) then
        Exit;
      Inc(Pos_, Length(Pg.Bytes));
      if Shift <> 0 then
      begin
        if not CrcOk(Pg) then
          Exit;
        {$push}{$R-}{$Q-}
        PutLE32(Pg.Bytes, 18, Cardinal(Int64(Pg.Seq) + Shift));
        {$pop}
        PutLE32(Pg.Bytes, 22, PageCrc(Pg));
      end;
      if Dst.Write(Pg.Bytes[0], Length(Pg.Bytes)) <> Length(Pg.Bytes) then
        Exit;
    end;
    FreeAndNil(Dst);

    // The check: the header packets read back, and every page of sound the
    // old one but for its number
    Dst := AuOpenFile(AFileName, fmOpenRead or fmShareDenyWrite);
    if Dst.Size <> NewSound + (fFileSize - fSoundStart) then
      Exit;
    Ogg := TOggReader.Create(Dst, False);
    if (Ogg.Serial <> fSerial) or (not NextIs(Ogg, fIdPacket)) or (not NextIs(Ogg, Packet)) then
      Exit;
    if (not fOpus) and (not NextIs(Ogg, fSetup)) then
      Exit;
    FreeAndNil(Ogg);
    Seq := 0;
    Pos_ := 0;
    while Pos_ < NewSound do
    begin
      if (not ReadPageAt(Dst, Pos_, Pg2)) or (Pg2.Seq <> Seq) or (Pg2.Serial <> fSerial) or (not CrcOk(Pg2)) then
        Exit;
      Inc(Pos_, Length(Pg2.Bytes));
      {$push}{$R-}{$Q-}
      Inc(Seq);
      {$pop}
    end;
    if Pos_ <> NewSound then
      Exit;
    Pos_ := fSoundStart;
    while Pos_ < fFileSize do
    begin
      if (not ReadPageAt(Src, Pos_, Pg)) or (not ReadPageAt(Dst, Pos_ - fSoundStart + NewSound, Pg2)) then
        Exit;
      if not SamePage(Pg, Pg2) then
        Exit;
      {$push}{$R-}{$Q-}
      if Pg2.Seq <> Cardinal(Int64(Pg.Seq) + Shift) then
        Exit;
      {$pop}
      if CrcOk(Pg) <> CrcOk(Pg2) then
        Exit;
      Inc(Pos_, Length(Pg.Bytes));
    end;
    Result := True;
  except
    // a save answers with False, it never raises: the caller then leaves
    // the file as it is
    on E: Exception do
      Result := False;
  end;
  finally
    Ogg.Free;
    Src.Free;
    Dst.Free;
  end;
end;

initialization
  RegisterTagReader(OggFileMask, TOggTagReader);
end.
