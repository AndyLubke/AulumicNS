unit TestTags;

{ ==============================================================================
  Aulumic Converter tests - TestTags
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags and pictures of a source in the new file: from a Vorbis comment
  and from an ID3 tag into every kind of file the converter writes, a track
  of a cue sheet with what its sheet says, and what is left out on purpose.
  The source files are written here and tagged with the tag units; the new
  files are read as a player reads them.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACConvert, ACWriters, ACTags, ACFileList;

type
  TTestTags = class(TTestCase)
  private
    FDir: string;
    FOpt: TConvertOptions;
    FRes: TConvertResult;
    function Picture: TBytes;
    procedure MakeWav(const AName: string; AChannels, AFrames: Integer);
    procedure MakeTaggedFlac(const AName: string; AFrames: Integer = 20000);
    procedure MakeTaggedWav(const AName: string);
    procedure WriteText(const AName, AText: string);
    function Convert(const ASource, ATarget: string; ATargetKind: TConvertTarget): Boolean;
    function FieldsOf(const AName: string): string;
    procedure CheckUsualFields(const AName, AWhere: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheSizeOfAPictureIsRead;
    procedure AVorbisCommentGoesIntoAFlacFile;
    procedure AVorbisCommentGoesIntoWavAiffAndDsf;
    procedure AnId3TagGoesIntoAFlacFile;
    procedure AnId3TagStaysAsItIsInAnotherId3File;
    procedure TheChunksOfTheNewFilesAddUp;
    procedure AFileWithoutTagsGetsNone;
    procedure TagsCanBeLeftOut;
    procedure ReplayGainIsLeftOutWhenTheLevelChanges;
    procedure ATrackOfACueSheetGetsWhatItsSheetSays;
    procedure AFileWithACueSheetIsListedAsItsTracks;
    procedure ACueFileIsListedAsTheMusicItNames;
    procedure ANameForTheNewFile;
    procedure AFileThatReadsOtherwiseIsNoticed;
    procedure AVorbisCommentGoesIntoAnApeFile;
    procedure AnId3TagGoesIntoAnApeFile;
    procedure TheTagsOfAnApeFileGoIntoOtherFiles;
    procedure ATrackOfACueSheetBecomesAnApeFile;
    procedure ManyFieldsGoIntoAnApeFile;
  end;

implementation

uses
  AuAudioTypes, AudioTag, basetag, tag_vorbis, tag_id3v2, ALMetadata, ALCueSheet;

const
  MB_ID = '0f6a7d3c-1111-2222-3333-444455556666';

procedure DeleteTree(const ADir: string);
var
  SR: TSearchRec;
  D: string;
begin
  D := IncludeTrailingPathDelimiter(ADir);
  if not DirectoryExists(D) then Exit;
  if FindFirst(D + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Name = '.') or (SR.Name = '..') then Continue;
      if (SR.Attr and faDirectory) <> 0 then DeleteTree(D + SR.Name)
      else DeleteFile(D + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(D));
end;

procedure TTestTags.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-tags-' + IntToStr(GetProcessID) +
    PathDelim;
  DeleteTree(FDir);
  ForceDirectories(FDir);
  ForgetCueSheets;
  FOpt := DefaultConvertOptions;
end;

procedure TTestTags.TearDown;
begin
  DeleteTree(FDir);
  ForgetCueSheets;
end;

{ The head of a PNG picture of 3 x 2 pixels, and some bytes behind it }
function TTestTags.Picture: TBytes;
const
  HEAD: array[0..25] of Byte = ($89, $50, $4E, $47, $0D, $0A, $1A, $0A, 0, 0, 0, 13, $49, $48, $44, $52,
    0, 0, 0, 3, 0, 0, 0, 2, 8, 2);
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, 900);
  Move(HEAD[0], Result[0], SizeOf(HEAD));
  for I := SizeOf(HEAD) to High(Result) do Result[I] := (I * 7) and $FF;
end;

procedure TTestTags.MakeWav(const AName: string; AChannels, AFrames: Integer);
var
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
  I, C, V, P: Integer;
begin
  Buf := nil;
  SetLength(Buf, AFrames * AChannels * 2);
  P := 0;
  for I := 0 to AFrames - 1 do
    for C := 0 to AChannels - 1 do
    begin
      V := Round(9000 * Sin(2 * Pi * (300 + 100 * C) * I / 44100));
      Buf[P] := V and $FF;
      Buf[P + 1] := (V shr 8) and $FF;
      Inc(P, 2);
    end;
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TWavWriter.Create(F, 44100, AChannels, 16, UsualChannelMask(AChannels), Length(Buf));
    try
      W.Write(@Buf[0], Length(Buf));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestTags.MakeTaggedFlac(const AName: string; AFrames: Integer);
var
  Opt: TConvertOptions;
  Res: TConvertResult;
  R: TTagReader;
  Img: TImageElement;
  Pic: TBytes;

  procedure Field(const AId, AValue: string);
  var
    F: TVorbisFrame;
  begin
    F := TVorbisFrame.Create(AId);
    F.Tagger := R.Tags;
    F.AsString := AValue;
    R.Tags.Add(F);
  end;

begin
  Res := Default(TConvertResult);
  MakeWav('plain-for-flac.wav', 2, AFrames);
  Opt := DefaultConvertOptions;
  Opt.Target := ctFlac;
  AssertTrue('the source of the test: ' + Res.Message,
    ConvertFile(FDir + 'plain-for-flac.wav', FDir + AName, Opt, nil, Res));
  DeleteFile(FDir + 'plain-for-flac.wav');
  R := GetFileTagsObject(FDir + AName);
  try
    Field('TITLE', 'Ein Lied für Zwei');
    Field('ARTIST', 'First Singer');
    Field('ARTIST', 'Second Singer');
    Field('ALBUM', 'The Album');
    Field('ALBUMARTIST', 'The Band');
    Field('GENRE', 'Jazz');
    Field('COMPOSER', 'A. Composer');
    Field('DATE', '1999-05-01');
    Field('TRACKNUMBER', '3');
    Field('TRACKTOTAL', '12');
    Field('DISCNUMBER', '2');
    Field('WORK', 'Suite No. 1');
    Field('COMMENT', 'A comment');
    Field('MUSICBRAINZ_ALBUMID', MB_ID);
    Field('REPLAYGAIN_TRACK_GAIN', '-6.50 dB');
    Field('REPLAYGAIN_ALBUM_GAIN', '-7.25 dB');
    Field('ENCODER', 'Some encoder 1.0');
    Field('LYRICS', 'La la la');
    Pic := Picture;
    Img := TImageElement.Create;
    Img.MIMEType := 'image/png';
    Img.PictureType := 3;
    Img.Description := 'front';
    Img.Image.WriteBuffer(Pic[0], Length(Pic));
    Img.Image.Position := 0;
    R.Tags.AddImage(Img);
    AssertTrue('the source of the test is tagged: ' + R.LastUpdateError, R.UpdateFile);
  finally
    R.Free;
  end;
end;

procedure TTestTags.MakeTaggedWav(const AName: string);
var
  R: TTagReader;
  T: TID3Tags;
  Img: TMemoryStream;
  Pic: TBytes;
  Com: TID3FrameComment;
  PicFrame: TID3Frame;

  procedure Frame(const AId, AValue: string);
  var
    F: TID3Frame;
  begin
    F := TID3Frame.Create(AId);
    F.Tagger := T;
    F.AsString := AValue;
    T.Add(F);
  end;

begin
  MakeWav(AName, 2, 20000);
  R := GetFileTagsObject(FDir + AName);
  try
    T := R.Tags as TID3Tags;
    T.Version := 3;
    Frame('TIT2', 'Ein Lied für Zwei');
    Frame('TPE1', 'First Singer; Second Singer');
    Frame('TALB', 'The Album');
    Frame('TPE2', 'The Band');
    Frame('TCON', 'Jazz');
    Frame('TCOM', 'A. Composer');
    Frame('TYER', '1999');
    Frame('TRCK', '3/12');
    Frame('TPOS', '2/4');
    Frame('TXXX', 'WORK'#0'Suite No. 1');
    Frame('TXXX', 'MUSICBRAINZ_ALBUMID'#0 + MB_ID);
    Frame('TXXX', 'REPLAYGAIN_TRACK_GAIN'#0'-6.50 dB');
    Frame('TSSE', 'Some encoder 1.0');
    Frame('TCOP', '1999 The Label');
    Com := TID3FrameComment.Create('COMM');
    Com.Tagger := T;
    Com.Language := 'eng';
    Com.AsString := 'A comment';
    T.Add(Com);
    Pic := Picture;
    Img := TMemoryStream.Create;
    try
      Img.WriteBuffer(Pic[0], Length(Pic));
      Img.Position := 0;
      PicFrame := TID3Frame.Create('APIC');
      PicFrame.Tagger := T;
      PicFrame.LoadFromImageStream(Img, 'image/png', 3, False);
      T.Add(PicFrame);
    finally
      Img.Free;
    end;
    AssertTrue('the source of the test is tagged: ' + R.LastUpdateError, R.UpdateFile);
  finally
    R.Free;
  end;
end;

procedure TTestTags.WriteText(const AName, AText: string);
var
  F: TFileStream;
begin
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    F.WriteBuffer(AText[1], Length(AText));
  finally
    F.Free;
  end;
end;

function TTestTags.Convert(const ASource, ATarget: string; ATargetKind: TConvertTarget): Boolean;
var
  Source: string;
begin
  FOpt.Target := ATargetKind;
  if IsCuePath(ASource) then Source := ASource else Source := FDir + ASource;
  Result := ConvertFile(Source, FDir + ATarget, FOpt, nil, FRes);
end;

{ Every text field of a file, one "NAME: value" a line, names in capitals }
function TTestTags.FieldsOf(const AName: string): string;
var
  R: TTagReader;
  I: Integer;
  F: TFrameElement;
  Desc, Value: string;
begin
  Result := '';
  R := GetFileTagsObject(FDir + AName);
  try
    for I := 0 to R.Tags.Count - 1 do
    begin
      F := R.Tags.Frames[I];
      if (F = nil) or (F.Size > 5000) or SameText(F.ID, 'APIC') then Continue;
      if (F is TID3Frame) and SameText(F.ID, 'TXXX') and TID3Frame(F).SplitTextPair(Desc, Value) then
        Result := Result + 'TXXX: ' + Desc + ' = ' + Value + #13#10
      else
        Result := Result + F.ID + ': ' + F.AsString + #13#10;
    end;
  finally
    R.Free;
  end;
  Result := UpperCase(Result);
end;

procedure TTestTags.CheckUsualFields(const AName, AWhere: string);
var
  M: TAudioMetadata;
  Pic: TBytes;
begin
  M := ReadTrackMetadata(FDir + AName, True, False, True);
  AssertTrue(AWhere + ': read', M.ReadOk and not M.TagDamaged);
  AssertEquals(AWhere + ': title', 'Ein Lied für Zwei', M.Title);
  AssertEquals(AWhere + ': artist', 'First Singer;Second Singer', StringReplace(M.Artist, '; ', ';', [rfReplaceAll]));
  AssertEquals(AWhere + ': album', 'The Album', M.Album);
  AssertEquals(AWhere + ': album artist', 'The Band', M.AlbumArtist);
  AssertEquals(AWhere + ': genre', 'Jazz', M.Genre);
  AssertEquals(AWhere + ': composer', 'A. Composer', M.Composer);
  AssertEquals(AWhere + ': year', 1999, M.Year);
  AssertEquals(AWhere + ': track', 3, M.TrackNumber);
  AssertEquals(AWhere + ': disc', 2, M.DiscNumber);
  AssertEquals(AWhere + ': work', 'Suite No. 1', M.Work);
  AssertEquals(AWhere + ': comment', 'A comment', M.Comment);
  Pic := Picture;
  AssertTrue(AWhere + ': has a picture', M.HasCover);
  AssertEquals(AWhere + ': picture size', Length(Pic), Length(M.CoverData));
  AssertTrue(AWhere + ': the picture', CompareMem(@Pic[0], @M.CoverData[0], Length(Pic)));
end;

procedure TTestTags.TheSizeOfAPictureIsRead;
const
  JPEG: array[0..32] of Byte = ($FF, $D8, $FF, $E0, 0, 4, 1, 2, $FF, $DB, 0, 3, 9, $FF, $C0, 0, 17, 8,
    $01, $2C, $01, $90, 3, 1, $22, 0, 2, $11, 1, 3, $11, 1, 0);
var
  W, H, D: Integer;
  J: TBytes;
begin
  PictureSize(Picture, W, H, D);
  AssertEquals('PNG width', 3, W);
  AssertEquals('PNG height', 2, H);
  AssertEquals('PNG depth', 24, D);
  J := nil;
  SetLength(J, SizeOf(JPEG));
  Move(JPEG[0], J[0], SizeOf(JPEG));
  PictureSize(J, W, H, D);
  AssertEquals('JPEG width', 400, W);
  AssertEquals('JPEG height', 300, H);
  AssertEquals('JPEG depth', 24, D);
  SetLength(J, 5);
  PictureSize(J, W, H, D);
  AssertEquals('a cut-off picture', 0, W);
  PictureSize(nil, W, H, D);
  AssertEquals('no picture', 0, W + H + D);
end;

procedure TTestTags.AVorbisCommentGoesIntoAFlacFile;
var
  All: string;
  R: TTagReader;
begin
  MakeTaggedFlac('in.flac');
  FOpt.Bits := 24;
  AssertTrue(FRes.Message, Convert('in.flac', 'out.flac', ctFlac));
  AssertTrue('tags copied', FRes.TagsCopied);
  AssertEquals('nothing left out', '', FRes.TagNote);
  CheckUsualFields('out.flac', 'FLAC');
  All := FieldsOf('out.flac');
  AssertTrue('a field of another program', Pos('MUSICBRAINZ_ALBUMID: ' + UpperCase(MB_ID), All) > 0);
  AssertTrue('the track total', Pos('TRACKTOTAL: 12', All) > 0);
  AssertTrue('the lyrics', Pos('LYRICS: LA LA LA', All) > 0);
  AssertTrue('ReplayGain: the level is the same', Pos('REPLAYGAIN_TRACK_GAIN: -6.50 DB', All) > 0);
  AssertTrue('the old encoder is not named', Pos('SOME ENCODER', All) = 0);
  R := GetFileTagsObject(FDir + 'out.flac');
  try
    AssertEquals('one picture', 1, R.Tags.ImageCount);
    AssertEquals('its kind', 3, R.Tags.Images[0].PictureType);
    AssertEquals('its description', 'front', R.Tags.Images[0].Description);
    AssertEquals('its format', 'image/png', R.Tags.Images[0].MIMEType);
    AssertFalse('read to its end', (R.Tags as TVorbisTags).ReadIncomplete);
    AssertEquals('the vendor', 'Aulumic Converter', (R.Tags as TVorbisTags).Vendor);
  finally
    R.Free;
  end;
end;

procedure TTestTags.AVorbisCommentGoesIntoWavAiffAndDsf;
var
  All: string;
begin
  MakeTaggedFlac('in.flac');
  AssertTrue(FRes.Message, Convert('in.flac', 'out.wav', ctWav));
  AssertTrue('WAV: tags copied', FRes.TagsCopied);
  CheckUsualFields('out.wav', 'WAV');
  All := FieldsOf('out.wav');
  AssertTrue('WAV: a field of another program: ' + All, Pos('TXXX: MUSICBRAINZ_ALBUMID = ' + UpperCase(MB_ID), All) > 0);
  AssertTrue('WAV: the track with its total', Pos('TRCK: 3/12', All) > 0);
  AssertTrue('WAV: the date in full', Pos('1999-05-01', All) > 0);
  AssertTrue('WAV: ReplayGain', Pos('REPLAYGAIN_TRACK_GAIN = -6.50 DB', All) > 0);
  AssertTrue('WAV: the old encoder is not named', Pos('SOME ENCODER', All) = 0);

  AssertTrue(FRes.Message, Convert('in.flac', 'out.aiff', ctAiff));
  AssertTrue('AIFF: tags copied', FRes.TagsCopied);
  CheckUsualFields('out.aiff', 'AIFF');

  AssertTrue(FRes.Message, Convert('in.flac', 'out.dsf', ctDsf));
  AssertTrue('DSF: tags copied', FRes.TagsCopied);
  CheckUsualFields('out.dsf', 'DSF');
end;

procedure TTestTags.AnId3TagGoesIntoAFlacFile;
var
  All: string;
begin
  MakeTaggedWav('in.wav');
  CheckUsualFields('in.wav', 'the source');
  AssertTrue(FRes.Message, Convert('in.wav', 'out.flac', ctFlac));
  AssertTrue('tags copied', FRes.TagsCopied);
  CheckUsualFields('out.flac', 'FLAC');
  All := FieldsOf('out.flac');
  AssertTrue('a field of another program: ' + All, Pos('MUSICBRAINZ_ALBUMID: ' + UpperCase(MB_ID), All) > 0);
  AssertTrue('two artists are two fields', Pos('ARTIST: FIRST SINGER'#13#10, All) > 0);
  AssertTrue('the track total', Pos('TRACKTOTAL: 12', All) > 0);
  AssertTrue('the disc total', Pos('DISCTOTAL: 4', All) > 0);
  AssertTrue('the copyright', Pos('COPYRIGHT: 1999 THE LABEL', All) > 0);
  AssertTrue('ReplayGain', Pos('REPLAYGAIN_TRACK_GAIN: -6.50 DB', All) > 0);
  AssertTrue('the old encoder is not named', Pos('SOME ENCODER', All) = 0);
end;

procedure TTestTags.AnId3TagStaysAsItIsInAnotherId3File;
var
  All: string;
begin
  MakeTaggedWav('in.wav');
  AssertTrue(FRes.Message, Convert('in.wav', 'out.aiff', ctAiff));
  AssertTrue('tags copied', FRes.TagsCopied);
  CheckUsualFields('out.aiff', 'AIFF');
  All := FieldsOf('out.aiff');
  AssertTrue('the track with its total', Pos('TRCK: 3/12', All) > 0);
  AssertTrue('the copyright frame', Pos('TCOP: 1999 THE LABEL', All) > 0);
  AssertTrue('the old encoder is not named', Pos('TSSE', All) = 0);
  { and again into a WAV file with fewer bits: the same tag }
  FOpt.Bits := 16;
  AssertTrue(FRes.Message, Convert('out.aiff', 'again.wav', ctWav));
  CheckUsualFields('again.wav', 'WAV');
  AssertEquals('the same fields', All, FieldsOf('again.wav'));
end;

{ The chunks of a WAV and of an AIFF file with a tag fill the file exactly,
  and the tag chunk is the last one }
procedure TTestTags.TheChunksOfTheNewFilesAddUp;

  procedure Walk(const AName: string; ABigEndian: Boolean; const ATagChunk: string);
  var
    F: TFileStream;
    Id: array[0..3] of AnsiChar;
    Size, Total: Cardinal;
    Last: string;
  begin
    Last := '';
    F := TFileStream.Create(FDir + AName, fmOpenRead);
    try
      F.Position := 4;
      Total := F.ReadDWord;
      if ABigEndian then Total := BEtoN(Total) else Total := LEtoN(Total);
      AssertEquals(AName + ': the size in the header', F.Size - 8, Int64(Total));
      F.Position := 12;
      while F.Position < F.Size do
      begin
        AssertTrue(AName + ': room for the head of a chunk', F.Size - F.Position >= 8);
        F.ReadBuffer(Id, 4);
        Size := F.ReadDWord;
        if ABigEndian then Size := BEtoN(Size) else Size := LEtoN(Size);
        Last := Id;
        AssertTrue(AName + ': the chunk ' + Last + ' ends in the file', F.Position + Size <= F.Size);
        F.Position := F.Position + Size + (Size and 1);
      end;
      AssertEquals(AName + ': the chunks end with the file', F.Size, F.Position);
      AssertEquals(AName + ': the tag is the last chunk', ATagChunk, Last);
    finally
      F.Free;
    end;
  end;

begin
  MakeTaggedFlac('in.flac');
  AssertTrue(FRes.Message, Convert('in.flac', 'out.wav', ctWav));
  Walk('out.wav', False, 'id3 ');
  AssertTrue(FRes.Message, Convert('in.flac', 'out.aiff', ctAiff));
  Walk('out.aiff', True, 'ID3 ');
end;

procedure TTestTags.AFileWithoutTagsGetsNone;
var
  F: TFileStream;
  R: TTagReader;
begin
  MakeWav('in.wav', 2, 10000);
  AssertTrue(FRes.Message, Convert('in.wav', 'out.wav', ctWav));
  AssertFalse('no tags', FRes.TagsCopied);
  AssertEquals('nothing to say', '', FRes.TagNote);
  F := TFileStream.Create(FDir + 'out.wav', fmOpenRead);
  try
    AssertEquals('a header and the sound', 44 + 40000, F.Size);
  finally
    F.Free;
  end;
  AssertTrue(FRes.Message, Convert('in.wav', 'out.flac', ctFlac));
  AssertFalse('no tags in the FLAC file', FRes.TagsCopied);
  R := GetFileTagsObject(FDir + 'out.flac');
  try
    AssertEquals('no fields', 0, R.Tags.Count);
    AssertEquals('no picture', 0, R.Tags.ImageCount);
  finally
    R.Free;
  end;
end;

procedure TTestTags.TagsCanBeLeftOut;
var
  R: TTagReader;
begin
  MakeTaggedFlac('in.flac');
  FOpt.CopyTags := False;
  AssertTrue(FRes.Message, Convert('in.flac', 'out.flac', ctFlac));
  AssertFalse('no tags', FRes.TagsCopied);
  R := GetFileTagsObject(FDir + 'out.flac');
  try
    AssertEquals('no fields', 0, R.Tags.Count);
    AssertEquals('no picture', 0, R.Tags.ImageCount);
  finally
    R.Free;
  end;
end;

procedure TTestTags.ReplayGainIsLeftOutWhenTheLevelChanges;
var
  All: string;
begin
  MakeTaggedFlac('in.flac');
  { into DSD: the level of the new file is not that of the source }
  AssertTrue(FRes.Message, Convert('in.flac', 'out.dsf', ctDsf));
  All := FieldsOf('out.dsf');
  AssertTrue('the other fields are there', Pos('MUSICBRAINZ_ALBUMID', All) > 0);
  AssertTrue('no ReplayGain: ' + All, Pos('REPLAYGAIN', All) = 0);
  { the bits of the DSD file as they are: every frame stays }
  MakeTaggedWav('in.wav');
  AssertTrue(FRes.Message, Convert('in.wav', 'two.dsf', ctDsf));
  AssertTrue('from PCM: no ReplayGain', Pos('REPLAYGAIN', FieldsOf('two.dsf')) = 0);
  AssertTrue(FRes.Message, Convert('two.dsf', 'copy.dsf', ctDsf));
  AssertTrue('a copy of the bits', FRes.DsdCopied);
  CheckUsualFields('copy.dsf', 'the copy');
  AssertEquals('the same fields', FieldsOf('two.dsf'), FieldsOf('copy.dsf'));
end;

procedure TTestTags.ATrackOfACueSheetGetsWhatItsSheetSays;
var
  M: TAudioMetadata;
  All: string;
  Pic: TBytes;
  R: TTagReader;
begin
  { two seconds, cut in the middle }
  MakeTaggedFlac('Album.flac', 88200);
  { a sheet in the tags too: the one beside the file counts, and no track carries either }
  R := GetFileTagsObject(FDir + 'Album.flac');
  try
    R.Tags.SetFrameValue('CUESHEET', 'REM the sheet of the whole file', TVorbisFrame);
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  WriteText('Album.cue',
    'REM GENRE Blues'#13#10'REM DATE 2004'#13#10'PERFORMER "The Sheet Band"'#13#10'TITLE "The Sheet Album"'#13#10 +
    'FILE "Album.flac" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    TITLE "Opening"'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    TITLE "What: a/b?"'#13#10'    PERFORMER "A Guest"'#13#10 +
    '    REM REPLAYGAIN_TRACK_GAIN -3.21 dB'#13#10'    INDEX 01 00:01:00'#13#10);
  ForgetCueSheets;
  AssertTrue(FRes.Message, Convert(CueTrackPath(FDir + 'Album.flac', 2), 'two.flac', ctFlac));
  AssertTrue('tags copied', FRes.TagsCopied);
  AssertEquals('a second of sound', 44100, FRes.Frames);
  M := ReadTrackMetadata(FDir + 'two.flac', True, False, True);
  AssertEquals('title', 'What: a/b?', M.Title);
  AssertEquals('artist', 'A Guest', M.Artist);
  AssertEquals('album', 'The Sheet Album', M.Album);
  AssertEquals('album artist', 'The Sheet Band', M.AlbumArtist);
  AssertEquals('genre', 'Blues', M.Genre);
  AssertEquals('year', 2004, M.Year);
  AssertEquals('track', 2, M.TrackNumber);
  AssertEquals('the work of the whole file is not the track''s', '', M.Work);
  Pic := Picture;
  AssertTrue('the picture of the file', M.HasCover and (Length(M.CoverData) = Length(Pic)) and
    CompareMem(@Pic[0], @M.CoverData[0], Length(Pic)));
  All := FieldsOf('two.flac');
  AssertTrue('the sheet''s ReplayGain value: ' + All, Pos('REPLAYGAIN_TRACK_GAIN: -3.21 DB', All) > 0);
  AssertTrue('not the file''s', Pos('-6.50', All) = 0);
  AssertTrue('not the file''s album value either', Pos('-7.25', All) = 0);
  AssertTrue('no track total of the file', Pos('TRACKTOTAL', All) = 0);
  AssertTrue('no lyrics of the file', Pos('LYRICS', All) = 0);
  AssertTrue('no cue sheet of the file', Pos('CUESHEET', All) = 0);
  AssertTrue('other fields of the file stay', Pos('MUSICBRAINZ_ALBUMID', All) > 0);
  { the first track into a file with an ID3 tag }
  AssertTrue(FRes.Message, Convert(CueTrackPath(FDir + 'Album.flac', 1), 'one.wav', ctWav));
  M := ReadTrackMetadata(FDir + 'one.wav', True, False, True);
  AssertEquals('WAV: title', 'Opening', M.Title);
  AssertEquals('WAV: artist', 'The Sheet Band', M.Artist);
  AssertEquals('WAV: track', 1, M.TrackNumber);
  AssertTrue('WAV: the picture', M.HasCover);
end;

procedure TTestTags.AFileWithACueSheetIsListedAsItsTracks;
var
  L: TConvertList;
begin
  MakeWav('Album.wav', 2, 88200);
  MakeWav('Single.wav', 2, 1000);
  WriteText('Album.cue', 'FILE "Album.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:01:00'#13#10);
  ForgetCueSheets;
  L := TConvertList.Create;
  try
    AssertEquals('two tracks and a file', 3, L.AddPath(FDir));
    AssertEquals(3, L.Count);
    AssertEquals('the first track', CueTrackPath(FDir + 'Album.wav', 1), L.Items[0].Path);
    AssertEquals('the second track', CueTrackPath(FDir + 'Album.wav', 2), L.Items[1].Path);
    AssertEquals('the file without a sheet', FDir + 'Single.wav', L.Items[2].Path);
    AssertEquals('the file once more adds nothing', 0, L.AddPath(FDir + 'Album.wav'));
  finally
    L.Free;
  end;
end;

procedure TTestTags.ACueFileIsListedAsTheMusicItNames;
var
  L: TConvertList;
begin
  MakeWav('Album.wav', 2, 88200);
  WriteText('Album.cue', 'FILE "Album.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    INDEX 01 00:01:00'#13#10);
  ForgetCueSheets;
  L := TConvertList.Create;
  try
    AssertEquals('its two tracks', 2, L.AddPath(FDir + 'Album.cue'));
    AssertEquals('the second track', CueTrackPath(FDir + 'Album.wav', 2), L.Items[1].Path);
  finally
    L.Free;
  end;
end;

procedure TTestTags.ANameForTheNewFile;
begin
  AssertEquals('a file keeps its name', 'My Song', SuggestedName(FDir + 'My Song.flac'));
  MakeWav('Album.wav', 2, 88200);
  WriteText('Album.cue', 'FILE "Album.wav" WAVE'#13#10'  TRACK 01 AUDIO'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    TITLE "What: a/b? ..."'#13#10'    INDEX 01 00:01:00'#13#10);
  ForgetCueSheets;
  AssertEquals('number and title, without what a file name cannot hold', '02 What_ a_b_',
    SuggestedName(CueTrackPath(FDir + 'Album.wav', 2)));
  AssertEquals('a track without a title', '01 Track 1', SuggestedName(CueTrackPath(FDir + 'Album.wav', 1)));
end;

procedure TTestTags.AFileThatReadsOtherwiseIsNoticed;
var
  Tags: TNewTags;
  What: string;
begin
  MakeTaggedFlac('in.flac');
  AssertTrue('there are tags', BuildTags(FDir + 'in.flac', ttVorbis, True, 'Test', Tags));
  AssertTrue('the source reads as itself', TagsAsExpected(FDir + 'in.flac', Tags, What));
  Tags.Title := 'Another title';
  AssertFalse('another title', TagsAsExpected(FDir + 'in.flac', Tags, What));
  AssertEquals('title', What);
  AssertTrue(BuildTags(FDir + 'in.flac', ttVorbis, True, 'Test', Tags));
  Tags.Cover[10] := Tags.Cover[10] xor 1;
  AssertFalse('another picture', TagsAsExpected(FDir + 'in.flac', Tags, What));
  AssertEquals('picture', What);
  AssertTrue(BuildTags(FDir + 'in.flac', ttVorbis, True, 'Test', Tags));
  Tags.TrackNumber := 4;
  AssertFalse('another track number', TagsAsExpected(FDir + 'in.flac', Tags, What));
  { a file without tags is not what was asked for }
  MakeWav('plain.wav', 2, 1000);
  AssertTrue(BuildTags(FDir + 'in.flac', ttVorbis, True, 'Test', Tags));
  AssertFalse('no tags at all', TagsAsExpected(FDir + 'plain.wav', Tags, What));
end;

procedure TTestTags.AVorbisCommentGoesIntoAnApeFile;
var
  All: string;
  R: TTagReader;
  F: TFileStream;
  Foot: array[0..31] of Byte;
begin
  MakeTaggedFlac('in.flac');
  AssertTrue(FRes.Message, Convert('in.flac', 'out.ape', ctApe));
  AssertTrue('tags copied', FRes.TagsCopied);
  AssertEquals('nothing left out', '', FRes.TagNote);
  CheckUsualFields('out.ape', 'APE');
  All := FieldsOf('out.ape');
  AssertTrue('a field of another program: ' + All, Pos('MUSICBRAINZ_ALBUMID: ' + UpperCase(MB_ID), All) > 0);
  AssertTrue('the track total behind the number', Pos('TRACKNUMBER: 3/12', All) > 0);
  AssertTrue('and not as a field of its own', Pos('TRACKTOTAL', All) = 0);
  AssertTrue('the lyrics', Pos('LYRICS: LA LA LA', All) > 0);
  AssertTrue('ReplayGain: the level is the same', Pos('REPLAYGAIN_TRACK_GAIN: -6.50 DB', All) > 0);
  AssertTrue('the old encoder is not named', Pos('SOME ENCODER', All) = 0);
  R := GetFileTagsObject(FDir + 'out.ape');
  try
    AssertFalse('read to its end', R.LoadFailed or (R.Tags as TVorbisTags).ReadIncomplete);
    AssertEquals('one picture', 1, R.Tags.ImageCount);
    AssertEquals('its kind', 3, R.Tags.Images[0].PictureType);
    AssertEquals('its format', 'image/png', R.Tags.Images[0].MIMEType);
  finally
    R.Free;
  end;
  { the file ends with the foot of an APE tag of the second version }
  F := TFileStream.Create(FDir + 'out.ape', fmOpenRead or fmShareDenyNone);
  try
    F.Position := F.Size - 32;
    F.ReadBuffer(Foot, 32);
  finally
    F.Free;
  end;
  AssertTrue('the foot', CompareMem(@Foot[0], @'APETAGEX'[1], 8));
  AssertEquals('version', 2000, PCardinal(@Foot[8])^);
  { the level changes on the way into DSD and back: no ReplayGain values then }
  AssertTrue(FRes.Message, Convert('in.flac', 'between.dsf', ctDsf));
  AssertTrue(FRes.Message, Convert('between.dsf', 'back.ape', ctApe));
  All := FieldsOf('back.ape');
  AssertTrue('no ReplayGain value after a change of level: ' + All, Pos('REPLAYGAIN', All) = 0);
  AssertTrue('the other fields stay', Pos('MUSICBRAINZ_ALBUMID', All) > 0);
end;

procedure TTestTags.AnId3TagGoesIntoAnApeFile;
var
  All: string;
begin
  MakeTaggedWav('in.wav');
  AssertTrue(FRes.Message, Convert('in.wav', 'out.ape', ctApe));
  AssertTrue('tags copied', FRes.TagsCopied);
  CheckUsualFields('out.ape', 'APE from ID3');
  All := FieldsOf('out.ape');
  AssertTrue('a field of another program: ' + All, Pos('MUSICBRAINZ_ALBUMID: ' + UpperCase(MB_ID), All) > 0);
  AssertTrue('the totals', (Pos('TRACKNUMBER: 3/12', All) > 0) and (Pos('DISCNUMBER: 2/4', All) > 0));
  AssertTrue('a frame with a usual name', Pos('COPYRIGHT: 1999 THE LABEL', All) > 0);
  AssertTrue('the old encoder is not named', Pos('SOME ENCODER', All) = 0);
end;

procedure TTestTags.TheTagsOfAnApeFileGoIntoOtherFiles;
var
  All: string;
  R: TTagReader;
  Y: TVorbisFrame;
begin
  MakeTaggedFlac('in.flac');
  AssertTrue(FRes.Message, Convert('in.flac', 'first.ape', ctApe));
  { from the APE file into every kind of file, and into another APE file }
  AssertTrue(FRes.Message, Convert('first.ape', 'back.flac', ctFlac));
  AssertTrue('FLAC: tags copied', FRes.TagsCopied);
  CheckUsualFields('back.flac', 'FLAC from APE');
  All := FieldsOf('back.flac');
  AssertTrue('FLAC: a field of another program', Pos('MUSICBRAINZ_ALBUMID: ' + UpperCase(MB_ID), All) > 0);
  AssertTrue(FRes.Message, Convert('first.ape', 'back.wav', ctWav));
  CheckUsualFields('back.wav', 'WAV from APE');
  { a YEAR beside the DATE has no item of its own in an APE tag: the date
    is written, once }
  R := GetFileTagsObject(FDir + 'in.flac');
  try
    Y := TVorbisFrame.Create('YEAR');
    Y.Tagger := R.Tags;
    Y.AsString := '1999';
    R.Tags.Add(Y);
    AssertTrue(R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue(FRes.Message, Convert('in.flac', 'year.ape', ctApe));
  AssertEquals('nothing counts as left out', '', FRes.TagNote);
  All := FieldsOf('year.ape');
  AssertTrue('the date: ' + All, Pos('DATE: 1999-05-01', All) > 0);
  AssertEquals('once', 1, Length(All.Split(['DATE:'])) - 1);
  AssertEquals('with one value', 1, Length(All.Split(['1999'])) - 1);
  AssertTrue('and no YEAR field', Pos('YEAR:', All) = 0);
  FOpt.ApeLevel := 1000;
  AssertTrue(FRes.Message, Convert('first.ape', 'second.ape', ctApe));
  AssertTrue('APE: tags copied', FRes.TagsCopied);
  AssertEquals('APE: nothing left out', '', FRes.TagNote);
  CheckUsualFields('second.ape', 'APE from APE');
  All := FieldsOf('second.ape');
  AssertTrue('APE: the track total', Pos('TRACKNUMBER: 3/12', All) > 0);
  AssertTrue('APE: ReplayGain', Pos('REPLAYGAIN_TRACK_GAIN: -6.50 DB', All) > 0);
end;

procedure TTestTags.ATrackOfACueSheetBecomesAnApeFile;
var
  M: TAudioMetadata;
  All: string;
begin
  MakeTaggedFlac('Album.flac', 88200);
  WriteText('Album.cue',
    'REM GENRE Blues'#13#10'REM DATE 2004'#13#10'PERFORMER "The Sheet Band"'#13#10'TITLE "The Sheet Album"'#13#10 +
    'FILE "Album.flac" WAVE'#13#10 +
    '  TRACK 01 AUDIO'#13#10'    TITLE "Opening"'#13#10'    INDEX 01 00:00:00'#13#10 +
    '  TRACK 02 AUDIO'#13#10'    TITLE "Closing"'#13#10'    REM REPLAYGAIN_TRACK_GAIN -3.21 dB'#13#10 +
    '    INDEX 01 00:01:00'#13#10);
  ForgetCueSheets;
  AssertTrue(FRes.Message, Convert(CueTrackPath(FDir + 'Album.flac', 2), 'two.ape', ctApe));
  AssertTrue('tags copied', FRes.TagsCopied);
  AssertEquals('a second of sound', 44100, FRes.Frames);
  M := ReadTrackMetadata(FDir + 'two.ape', True, False, True);
  AssertEquals('title', 'Closing', M.Title);
  AssertEquals('album', 'The Sheet Album', M.Album);
  AssertEquals('artist', 'The Sheet Band', M.Artist);
  AssertEquals('genre', 'Blues', M.Genre);
  AssertEquals('year', 2004, M.Year);
  AssertEquals('track', 2, M.TrackNumber);
  AssertTrue('the picture of the file', M.HasCover);
  All := FieldsOf('two.ape');
  AssertTrue('the sheet''s ReplayGain value: ' + All, Pos('REPLAYGAIN_TRACK_GAIN: -3.21 DB', All) > 0);
  AssertTrue('not the file''s', Pos('-6.50', All) = 0);
  AssertTrue('no track total of the file', Pos('3/12', All) = 0);
  AssertTrue('no lyrics of the file', Pos('LYRICS', All) = 0);
end;

procedure TTestTags.ManyFieldsGoIntoAnApeFile;
var
  R: TTagReader;
  F: TVorbisFrame;
  I: Integer;
  M: TAudioMetadata;
begin
  { more fields than the reader of the source takes (4096): what was read
    goes into the new file, and the note says that the source was not read
    to its end }
  MakeTaggedFlac('in.flac');
  R := GetFileTagsObject(FDir + 'in.flac');
  try
    for I := 1 to 5000 do
    begin
      F := TVorbisFrame.Create(Format('X%.5d', [I]));
      F.Tagger := R.Tags;
      F.AsString := 'v';
      R.Tags.Add(F);
    end;
    AssertTrue('the source of the test is tagged: ' + R.LastUpdateError, R.UpdateFile);
  finally
    R.Free;
  end;
  AssertTrue('converted: ' + FRes.Message, Convert('in.flac', 'many.ape', ctApe));
  AssertTrue('tags copied', FRes.TagsCopied);
  AssertEquals('the note', 'The tag of the source could not be read to its end.', FRes.TagNote);
  M := ReadTrackMetadata(FDir + 'many.ape', True, False, True);
  AssertTrue('the new file reads', M.ReadOk and not M.TagDamaged);
  AssertEquals('album', 'The Album', M.Album);
  AssertTrue('the picture too', M.HasCover);
  R := GetFileTagsObject(FDir + 'many.ape');
  try
    AssertFalse('the new tag reads to its end', R.LoadFailed or (R.Tags as TVorbisTags).ReadIncomplete);
    AssertTrue('with the fields that were read', R.Tags.Count > 4000);
  finally
    R.Free;
  end;
end;
initialization
  RegisterTest(TTestTags);
end.
