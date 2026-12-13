{ =============================================================================
  AulumicNS tests - TestOggTags
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of Ogg files with Vorbis and Opus: the fields and properties are
  read; a save writes the fields that were edited and keeps every other
  comment, the vendor text and what follows the list byte for byte; the sound
  stays packet for packet, in pages that are numbered and checked anew; a
  picture is read, replaced and removed; the gains of an Opus stream are shown
  as ReplayGain values and written in their own form; and a file that is not
  laid out plainly, or whose comments were not read to their end, is never
  saved.
  =============================================================================}
unit TestOggTags;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestOggTags = class(TTestCase)
  private
    FDir: string;
    function Put(const AName: string; const AData: TBytes): string;
    function SetField(const AFile, AField, AValue: string): string;
    function Field(const AFile, AField: string): string;
    procedure CheckSoundKept(const AWhat: string; const AOld, ANew: TBytes; AOpus: Boolean);
    procedure CheckNotSaved(const AWhat: string; const AData: TBytes; AFieldsShown: Boolean);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AVorbisFileShowsItsFieldsAndProperties;
    procedure FieldsAreSavedAndTheSoundStays;
    procedure ASaveKeepsEveryCommentThatWasNotEdited;
    procedure ASaveWithoutAChangeLeavesTheFileAsItWas;
    procedure SeveralValuesAndFieldsRemoved;
    procedure TheCoverIsReadReplacedAndRemoved;
    procedure APictureOfAnotherProgramIsReadAndKept;
    procedure MorePagesInFrontGiveTheSoundNewNumbers;
    procedure AnOpusFileShowsItsFieldsAndProperties;
    procedure OpusGainsAreShownAndWrittenInTheirOwnForm;
    procedure AReaderOfTheTextAloneRefusesToSave;
    procedure AFileThatIsNotPlainIsNeverSaved;
    procedure CommentsNotReadToTheirEndAreNeverSaved;
    procedure ADamagedPageOfSoundKeepsItsDamage;
    procedure ACommentPacketOverTheLimitIsNotWritten;
    procedure TheGainsInBothForms;
    procedure AnEmptyCommentStaysWhileItsFieldIsNotEdited;
    procedure ARemovedOpusGainDoesNotBringAnOlderOneBack;
  end;

{ A comment packet: of Vorbis (with ATail behind the list - its first byte
  the end mark) or of Opus }
function OggCommentPacket(AOpus: Boolean; const AVendor: AnsiString; const ALines: array of AnsiString;
  const ATail: AnsiString): TBytes;
{ A Vorbis file of 0.6 s with this comment packet (nil: its own), in pages of
  at most AMaxSegs segments }
function OggVorbisFile(const AComment: TBytes; AMaxSegs: Integer = 255): TBytes;
{ A file laid out as an Opus file, with packets that are no sound, a second long }
function OggOpusFile(const ATags: TBytes): TBytes;

implementation

uses
  base64, ALOgg, ALDecVorbis, ALReaderVorbis, AudioTag, baseTag, tag_vorbis, file_ogg, TestOgg, TestHelpers;

{$I VorbisFixtures.inc}

const
  OPUS_PRESKIP = 312;

{$push}{$R-}{$Q-}
function Fnv(const B: TBytes): QWord;
var
  I: Integer;
begin
  Result := QWord($CBF29CE484222325);
  for I := 0 to High(B) do
    Result := (Result xor B[I]) * QWord($100000001B3);
end;
{$pop}

function StreamOf(const B: TBytes): TMemoryStream;
begin
  Result := TMemoryStream.Create;
  if Length(B) > 0 then
    Result.WriteBuffer(B[0], Length(B));
  Result.Position := 0;
end;

function BytesOfStream(S: TMemoryStream): TBytes;
begin
  Result := nil;
  SetLength(Result, S.Size);
  if S.Size > 0 then
    Move(S.Memory^, Result[0], S.Size);
end;

function TextOf(const B: TBytes): AnsiString;
begin
  Result := '';
  SetString(Result, PAnsiChar(@B[0]), Length(B));
end;

function BytesOfText(const S: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

function LE32Text(AValue: Cardinal): AnsiString;
begin
  Result := AnsiChar(AValue and $FF) + AnsiChar((AValue shr 8) and $FF) + AnsiChar((AValue shr 16) and $FF) +
    AnsiChar((AValue shr 24) and $FF);
end;

function BE32Text(AValue: Cardinal): AnsiString;
begin
  Result := AnsiChar((AValue shr 24) and $FF) + AnsiChar((AValue shr 16) and $FF) + AnsiChar((AValue shr 8) and $FF) +
    AnsiChar(AValue and $FF);
end;

{ A comment as it stands in a packet }
function Line(const AText: AnsiString): AnsiString;
begin
  Result := LE32Text(Length(AText)) + AText;
end;

function OggCommentPacket(AOpus: Boolean; const AVendor: AnsiString; const ALines: array of AnsiString;
  const ATail: AnsiString): TBytes;
var
  S: AnsiString;
  I: Integer;
begin
  if AOpus then S := 'OpusTags' else S := #3'vorbis';
  S := S + LE32Text(Length(AVendor)) + AVendor + LE32Text(Length(ALines));
  for I := 0 to High(ALines) do
    S := S + Line(ALines[I]);
  Result := BytesOfText(S + ATail);
end;

function OggVorbisFile(const AComment: TBytes; AMaxSegs: Integer): TBytes;
var
  Src: TOggReader;
  Decoder: TVorbisDecoder;
  Pk: TOggPacket;
  Packets: array of TBytes;
  N, I, Block, Prev: Integer;
  Pos, TrueEnd: Int64;
  Target: TMemoryStream;
  Maker: TOggMaker;
  Raw: RawByteString;
begin
  Raw := DecodeStringBase64(VORBIS_A_B64);
  Packets := nil;
  N := 0;
  Src := TOggReader.Create(StreamOf(BytesOfText(Raw)), True);
  try
    while Src.ReadPacket(Pk) do
    begin
      SetLength(Packets, N + 1);
      SetLength(Packets[N], Pk.Size);
      if Pk.Size > 0 then
        Move(Pk.Data^, Packets[N][0], Pk.Size);
      Inc(N);
    end;
    TrueEnd := Src.LastGranule;
  finally
    Src.Free;
  end;
  if Length(AComment) > 0 then
    Packets[1] := Copy(AComment);
  Target := TMemoryStream.Create;
  Maker := TOggMaker.Create(Target, 9001, AMaxSegs);
  Decoder := TVorbisDecoder.Create;
  try
    Decoder.ReadIdHeader(@Packets[0][0], Length(Packets[0]));
    Decoder.ReadSetupHeader(@Packets[2][0], Length(Packets[2]));
    Maker.Packet(Packets[0], 0);
    Maker.Flush;
    Maker.Packet(Packets[1], 0);
    Maker.Packet(Packets[2], 0);
    Maker.Flush;
    Pos := 0;
    Prev := 0;
    for I := 3 to N - 1 do
    begin
      Block := Decoder.PacketBlock(@Packets[I][0], Length(Packets[I]));
      if Prev > 0 then
        Inc(Pos, (Prev + Block) div 4);
      Prev := Block;
      if I = N - 1 then
        Maker.Packet(Packets[I], TrueEnd, True)
      else
        Maker.Packet(Packets[I], Pos);
    end;
    Maker.Flush(True);
    Result := BytesOfStream(Target);
  finally
    Decoder.Free;
    Maker.Free;
    Target.Free;
  end;
end;

function OggOpusFile(const ATags: TBytes): TBytes;
var
  Target: TMemoryStream;
  Maker: TOggMaker;
  I, J: Integer;
  One: TBytes;
begin
  Target := TMemoryStream.Create;
  Maker := TOggMaker.Create(Target, 4711, 255);
  try
    Maker.Packet(BytesOfText('OpusHead'#1#2 + AnsiChar(OPUS_PRESKIP and $FF) + AnsiChar(OPUS_PRESKIP shr 8) +
      #$80#$BB#0#0#0#0#0), 0);
    Maker.Flush;
    Maker.Packet(ATags, 0);
    Maker.Flush;
    One := nil;
    for I := 1 to 50 do
    begin
      SetLength(One, 60 + I * 7);
      for J := 0 to High(One) do
        One[J] := (I * 31 + J * 7) and $FF;
      Maker.Packet(One, Int64(I) * 960, I = 50);
    end;
    Maker.Flush(True);
    Result := BytesOfStream(Target);
  finally
    Maker.Free;
    Target.Free;
  end;
end;

{ Every page with its checksum, numbered one behind the other, to the last byte }
function PagesInOrder(const B: TBytes; out ACount: Integer): Boolean;
var
  At, Size, Segs, I: Integer;
  Stored, Seq: Cardinal;
  Page: TBytes;
begin
  Result := False;
  ACount := 0;
  At := 0;
  while At < Length(B) do
  begin
    if (At + 27 > Length(B)) or (B[At] <> Ord('O')) or (B[At + 1] <> Ord('g')) or (B[At + 2] <> Ord('g')) or
       (B[At + 3] <> Ord('S')) then
      Exit;
    Segs := B[At + 26];
    Size := 27 + Segs;
    if At + Size > Length(B) then
      Exit;
    for I := 0 to Segs - 1 do
      Inc(Size, B[At + 27 + I]);
    if At + Size > Length(B) then
      Exit;
    Page := Copy(B, At, Size);
    Stored := PCardinal(@Page[22])^;
    PCardinal(@Page[22])^ := 0;
    if NtoLE(OggCrc(0, @Page[0], Size)) <> Stored then
      Exit;
    Seq := LEtoN(PCardinal(@Page[18])^);
    if Seq <> Cardinal(ACount) then
      Exit;
    Inc(ACount);
    Inc(At, Size);
  end;
  Result := True;
end;

function VorbisHash(const AFile: TBytes): QWord;
var
  R: TVorbisReader;
  Buf, All: TBytes;
  Got, Len: Integer;
begin
  All := nil;
  Buf := nil;
  Len := 0;
  SetLength(Buf, 65536 * 6);
  R := TVorbisReader.CreateOnStream(StreamOf(AFile));
  try
    repeat
      Got := R.ReadData(@Buf[0], Length(Buf));
      if Got > 0 then
      begin
        SetLength(All, Len + Got);
        Move(Buf[0], All[Len], Got);
        Inc(Len, Got);
      end;
    until Got <= 0;
    if (R.DamagedFrames <> 0) or (R.PositionDrifts <> 0) then
      Exit(0);
  finally
    R.Free;
  end;
  Result := Fnv(All);
end;

function HasLine(const AFile: TBytes; const AText: AnsiString): Boolean;
begin
  Result := Pos(Line(AText), TextOf(AFile)) > 0;
end;

function CountFiles(const ADir: string): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(ADir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then Inc(Result);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
end;

{ A FLAC picture block as another program writes it, with its sizes said }
function PictureBlock(AKind: Integer; const AMime, ADesc, AData: AnsiString): AnsiString;
begin
  Result := BE32Text(AKind) + BE32Text(Length(AMime)) + AMime + BE32Text(Length(ADesc)) + ADesc +
    BE32Text(600) + BE32Text(600) + BE32Text(24) + BE32Text(0) + BE32Text(Length(AData)) + AData;
end;

{ Page number AIndex continues a packet and names no position }
function PageInside(const B: TBytes; AIndex: Integer): Boolean;
var
  At, Size, I, N: Integer;
begin
  At := 0;
  for N := 0 to AIndex - 1 do
  begin
    Size := 27 + B[At + 26];
    for I := 0 to B[At + 26] - 1 do
      Inc(Size, B[At + 27 + I]);
    Inc(At, Size);
  end;
  Result := (B[At + 5] and 1) = 1;
  for I := 6 to 13 do
    if B[At + I] <> $FF then
      Result := False;
end;

{ ---- TTestOggTags ---- }

procedure TTestOggTags.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestOggTags.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestOggTags.Put(const AName: string; const AData: TBytes): string;
begin
  Result := FDir + AName;
  WriteFileBytes(Result, AData);
end;

function TTestOggTags.SetField(const AFile, AField, AValue: string): string;
var
  R: TTagReader;
  I: Integer;
begin
  R := GetFileTagsObject(AFile);
  try
    if R.LoadFailed then
      Exit('not loaded');
    if AValue = '' then
    begin
      for I := R.Tags.Count - 1 downto 0 do
        if SameText(R.Tags.Frames[I].ID, AField) then
          R.Tags.Remove(R.Tags.Frames[I]);
    end
    else
      R.Tags.SetFrameValue(AField, AValue, TVorbisFrame);
    if R.UpdateFile then
      Result := ''
    else
      Result := 'not saved: ' + R.LastUpdateError;
  finally
    R.Free;
  end;
end;

function TTestOggTags.Field(const AFile, AField: string): string;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    Result := R.Tags.GetFrameValue(AField);
  finally
    R.Free;
  end;
end;

{ The new file has the sound of the old one, packet for packet with its
  positions, in pages that are in order }
procedure TTestOggTags.CheckSoundKept(const AWhat: string; const AOld, ANew: TBytes; AOpus: Boolean);
var
  A, B: TOggReader;
  Pa, Pb: TOggPacket;
  Skip, N, Pages: Integer;
  MoreA, MoreB: Boolean;
begin
  AssertTrue(AWhat + ': every page with its checksum and its number', PagesInOrder(ANew, Pages));
  if AOpus then Skip := 2 else Skip := 3;
  A := TOggReader.Create(StreamOf(AOld), True);
  B := TOggReader.Create(StreamOf(ANew), True);
  try
    N := 0;
    repeat
      MoreA := A.ReadPacket(Pa);
      MoreB := B.ReadPacket(Pb);
      AssertEquals(AWhat + ': as many packets', MoreA, MoreB);
      if not MoreA then
        Break;
      if (N <> 1) and (N >= 0) then
      begin
        AssertEquals(Format('%s: the size of packet %d', [AWhat, N]), Pa.Size, Pb.Size);
        AssertTrue(Format('%s: the bytes of packet %d', [AWhat, N]), CompareMem(Pa.Data, Pb.Data, Pa.Size));
      end;
      if N >= Skip then
      begin
        AssertEquals(Format('%s: the position of packet %d', [AWhat, N]), Pa.Granule, Pb.Granule);
        AssertEquals(Format('%s: the end mark of packet %d', [AWhat, N]), Pa.Last, Pb.Last);
      end;
      Inc(N);
    until False;
    AssertTrue(AWhat + ': it has sound', N > Skip + 10);
    AssertEquals(AWhat + ': nothing lost', 0, B.Gaps);
    AssertEquals(AWhat + ': the same end', A.LastGranule, B.LastGranule);
  finally
    A.Free;
    B.Free;
  end;
  if not AOpus then
    AssertEquals(AWhat + ': the samples', IntToHex(VORBIS_A_HASH, 16), IntToHex(VorbisHash(ANew), 16));
end;

{ A file the tag library must not write: a save is refused and the file stays }
procedure TTestOggTags.CheckNotSaved(const AWhat: string; const AData: TBytes; AFieldsShown: Boolean);
var
  F: string;
  R: TTagReader;
begin
  F := Put('n.ogg', AData);
  R := GetFileTagsObject(F);
  try
    AssertTrue(AWhat + ': its own reader', R is TOggTagReader);
    if AFieldsShown then
      AssertEquals(AWhat + ': the title is shown', 'A title', R.Tags.GetFrameValue('TITLE'));
    R.Tags.SetFrameValue('ALBUM', 'Another album', TVorbisFrame);
    AssertFalse(AWhat + ': the save is refused', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(AWhat + ': the file is as it was', Fnv(ReadFileBytes(F)) = Fnv(AData));
  AssertEquals(AWhat + ': no file of the save is left', 1, CountFiles(FDir));
  DeleteFile(F);
end;

procedure TTestOggTags.AVorbisFileShowsItsFieldsAndProperties;
var
  F: string;
  R: TTagReader;
begin
  F := Put('a.ogg', OggVorbisFile(OggCommentPacket(False, 'An encoder',
    ['TITLE=A title', 'Artist=An artist', 'ALBUMARTIST=A band', 'tracknumber=3', 'DATE=1999',
     'REPLAYGAIN_TRACK_GAIN=-6.50 dB', 'WORK=Suite', 'TITLE=Ein Titel mit '#$C3#$A4], #1)));
  R := GetFileTagsObject(F);
  try
    AssertTrue('Its own reader', R is TOggTagReader);
    AssertFalse(R.LoadFailed);
    AssertEquals(44100, R.MediaProperty.Sampling);
    AssertEquals(2, R.MediaProperty.Channels);
    AssertEquals('A lossy file has no bit depth', 0, R.MediaProperty.BitDepth);
    AssertEquals('0.6 s', Int64(600), R.Duration);
    AssertTrue('A bit rate', (R.MediaProperty.BitRate > 30) and (R.MediaProperty.BitRate < 400));
    AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals('An artist', R.Tags.GetFrameValue('ARTIST'));
    AssertEquals('A band', R.Tags.GetFrameValue('ALBUMARTIST'));
    AssertEquals('3', R.Tags.GetFrameValue('TRACKNUMBER'));
    AssertEquals('1999', R.Tags.GetFrameValue('DATE'));
    AssertEquals('-6.50 dB', R.Tags.GetFrameValue('REPLAYGAIN_TRACK_GAIN'));
    AssertEquals('Suite', R.Tags.GetFrameValue('WORK'));
    AssertEquals('Both titles', 8, R.Tags.Count);
    AssertEquals('The common tags', 'A title', R.GetCommonTags.Title);
  finally
    R.Free;
  end;
  { the same for the other names such a file has }
  AssertEquals('A title', Field(Put('a.oga', ReadFileBytes(F)), 'TITLE'));
end;

procedure TTestOggTags.FieldsAreSavedAndTheSoundStays;
var
  F: string;
  Plain, After: TBytes;
begin
  Plain := BytesOfText(DecodeStringBase64(VORBIS_A_B64));
  F := Put('a.ogg', Plain);
  AssertEquals('Saved', '', SetField(F, 'TITLE', 'A title for a file'));
  AssertEquals('', SetField(F, 'ALBUMARTIST', 'The band'));
  AssertEquals('', SetField(F, 'REPLAYGAIN_TRACK_GAIN', '-1.00 dB'));
  AssertEquals('', SetField(F, 'COMMENT', 'Gr'#$C3#$BC#$C3#$9F'e, '#$E4#$B8#$96#$E7#$95#$8C));
  AssertEquals('A title for a file', Field(F, 'TITLE'));
  AssertEquals('The band', Field(F, 'ALBUMARTIST'));
  AssertEquals('-1.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('Gr'#$C3#$BC#$C3#$9F'e, '#$E4#$B8#$96#$E7#$95#$8C, Field(F, 'COMMENT'));
  After := ReadFileBytes(F);
  AssertTrue('The comments as other programs read them', HasLine(After, 'TITLE=A title for a file'));
  AssertTrue(HasLine(After, 'ALBUMARTIST=The band'));
  AssertTrue(HasLine(After, 'REPLAYGAIN_TRACK_GAIN=-1.00 dB'));
  AssertEquals('No file of the save is left', 1, CountFiles(FDir));
  CheckSoundKept('after four saves', Plain, After, False);
end;

procedure TTestOggTags.ASaveKeepsEveryCommentThatWasNotEdited;
var
  F: string;
  Before, After: TBytes;
  Text: AnsiString;
  P1, P2, P3, P4, P5, P6: Integer;
begin
  { names in small letters, a line without a name, text that is no UTF-8, a
    name without a value, two values of one field, and padding behind the
    end mark }
  Before := OggVorbisFile(OggCommentPacket(False, 'An encoder '#$E9' 1.0',
    ['Title=A title', 'no name here', 'ARTIST=Caf'#$E9, 'MOOD=', 'GENRE=Jazz', 'ALBUM=An album', 'genre=Fusion',
     'X-OWN=kept'], #1#0#0#0#0#0#0#0#0#0#0));
  F := Put('a.ogg', Before);
  AssertEquals('Shown as text', 'Caf'#$C3#$A9, Field(F, 'ARTIST'));
  AssertEquals('Saved', '', SetField(F, 'ALBUM', 'Another album'));
  After := ReadFileBytes(F);
  Text := TextOf(After);
  P1 := Pos(Line('Title=A title'), Text);
  P2 := Pos(Line('no name here'), Text);
  P3 := Pos(Line('ARTIST=Caf'#$E9), Text);
  P4 := Pos(Line('MOOD='), Text);
  P5 := Pos(Line('GENRE=Jazz'), Text);
  P6 := Pos(Line('ALBUM=Another album'), Text);
  AssertTrue('Every comment is there, in its order', (P1 > 0) and (P2 > P1) and (P3 > P2) and (P4 > P3) and
    (P5 > P4) and (P6 > P5));
  AssertTrue(Pos(Line('genre=Fusion'), Text) > P6);
  AssertTrue(Pos(Line('X-OWN=kept'), Text) > P6);
  AssertEquals('The old value is gone', 0, Pos('ALBUM=An album', Text));
  AssertTrue('The vendor text as its bytes', Pos(LE32Text(16) + 'An encoder '#$E9' 1.0' + LE32Text(8), Text) > 0);
  AssertTrue('The end mark and the padding', Pos(Line('X-OWN=kept') + #1#0#0#0#0#0#0#0#0#0#0#5'vorbis', Text) > 0);
  CheckSoundKept('a save of one field', Before, After, False);

  { a field with two values, one of them changed: both are written, under the first name }
  AssertEquals('', SetField(F, 'GENRE', 'Bebop'));
  Text := TextOf(ReadFileBytes(F));
  AssertTrue('Both values where the first one stood', Pos(Line('GENRE=Bebop') + Line('GENRE=Fusion'), Text) > 0);
  AssertEquals('The second line of the field is gone from its place', 0, Pos('genre=Fusion', Text));
  AssertEquals(0, Pos('GENRE=Jazz', Text));
  AssertTrue('The others stay', (Pos(Line('ARTIST=Caf'#$E9), Text) > 0) and (Pos(Line('MOOD='), Text) > 0));
end;

procedure TTestOggTags.ASaveWithoutAChangeLeavesTheFileAsItWas;
var
  F: string;
  Before: TBytes;
  R: TTagReader;
begin
  { in small pages: a save that wrote the header packets anew would lay them out otherwise }
  Before := OggVorbisFile(OggCommentPacket(False, 'An encoder', ['TITLE=A title', 'odd line'], #1), 3);
  F := Put('a.ogg', Before);
  R := GetFileTagsObject(F);
  try
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('Byte for byte', Fnv(ReadFileBytes(F)) = Fnv(Before));
  AssertEquals(Length(Before), Length(ReadFileBytes(F)));
  { the reader's own save, asked directly }
  R := GetFileTagsObject(F);
  try
    AssertTrue('Saved', R.SaveToFile(FDir + 'copy.ogg'));
  finally
    R.Free;
  end;
  AssertEquals(Length(Before), Length(ReadFileBytes(FDir + 'copy.ogg')));
  AssertTrue('Byte for byte', Fnv(ReadFileBytes(FDir + 'copy.ogg')) = Fnv(Before));
  DeleteFile(FDir + 'copy.ogg');
  { and with the same value set again }
  AssertEquals('', SetField(F, 'TITLE', 'A title'));
  AssertTrue('Byte for byte', Fnv(ReadFileBytes(F)) = Fnv(Before));
end;

procedure TTestOggTags.SeveralValuesAndFieldsRemoved;
var
  F: string;
  Before: TBytes;
  R: TTagReader;
  Fr: TVorbisFrame;
  Text: AnsiString;
begin
  Before := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title', 'ARTIST=One', 'ALBUM=An album'], #1));
  F := Put('a.ogg', Before);
  { a second artist }
  R := GetFileTagsObject(F);
  try
    Fr := TVorbisFrame.Create('ARTIST');
    Fr.AsString := 'Two';
    R.Tags.Add(Fr);
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  Text := TextOf(ReadFileBytes(F));
  AssertTrue('Both, one behind the other', Pos(Line('ARTIST=One') + Line('ARTIST=Two'), Text) > 0);
  { a field emptied }
  AssertEquals('', SetField(F, 'ALBUM', ''));
  Text := TextOf(ReadFileBytes(F));
  AssertEquals(0, Pos('ALBUM=', Text));
  AssertEquals('', SetField(F, 'ARTIST', ''));
  AssertEquals('', SetField(F, 'TITLE', ''));
  Text := TextOf(ReadFileBytes(F));
  AssertTrue('An empty list, and the end mark', Pos(#3'vorbis' + LE32Text(1) + 'v' + LE32Text(0) + #1, Text) > 0);
  CheckSoundKept('every field removed', Before, ReadFileBytes(F), False);
  { a name no comment may have }
  AssertTrue('Refused', SetField(F, 'BAD=NAME', 'x') <> '');
  AssertTrue('And the file stays', Pos(#3'vorbis' + LE32Text(1) + 'v' + LE32Text(0) + #1, TextOf(ReadFileBytes(F))) > 0);
end;

procedure TTestOggTags.TheCoverIsReadReplacedAndRemoved;
var
  F: string;
  Before: TBytes;
  First, Second, Got: AnsiString;
  R: TTagReader;
  Pic: TImageElement;
  Mime: string;

  procedure SetCover(const AData: AnsiString; const AMime: string);
  begin
    R := GetFileTagsObject(F);
    try
      R.Tags.ClearImages;
      if AData <> '' then
      begin
        Pic := TImageElement.Create;
        Pic.MIMEType := AMime;
        Pic.PictureType := 3;
        Pic.Image.WriteBuffer(AData[1], Length(AData));
        Pic.Image.Position := 0;
        R.Tags.AddImage(Pic);
      end;
      AssertTrue('Saved', R.UpdateFile);
    finally
      R.Free;
    end;
  end;

  function CoverOf(out AMime: string): AnsiString;
  var
    Rd: TTagReader;
  begin
    Result := '';
    AMime := '';
    Rd := GetFileTagsObject(F);
    try
      if Rd.Tags.ImageCount > 0 then
      begin
        SetLength(Result, Rd.Tags.Images[0].Image.Size);
        Rd.Tags.Images[0].Image.Position := 0;
        Rd.Tags.Images[0].Image.ReadBuffer(Result[1], Length(Result));
        AMime := Rd.Tags.Images[0].MIMEType;
        AssertEquals('The front cover', 3, Rd.Tags.Images[0].PictureType);
        AssertEquals('One picture', 1, Rd.Tags.ImageCount);
      end;
    finally
      Rd.Free;
    end;
  end;

begin
  First := #$FF#$D8#$FF#$E0 + StringOfChar(#3, 3000) + #0#0;
  Second := #$89'PNG'#13#10#26#10 + StringOfChar(#9, 500);
  Before := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title', 'ALBUM=An album'], #1));
  F := Put('a.ogg', Before);
  AssertEquals('None yet', '', CoverOf(Mime));

  SetCover(First, 'image/jpeg');
  Got := CoverOf(Mime);
  AssertTrue('The picture as it was given', Got = First);
  AssertEquals('image/jpeg', Mime);
  AssertTrue('As a picture block in base64', Pos('METADATA_BLOCK_PICTURE=AAAAAwAAAAppbWFnZS9qcGVn', TextOf(ReadFileBytes(F))) > 0);
  AssertEquals('The fields stay', 'A title', Field(F, 'TITLE'));
  CheckSoundKept('with a picture', Before, ReadFileBytes(F), False);

  { a field edited: the picture stays as its bytes }
  Got := TextOf(ReadFileBytes(F));
  Got := Copy(Got, Pos('METADATA_BLOCK_PICTURE=', Got), 4000);
  AssertEquals('', SetField(F, 'ALBUM', 'Another album'));
  AssertTrue(Pos(Got, TextOf(ReadFileBytes(F))) > 0);

  SetCover(Second, 'image/png');
  Got := CoverOf(Mime);
  AssertTrue('The new picture', Got = Second);
  AssertEquals('image/png', Mime);
  AssertEquals('Another album', Field(F, 'ALBUM'));

  SetCover('', '');
  AssertEquals('No picture', '', CoverOf(Mime));
  AssertEquals(0, Pos('METADATA_BLOCK_PICTURE', TextOf(ReadFileBytes(F))));
  AssertEquals('A title', Field(F, 'TITLE'));
  CheckSoundKept('without its picture', Before, ReadFileBytes(F), False);
end;

procedure TTestOggTags.APictureOfAnotherProgramIsReadAndKept;
var
  F: string;
  Before: TBytes;
  Jpeg, Block, Old, Text: AnsiString;
  R: TTagReader;
begin
  Jpeg := #$FF#$D8#$FF#$E0 + StringOfChar(#7, 700);
  Block := EncodeStringBase64(PictureBlock(3, 'image/jpeg', 'Front', Jpeg));
  Old := EncodeStringBase64(Jpeg);
  { a picture block with its sizes and a description; a picture of the old
    kind; and a block that is none }
  Before := OggVorbisFile(OggCommentPacket(False, 'v',
    ['TITLE=A title', 'METADATA_BLOCK_PICTURE=' + Block, 'COVERART=' + Old, 'METADATA_BLOCK_PICTURE=!!!no picture'],
    #1));
  F := Put('a.ogg', Before);
  R := GetFileTagsObject(F);
  try
    AssertEquals('Two pictures', 2, R.Tags.ImageCount);
    AssertEquals('image/jpeg', R.Tags.Images[0].MIMEType);
    AssertEquals('Front', R.Tags.Images[0].Description);
    AssertEquals(Int64(Length(Jpeg)), R.Tags.Images[0].Image.Size);
    AssertEquals(Int64(Length(Jpeg)), R.Tags.Images[1].Image.Size);
    AssertEquals('Only the title is a field', 1, R.Tags.Count);
  finally
    R.Free;
  end;
  AssertEquals('', SetField(F, 'TITLE', 'Another title'));
  Text := TextOf(ReadFileBytes(F));
  AssertTrue('Each as it was', Pos(Line('METADATA_BLOCK_PICTURE=' + Block) + Line('COVERART=' + Old) +
    Line('METADATA_BLOCK_PICTURE=!!!no picture'), Text) > 0);
end;

procedure TTestOggTags.MorePagesInFrontGiveTheSoundNewNumbers;
var
  F: string;
  Before, Big, Back: TBytes;
  Large: AnsiString;
  R: TTagReader;
  Pic: TImageElement;
  PagesBefore, PagesBig, PagesBack, I: Integer;
begin
  Before := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title'], #1), 40);
  AssertTrue(PagesInOrder(Before, PagesBefore));
  F := Put('a.ogg', Before);
  { a picture of 300,000 bytes: the comment packet runs over many pages }
  Large := #$FF#$D8#$FF#$E0;
  SetLength(Large, 300000);
  for I := 5 to Length(Large) do
    Large[I] := AnsiChar((I * 7 + I div 251) and $FF);
  R := GetFileTagsObject(F);
  try
    Pic := TImageElement.Create;
    Pic.MIMEType := 'image/jpeg';
    Pic.PictureType := 3;
    Pic.Image.WriteBuffer(Large[1], Length(Large));
    Pic.Image.Position := 0;
    R.Tags.AddImage(Pic);
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  Big := ReadFileBytes(F);
  AssertTrue(PagesInOrder(Big, PagesBig));
  AssertTrue(Format('More pages than before (%d, %d)', [PagesBefore, PagesBig]), PagesBig >= PagesBefore + 6);
  CheckSoundKept('with a large picture', Before, Big, False);
  { the third page lies inside the comment packet: it continues a packet and ends none, so it names no position }
  I := Length(Before);
  PagesBefore := PagesBefore + 0;
  AssertTrue('A page inside the packet', PageInside(Big, 2));
  R := GetFileTagsObject(F);
  try
    AssertEquals(1, R.Tags.ImageCount);
    AssertEquals(Int64(Length(Large)), R.Tags.Images[0].Image.Size);
    { and without it again: fewer pages, the numbers go back }
    R.Tags.ClearImages;
    AssertTrue('Saved', R.UpdateFile);
  finally
    R.Free;
  end;
  Back := ReadFileBytes(F);
  AssertTrue(PagesInOrder(Back, PagesBack));
  AssertEquals('The pages of the file as it began', PagesBefore, PagesBack);
  AssertEquals('And its size', Length(Before), Length(Back));
  CheckSoundKept('the picture taken out', Before, Back, False);
end;

procedure TTestOggTags.AnOpusFileShowsItsFieldsAndProperties;
var
  F: string;
  Before: TBytes;
  R: TTagReader;
  Text: AnsiString;
begin
  { padding behind the list, as the format allows }
  Before := OggOpusFile(OggCommentPacket(True, 'An Opus encoder', ['TITLE=A title', 'artist=An artist'],
    #0#0#0#0#0#0#0#0));
  F := Put('a.opus', Before);
  R := GetFileTagsObject(F);
  try
    AssertTrue('Its own reader', R is TOggTagReader);
    AssertFalse(R.LoadFailed);
    AssertEquals('What Opus is decoded to', 48000, R.MediaProperty.Sampling);
    AssertEquals(2, R.MediaProperty.Channels);
    AssertEquals(0, R.MediaProperty.BitDepth);
    AssertEquals('A second without what is skipped at the start', Int64(993), R.Duration);
    AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals('An artist', R.Tags.GetFrameValue('ARTIST'));
  finally
    R.Free;
  end;
  AssertEquals('Saved', '', SetField(F, 'ALBUM', 'An album'));
  AssertEquals('An album', Field(F, 'ALBUM'));
  Text := TextOf(ReadFileBytes(F));
  AssertTrue('The comments, the new one last, and the padding',
    Pos('OpusTags' + LE32Text(15) + 'An Opus encoder' + LE32Text(3) + Line('TITLE=A title') + Line('artist=An artist') +
      Line('ALBUM=An album') + #0#0#0#0#0#0#0#0, Text) > 0);
  CheckSoundKept('an Opus file', Before, ReadFileBytes(F), True);
  { the same file under the name .ogg }
  AssertEquals('A title', Field(Put('b.ogg', Before), 'TITLE'));
end;

procedure TTestOggTags.OpusGainsAreShownAndWrittenInTheirOwnForm;
var
  F: string;
  Before: TBytes;
  Text: AnsiString;
begin
  Before := OggOpusFile(OggCommentPacket(True, 'v',
    ['TITLE=A title', 'R128_TRACK_GAIN=-1280', 'REPLAYGAIN_TRACK_GAIN=-9.99 dB', 'REPLAYGAIN_TRACK_PEAK=0.500000'], ''));
  F := Put('a.opus', Before);
  AssertEquals('-1280 / 256 dB towards -23 LUFS is 0 dB towards -18', '0.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('The peak as it is', '0.500000', Field(F, 'REPLAYGAIN_TRACK_PEAK'));
  AssertEquals('No album gain', '', Field(F, 'REPLAYGAIN_ALBUM_GAIN'));

  AssertEquals('Saved', '', SetField(F, 'REPLAYGAIN_TRACK_GAIN', '-3.00 dB'));
  AssertEquals('', SetField(F, 'REPLAYGAIN_ALBUM_GAIN', '+1.50 dB'));
  Text := TextOf(ReadFileBytes(F));
  AssertTrue('-8 dB in 256ths', Pos(Line('R128_TRACK_GAIN=-2048'), Text) > 0);
  AssertTrue('-3.5 dB in 256ths', Pos(Line('R128_ALBUM_GAIN=-896'), Text) > 0);
  AssertEquals('No album gain under the other name', 0, Pos('REPLAYGAIN_ALBUM_GAIN', Text));
  AssertTrue('The line of another program stays where it is', Pos(Line('REPLAYGAIN_TRACK_GAIN=-9.99 dB'), Text) > 0);
  AssertEquals('-3.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('1.50 dB', Field(F, 'REPLAYGAIN_ALBUM_GAIN'));
  { no number: nothing is saved }
  AssertTrue('Refused', SetField(F, 'REPLAYGAIN_TRACK_GAIN', 'loud') <> '');
  AssertEquals('-3.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  { a gain removed }
  AssertEquals('', SetField(F, 'REPLAYGAIN_ALBUM_GAIN', ''));
  AssertEquals(0, Pos('R128_ALBUM_GAIN', TextOf(ReadFileBytes(F))));
  CheckSoundKept('an Opus file with its gains', Before, ReadFileBytes(F), True);

  { in a Vorbis file the gains keep their names }
  F := Put('a.ogg', OggVorbisFile(OggCommentPacket(False, 'v', ['R128_TRACK_GAIN=-1280'], #1)));
  AssertEquals('', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  AssertEquals('-1280', Field(F, 'R128_TRACK_GAIN'));
  AssertEquals('', SetField(F, 'REPLAYGAIN_TRACK_GAIN', '-3.00 dB'));
  AssertTrue(HasLine(ReadFileBytes(F), 'REPLAYGAIN_TRACK_GAIN=-3.00 dB'));
end;

procedure TTestOggTags.AReaderOfTheTextAloneRefusesToSave;
var
  F: string;
  Before: TBytes;
  R: TTagReader;
begin
  Before := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title',
    'METADATA_BLOCK_PICTURE=' + EncodeStringBase64(PictureBlock(3, 'image/jpeg', '', #$FF#$D8#$FF#$E0'picture'))], #1));
  F := Put('a.ogg', Before);
  R := GetFileTagsObject(F, True);
  try
    AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals('The picture is not loaded', 0, R.Tags.ImageCount);
    AssertEquals('And is no field', 1, R.Tags.Count);
    R.Tags.SetFrameValue('TITLE', 'Another', TVorbisFrame);
    AssertFalse('It refuses to save', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('The file is as it was', Fnv(ReadFileBytes(F)) = Fnv(Before));
end;

procedure TTestOggTags.AFileThatIsNotPlainIsNeverSaved;
var
  Good, Odd, Second: TBytes;
  I: Integer;
begin
  Good := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title'], #1));
  { another stream behind this one }
  Second := OggOpusFile(OggCommentPacket(True, 'v', ['TITLE=The second'], ''));
  Odd := Copy(Good);
  SetLength(Odd, Length(Good) + Length(Second));
  Move(Second[0], Odd[Length(Good)], Length(Second));
  CheckNotSaved('a stream behind this one', Odd, True);
  { bytes that are no page behind the last one }
  Odd := Copy(Good);
  SetLength(Odd, Length(Good) + 12);
  for I := 0 to 11 do
    Odd[Length(Good) + I] := Ord('J');
  CheckNotSaved('bytes behind the last page', Odd, True);
  { bytes in front of the first page }
  Odd := nil;
  SetLength(Odd, Length(Good) + 10);
  FillChar(Odd[0], 10, Ord('J'));
  Move(Good[0], Odd[10], Length(Good));
  CheckNotSaved('bytes in front of the first page', Odd, True);
  { the sound cut off inside a page }
  Odd := Copy(Good, 0, Length(Good) - 50);
  CheckNotSaved('a file cut off', Odd, True);
end;

procedure TTestOggTags.CommentsNotReadToTheirEndAreNeverSaved;
var
  Packet: TBytes;
begin
  { no end mark behind the list }
  CheckNotSaved('no end mark', OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title'], #0)), True);
  CheckNotSaved('nothing behind the list', OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title'], '')), True);
  { a list that says it has more than there is }
  Packet := OggCommentPacket(False, 'v', ['TITLE=A title', 'ALBUM=An album'], #1);
  Packet[7 + 4 + 1] := 5;
  CheckNotSaved('fewer comments than counted', OggVorbisFile(Packet), False);
  { a comment longer than the packet }
  Packet := OggCommentPacket(False, 'v', ['TITLE=A title', 'ALBUM=An album'], #1);
  Packet[7 + 4 + 1 + 4 + 2] := 1;
  CheckNotSaved('a comment that does not fit', OggVorbisFile(Packet), False);
  { the same for Opus, which has no end mark }
  Packet := OggCommentPacket(True, 'v', ['TITLE=A title', 'ALBUM=An album'], '');
  Packet[8 + 4 + 1] := 5;
  CheckNotSaved('an Opus list that is cut short', OggOpusFile(Packet), False);
  { a packet that is no comment packet }
  CheckNotSaved('no comment packet', OggVorbisFile(BytesOfText(#3'vorbiX' + LE32Text(0) + LE32Text(0) + #1)), False);
end;

procedure TTestOggTags.ADamagedPageOfSoundKeepsItsDamage;
var
  F: string;
  Good, Hurt, After: TBytes;
  At, I, Pages: Integer;
  R: TTagReader;
  Pic: TImageElement;
  Large: AnsiString;
begin
  Good := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title'], #1), 30);
  { a byte inside the sound of a page in the second half }
  At := Length(Good) * 2 div 3;
  Hurt := Copy(Good);
  Hurt[At] := Hurt[At] xor $40;
  AssertFalse('The file has a page with a wrong checksum', PagesInOrder(Hurt, Pages));

  { as many pages in front as before: the page is copied as it is }
  F := Put('a.ogg', Hurt);
  AssertEquals('Saved', '', SetField(F, 'ALBUM', 'An album'));
  After := ReadFileBytes(F);
  AssertEquals('An album', Field(F, 'ALBUM'));
  AssertEquals('Longer by the comment', Length(Hurt) + 4 + Length('ALBUM=An album'), Length(After));
  I := Length(After) - Length(Hurt);
  AssertTrue('The sound byte for byte, the damage with it',
    CompareMem(@After[Length(After) - (Length(Hurt) - 4000)], @Hurt[4000], Length(Hurt) - 4000));
  AssertTrue(I > 0);

  { more pages in front: the page would need a new number and with it a new
    checksum, which would hide the damage - the save is refused }
  Large := #$FF#$D8#$FF#$E0 + StringOfChar(#1, 120000);
  R := GetFileTagsObject(F);
  try
    Pic := TImageElement.Create;
    Pic.MIMEType := 'image/jpeg';
    Pic.PictureType := 3;
    Pic.Image.WriteBuffer(Large[1], Length(Large));
    Pic.Image.Position := 0;
    R.Tags.AddImage(Pic);
    AssertFalse('Refused', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('The file is as it was', Fnv(ReadFileBytes(F)) = Fnv(After));
  AssertEquals('No file of the save is left', 1, CountFiles(FDir));
end;

procedure TTestOggTags.ACommentPacketOverTheLimitIsNotWritten;
var
  F: string;
  Before: TBytes;
  Keep: Int64;
begin
  Before := OggVorbisFile(OggCommentPacket(False, 'v', ['TITLE=A title'], #1));
  F := Put('a.ogg', Before);
  Keep := OggTagMaxBytes;
  OggTagMaxBytes := 2000;
  try
    AssertEquals('A short one is', '', SetField(F, 'ALBUM', 'An album'));
    AssertTrue('A long one is not', SetField(F, 'COMMENT', StringOfChar('x', 3000)) <> '');
  finally
    OggTagMaxBytes := Keep;
  end;
  AssertEquals('An album', Field(F, 'ALBUM'));
  AssertEquals('', Field(F, 'COMMENT'));
end;

procedure TTestOggTags.TheGainsInBothForms;
var
  S: string;
begin
  AssertTrue(OggGainFromR128('0', S));
  AssertEquals('5.00 dB', S);
  AssertTrue(OggGainFromR128(' -2048 ', S));
  AssertEquals('-3.00 dB', S);
  AssertFalse(OggGainFromR128('1.5', S));
  AssertFalse(OggGainFromR128('99999', S));
  AssertFalse(OggGainFromR128('', S));
  AssertTrue(OggGainToR128('-3.00 dB', S));
  AssertEquals('-2048', S);
  AssertTrue(OggGainToR128('+5 db', S));
  AssertEquals('0', S);
  AssertTrue(OggGainToR128('-6,5', S));
  AssertEquals('-2944', S);
  AssertTrue('Kept inside what the form can hold', OggGainToR128('400 dB', S));
  AssertEquals('32767', S);
  AssertFalse(OggGainToR128('', S));
  AssertFalse(OggGainToR128('dB', S));
  AssertFalse(OggGainToR128('NaN', S));
end;

{ ARTIST= beside ARTIST=A: both stay, each at its place, while another field
  is edited; editing the field itself writes its values anew }
procedure TTestOggTags.AnEmptyCommentStaysWhileItsFieldIsNotEdited;
var
  F: string;
  Raw: RawByteString;
  B: TBytes;
begin
  F := Put('empty.ogg', OggVorbisFile(OggCommentPacket(False, 'An encoder',
    ['ARTIST=', 'TITLE=A title', 'ARTIST=An artist', 'MOOD=', 'ALBUM='], #1)));
  AssertEquals('', SetField(F, 'TITLE', 'Another title'));
  B := ReadFileBytes(F);
  Raw := '';
  SetString(Raw, PAnsiChar(@B[0]), Length(B));
  AssertTrue('the empty comment in front stays', Pos(#7#0#0#0'ARTIST='#19#0#0#0'TITLE=Another title', Raw) > 0);
  AssertTrue('the one with the value follows', Pos(#16#0#0#0'ARTIST=An artist'#5#0#0#0'MOOD='#6#0#0#0'ALBUM=', Raw) > 0);
  AssertEquals('An artist', Field(F, 'ARTIST'));
  { the field itself edited: its comments are its values }
  AssertEquals('', SetField(F, 'ARTIST', 'Someone else'));
  B := ReadFileBytes(F);
  SetString(Raw, PAnsiChar(@B[0]), Length(B));
  AssertTrue('the new value', Pos('ARTIST=Someone else', Raw) > 0);
  AssertEquals('and no empty one of that field', 0, Pos(#7#0#0#0'ARTIST='#19, Raw));
  AssertTrue('the other empty ones stay', Pos(#5#0#0#0'MOOD='#6#0#0#0'ALBUM=', Raw) > 0);
end;

{ An Opus file with its own gain and one under the ReplayGain name: taking
  the gain away takes both, so nothing comes back at the next read; a new
  value is written in the Opus form and leaves the other line where it is }
procedure TTestOggTags.ARemovedOpusGainDoesNotBringAnOlderOneBack;
var
  F: string;
  Raw: RawByteString;
  B: TBytes;
begin
  F := Put('gain.opus', OggOpusFile(OggCommentPacket(True, 'An encoder',
    ['TITLE=A title', 'REPLAYGAIN_TRACK_GAIN=-9.00 dB', 'R128_TRACK_GAIN=-512',
     'REPLAYGAIN_ALBUM_GAIN=-8.00 dB', 'R128_ALBUM_GAIN=256'], '')));
  AssertEquals('the Opus value is the one shown', '3.00 dB', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  { another field edited: every gain comment stays as it was }
  AssertEquals('', SetField(F, 'TITLE', 'Another title'));
  B := ReadFileBytes(F);
  Raw := '';
  SetString(Raw, PAnsiChar(@B[0]), Length(B));
  AssertTrue(Pos('REPLAYGAIN_TRACK_GAIN=-9.00 dB', Raw) > 0);
  AssertTrue(Pos('R128_TRACK_GAIN=-512', Raw) > 0);
  { the track gain removed }
  AssertEquals('', SetField(F, 'REPLAYGAIN_TRACK_GAIN', ''));
  AssertEquals('no track gain is left', '', Field(F, 'REPLAYGAIN_TRACK_GAIN'));
  B := ReadFileBytes(F);
  SetString(Raw, PAnsiChar(@B[0]), Length(B));
  AssertEquals(0, Pos('TRACK_GAIN', Raw));
  AssertTrue('the album gain was not touched', (Pos('REPLAYGAIN_ALBUM_GAIN=-8.00 dB', Raw) > 0) and
    (Pos('R128_ALBUM_GAIN=256', Raw) > 0));
  { the album gain changed: written in the Opus form }
  AssertEquals('', SetField(F, 'REPLAYGAIN_ALBUM_GAIN', '-1.00 dB'));
  AssertEquals('-1.00 dB', Field(F, 'REPLAYGAIN_ALBUM_GAIN'));
  B := ReadFileBytes(F);
  SetString(Raw, PAnsiChar(@B[0]), Length(B));
  AssertTrue(Pos('R128_ALBUM_GAIN=-1536', Raw) > 0);
  AssertTrue('the line of the other program stays', Pos('REPLAYGAIN_ALBUM_GAIN=-8.00 dB', Raw) > 0);
end;

initialization
  RegisterTest(TTestOggTags);

end.
