unit TestMetadataCustodian;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestMetadataCustodian
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The metadata custodian writes the tags of the Properties dialog
  (uMetadataCustodian, on its own thread): WAV (ID3 in an 'id3 ' chunk), FLAC
  (Vorbis comments, several values as separate fields), DSF (ID3 at the end)
  and DFF (an 'ID3 ' chunk). Each test checks that the
  changed fields are in the file afterwards, that the unchanged ones stay as
  they were and that the audio data is byte for byte the same.
  The custodian shows a dialog when a file could not be written; a console
  test must not wait for it, so the tests set Application.Terminated (only
  the custodian looks at it).
  A damaged ID3 tag: a normal job leaves the file alone, a job with RepairTag
  writes the fields in front of and behind the damage and keeps a copy of
  the old tag; a job with RestoreTagFrom puts that copy back, and the file is
  byte for byte what it was before the repair.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uMetadataPayloads, uLibraryManager;

type
  TTestMetadataCustodian = class(TTestCase)
  private
    FDir: string;
    // the library the custodian of RunJob works with (nil: none)
    FLib: TLibraryManager;
    // what AuWriteCounter told this test
    FCounted: Int64;
    procedure WriteTags(const APath: string; const AOrig, ACur: TAudioTagValues);
    // AMayFail: a refused file is no failure of the test; True = written
    function RunJob(Job: PMetadataJob; AMayFail: Boolean = False): Boolean;
    // the same for several jobs as one batch
    function RunJobs(const AJobs: array of PMetadataJob; AMayFail: Boolean = False): Boolean;
    procedure CountWritten(ABytes: Int64);
    function TagsOf(const APath: string): TAudioTagValues;
    function WorkFields(const APath: string): Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure WavChangedFieldsAreWritten;
    procedure AVeryLongCommentIsStillShownAndReplaced;
    procedure ARecordThatWasBehindTheFileIsReadAgainByTheNextScan;
    procedure ReplayGainOfAFileChangedSinceItWasMeasuredIsNotWritten;
    procedure ALongCommentIsWrittenAndShownInFull;
    procedure ACommentTooLongForAnId3TagIsCutAndLogged;
    procedure WavUnchangedFieldsStay;
    procedure FlacTagsAreWrittenWithSeveralArtists;
    procedure DsfTagsAreWritten;
    procedure DffTagsAreWritten;
    procedure DffTagIsReplacedNotAdded;
    procedure WorkIsWrittenInEveryFormat;
    procedure ReplayGainTagsAreWritten;
    procedure TrackOnlyReplayGainRemovesTheAlbumValues;
    procedure DamagedTagIsRepairedWithACopy;
    procedure RepairIsUndone;
    procedure AFlacTagInFrontIsCopiedBeforeItIsDropped;
    procedure ATypedTotalIsWritten;
    procedure ANewCoverReplacesTheFirstPictureOnly;
    procedure AnEditedCommentLeavesTheFramesOfOtherPrograms;
    procedure ANewCommentIsAddedBesideTheFramesOfOtherPrograms;
    procedure ADriveThatCannotReplaceNeverDeletesTheOriginal;
    procedure ANewFileThatCannotTakeTheNameLeavesTheOriginal;
    procedure WhenTheOriginalCannotComeBackBothFilesStay;
    procedure TheBytesOfASaveAreCounted;
    procedure TheFileBeingSavedIsNamedWithItsShare;
    procedure AShortSaveShowsNoPercentage;
  end;

implementation

uses
  Forms, AuAudioTypes, ALMetadata, AuLog, uLibraryTypes, uMetadataCustodian, uAppConsts, AudioTag, baseTag, tag_id3v2, file_dff, TestHelpers;

{ ---- the audio bytes of the test files ---- }

function ReadAll(const APath: string): TBytes;
begin
  Result := ReadFileBytes(APath);
end;

function U32LE(const B: TBytes; P: Integer): Int64;
begin
  Result := Int64(B[P]) or (Int64(B[P + 1]) shl 8) or (Int64(B[P + 2]) shl 16) or (Int64(B[P + 3]) shl 24);
end;

function U64BE(const B: TBytes; P: Integer): Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to 7 do Result := (Result shl 8) or B[P + I];
end;

function IdAt(const B: TBytes; P: Integer): string;
begin
  SetString(Result, PAnsiChar(@B[P]), 4);
end;

{ the payload of the WAV 'data' chunk }
function WavAudio(const APath: string): TBytes;
var
  B: TBytes;
  P: Integer;
  Size: Int64;
begin
  Result := nil;
  B := ReadAll(APath);
  P := 12;
  while P + 8 <= Length(B) do
  begin
    Size := U32LE(B, P + 4);
    if IdAt(B, P) = 'data' then Exit(Copy(B, P + 8, Size));
    P := P + 8 + Size + (Size and 1);
  end;
end;

{ everything after the FLAC metadata blocks (the frames) }
function FlacAudio(const APath: string): TBytes;
var
  B: TBytes;
  P: Integer;
  Last: Boolean;
  Len: Integer;
begin
  B := ReadAll(APath);
  P := 4;
  repeat
    Last := (B[P] and $80) <> 0;
    Len := (B[P + 1] shl 16) or (B[P + 2] shl 8) or B[P + 3];
    P := P + 4 + Len;
  until Last or (P >= Length(B));
  Result := Copy(B, P, Length(B) - P);
end;

{ the payload of the DSF 'data' chunk }
function DsfAudio(const APath: string): TBytes;
var
  B: TBytes;
  P: Integer;
begin
  Result := nil;
  B := ReadAll(APath);
  P := 28 + 52;                         // 'DSD ' and 'fmt ' chunks
  if IdAt(B, P) <> 'data' then Exit;
  Result := Copy(B, P + 12, U32LE(B, P + 4) - 12);
end;

{ the payload of a chunk inside the DFF container; ACount = how many there are }
function DffChunk(const APath, AId: string; out ACount: Integer): TBytes;
var
  B: TBytes;
  P: Integer;
  Size, FormEnd: Int64;
begin
  Result := nil;
  ACount := 0;
  B := ReadAll(APath);
  FormEnd := 12 + U64BE(B, 4);
  P := 16;
  while P + 12 <= Length(B) do
  begin
    Size := U64BE(B, P + 4);
    if IdAt(B, P) = AId then
    begin
      Inc(ACount);
      Result := Copy(B, P + 12, Size);
    end;
    P := P + 12 + Size + (Size and 1);
    if P > FormEnd + 4096 then Break;
  end;
end;

function SameBytes(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

{ ---- TTestMetadataCustodian ---- }

procedure TTestMetadataCustodian.SetUp;
begin
  FDir := CreateTestDir;
  { no "Tags Not Saved" dialog in a console test }
  Application.Terminate;
end;

procedure TTestMetadataCustodian.TearDown;
begin
  TagExchangeHook := nil;
  RemoveTestDir(FDir);
end;

{ ---- a FLAC file with an ID3 tag in front ---- }

{ an ID3v2.3 tag with one title frame }
function LeadingTag(const ATitle: AnsiString): TBytes;
var
  S: AnsiString;
  N: Integer;
begin
  N := 10 + 1 + Length(ATitle);
  S := 'ID3'#3#0#0#0#0 + AnsiChar(N shr 7) + AnsiChar(N and $7F) +
    'TIT2'#0#0#0 + AnsiChar(1 + Length(ATitle)) + #0#0 + #0 + ATitle;
  Result := nil;
  SetLength(Result, Length(S));
  Move(S[1], Result[0], Length(S));
end;

{ a save writes the FLAC data without the tag in front: the tag is copied to
  the folder of the tag copies first, and without the copy nothing is saved }
procedure TTestMetadataCustodian.AFlacTagInFrontIsCopiedBeforeItIsDropped;
var
  P, OldDir, CopyName: string;
  Lead, Flac, Before, B, Audio: TBytes;
  Orig, Cur: TAudioTagValues;
  Job: PMetadataJob;
  SR: TSearchRec;
  Copies: Integer;
begin
  P := FDir + 'lead.flac';
  WritePatternFlac(P, 4096);
  Flac := ReadAll(P);
  Audio := FlacAudio(P);
  Lead := LeadingTag('Only in the ID3 tag');
  Before := nil;
  SetLength(Before, Length(Lead) + Length(Flac));
  Move(Lead[0], Before[0], Length(Lead));
  Move(Flac[0], Before[Length(Lead)], Length(Flac));
  WriteFileBytes(P, Before);

  OldDir := AppTagBackupDir;
  try
    // no place for the copy: the file stays as it is
    AppTagBackupDir := '';
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Title := 'New Title';
    New(Job);
    Job^ := Default(TMetadataJob);
    Job^.FilePath := P;
    Job^.ActionType := matTagEditor;
    Job^.TagEditor.Original := Orig;
    Job^.TagEditor.Current := Cur;
    Job^.TagEditor.IsModified := True;
    AssertFalse('Without a copy the save is refused', RunJob(Job, True));
    AssertTrue('The file is as it was', SameBytes(Before, ReadAll(P)));

    AppTagBackupDir := FDir + 'TagBackups' + PathDelim;
    WriteTags(P, Orig, Cur);
    B := ReadAll(P);
    AssertTrue('The file begins with the FLAC data', IdAt(B, 0) = 'fLaC');
    AssertEquals('The new title', 'New Title', TagsOf(P).Title);
    AssertTrue('The audio is unchanged', SameBytes(Audio, FlacAudio(P)));

    Copies := 0;
    CopyName := '';
    if FindFirst(AppTagBackupDir + '*.id3', faAnyFile, SR) = 0 then
    begin
      repeat
        Inc(Copies);
        CopyName := SR.Name;
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
    AssertEquals('One copy', 1, Copies);
    AssertTrue('Named after the file: ' + CopyName, Pos('lead.flac.', CopyName) = 1);
    AssertTrue('The tag that stood in front, byte for byte',
      SameBytes(Lead, ReadAll(AppTagBackupDir + CopyName)));
  finally
    AppTagBackupDir := OldDir;
  end;
end;

{ ---- track and disc numbers with a total ---- }

function RawField(const AFile, AID: string): string;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    Result := R.Tags.GetFrameValue(AID);
  finally
    R.Free;
  end;
end;

{ a total typed behind the number is written; without one the total of the
  file stays }
procedure TTestMetadataCustodian.ATypedTotalIsWritten;
var
  Files: array[0..1] of string;
  TrackID, DiscID: array[0..1] of string;
  I: Integer;
  P: string;
  Orig, Cur: TAudioTagValues;
begin
  Files[0] := FDir + 'n.flac';  TrackID[0] := 'TRACKNUMBER';  DiscID[0] := 'DISCNUMBER';
  Files[1] := FDir + 'n.wav';   TrackID[1] := 'TRCK';         DiscID[1] := 'TPOS';
  WritePatternFlac(Files[0], 4096);
  WriteTestWav(Files[1]);
  AddWavId3Tag(Files[1], ['TIT2', 'Title']);
  for I := 0 to High(Files) do
  begin
    P := Files[I];
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Track := 5;
    Cur.TrackTotal := 10;
    Cur.Disc := 1;
    WriteTags(P, Orig, Cur);
    AssertEquals(P + ': number and total', '5/10', RawField(P, TrackID[I]));
    AssertEquals(P + ': a number alone', '1', RawField(P, DiscID[I]));

    { the same numbers, a total typed: written all the same }
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.TrackTotal := 12;
    Cur.DiscTotal := 2;
    WriteTags(P, Orig, Cur);
    AssertEquals(P + ': the new total', '5/12', RawField(P, TrackID[I]));
    AssertEquals(P + ': the disc total', '1/2', RawField(P, DiscID[I]));

    { another number, no total typed: the file's total stays }
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Track := 6;
    WriteTags(P, Orig, Cur);
    AssertEquals(P + ': the total stays', '6/12', RawField(P, TrackID[I]));
  end;
end;

{ ---- several pictures in one file ---- }

{ a made-up JPEG of ASize bytes, told apart by AMark }
function Jpeg(AMark: AnsiChar; ASize: Integer = 600): TBytes;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, ASize);
  for I := 0 to ASize - 1 do Result[I] := (I * 7) and $FF;
  Result[0] := $FF; Result[1] := $D8; Result[2] := $FF; Result[3] := $E0;
  Result[4] := Ord(AMark);
end;

{ a front cover 'A' and a back cover 'B' into the file's tag }
procedure AddTwoPictures(const AFile: string);
const
  MARKS: array[0..1] of AnsiChar = ('A', 'B');
  KINDS: array[0..1] of Integer = (3, 4);
var
  R: TTagReader;
  I: Integer;
  B: TBytes;
  Img: TImageElement;
  Fr: TID3Frame;
  MS: TMemoryStream;
begin
  R := GetFileTagsObject(AFile);
  try
    for I := 0 to 1 do
    begin
      B := Jpeg(MARKS[I]);
      if R.Tags is TID3Tags then
      begin
        MS := TMemoryStream.Create;
        try
          MS.WriteBuffer(B[0], Length(B));
          Fr := TID3Frame.Create('APIC');
          Fr.Tagger := R.Tags;
          Fr.LoadFromImageStream(MS, 'image/jpeg', KINDS[I], False);
          R.Tags.Add(Fr);
        finally
          MS.Free;
        end;
      end
      else
      begin
        Img := TImageElement.Create;
        Img.MIMEType := 'image/jpeg';
        Img.PictureType := KINDS[I];
        Img.Image.WriteBuffer(B[0], Length(B));
        R.Tags.AddImage(Img);
      end;
    end;
    if not R.UpdateFile then
      raise Exception.Create('The pictures could not be written: ' + R.LastUpdateError);
  finally
    R.Free;
  end;
end;

{ the pictures of the file in their order, each as its mark and its kind
  ('A3 B4') }
function PicturesOf(const AFile: string): string;
var
  R: TTagReader;
  I: Integer;
  S: TStream;
  B: array[0..4] of Byte;
begin
  Result := '';
  R := GetFileTagsObject(AFile);
  try
    for I := 0 to R.Tags.ImageCount - 1 do
    begin
      S := R.Tags.Images[I].Image;
      S.Position := 0;
      S.ReadBuffer(B, 5);
      if Result <> '' then Result := Result + ' ';
      Result := Result + Chr(B[4]) + IntToStr(R.Tags.Images[I].PictureType);
    end;
  finally
    R.Free;
  end;
end;

function CoverJob(const APath: string; const ACover: TBytes): PMetadataJob;
begin
  New(Result);
  Result^ := Default(TMetadataJob);
  Result^.FilePath := APath;
  Result^.ActionType := matTagEditor;
  Result^.TagEditor.CoverModified := True;
  Result^.TagEditor.HasCover := Length(ACover) > 0;
  Result^.TagEditor.CoverData := ACover;
  Result^.TagEditor.CoverMimeType := 'image/jpeg';
end;

{ a front and a back cover in the file: a new cover takes the place of the
  first picture, Remove takes the first picture out; the other one stays }
procedure TTestMetadataCustodian.ANewCoverReplacesTheFirstPictureOnly;
var
  Files: array[0..1] of string;
  I: Integer;
  P: string;
begin
  Files[0] := FDir + 'p.flac';
  Files[1] := FDir + 'p.wav';
  WritePatternFlac(Files[0], 4096);
  WriteTestWav(Files[1]);
  AddWavId3Tag(Files[1], ['TIT2', 'Title']);
  for I := 0 to High(Files) do
  begin
    P := Files[I];
    AssertTrue(P + ': a cover into a file without pictures', RunJob(CoverJob(P, Jpeg('C'))));
    AssertEquals(P + ': one front cover', 'C3', PicturesOf(P));
    AssertTrue(P + ': removed again', RunJob(CoverJob(P, nil)));
    AssertEquals(P + ': none', '', PicturesOf(P));

    AddTwoPictures(P);
    AssertEquals(P + ': both are read', 'A3 B4', PicturesOf(P));
    AssertTrue(P + ': a new cover', RunJob(CoverJob(P, Jpeg('C'))));
    AssertEquals(P + ': the first is replaced, the back cover stays', 'C3 B4', PicturesOf(P));
    AssertEquals(P + ': the title stays', TagsOf(Files[1]).Title, 'Title');
    AssertTrue(P + ': the cover removed', RunJob(CoverJob(P, nil)));
    AssertEquals(P + ': the back cover stays', 'B4', PicturesOf(P));
  end;
end;

{ ---- comment frames of an ID3 tag ---- }

{ the content of a COMM frame for AddWavId3Tag: language, description, text }
function Comm(const ALang, ADesc, AText: string): string;
begin
  Result := ALang + ADesc + #0 + AText;
end;

function HasBytes(const AFile: string; const ANeedle: AnsiString): Boolean;
var
  B: TBytes;
  S: AnsiString;
begin
  B := ReadAll(AFile);
  SetString(S, PAnsiChar(@B[0]), Length(B));
  Result := Pos(ANeedle, S) > 0;
end;

{ the language of the comment frame without a description ('' = none) and
  how many comment frames the tag has }
function PlainCommentLanguage(const AFile: string; out AFrames: Integer): string;
var
  R: TTagReader;
  I: Integer;
begin
  Result := '';
  AFrames := 0;
  R := GetFileTagsObject(AFile);
  try
    for I := 0 to R.Tags.Count - 1 do
      if R.Tags.Frames[I] is TID3FrameComment then
      begin
        Inc(AFrames);
        if TID3FrameComment(R.Tags.Frames[I]).Description = '' then
          Result := TID3FrameComment(R.Tags.Frames[I]).Language;
      end;
  finally
    R.Free;
  end;
end;

{ a file as iTunes encodes it, with a comment of its owner in German: the
  Comment field is that comment alone, and an edit replaces it alone }
procedure TTestMetadataCustodian.AnEditedCommentLeavesTheFramesOfOtherPrograms;
const
  SMPB = ' 00000000 00000210 00000A2C 0000000000A1B2C3';
  NORM = ' 000002D1 000002F4 00001A2B 00001C3D';
var
  P: string;
  Orig, Cur: TAudioTagValues;
  N: Integer;
begin
  P := FDir + 'track.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Title', 'COMM', Comm('eng', 'iTunSMPB', SMPB), 'COMM', Comm('eng', 'iTunNORM', NORM),
    'COMM', Comm('deu', '', 'Mein Kommentar')]);
  Orig := TagsOf(P);
  AssertEquals('The comment is the frame without a description', 'Mein Kommentar', Orig.Comment);

  Cur := Orig;
  Cur.Comment := 'A new comment';
  WriteTags(P, Orig, Cur);
  AssertEquals('A new comment', TagsOf(P).Comment);
  AssertTrue('The gapless frame is there byte for byte', HasBytes(P, 'eng' + 'iTunSMPB' + #0 + SMPB));
  AssertTrue('The volume frame too', HasBytes(P, 'eng' + 'iTunNORM' + #0 + NORM));
  AssertEquals('The comment keeps its language', 'deu', PlainCommentLanguage(P, N));
  AssertEquals('Three comment frames', 3, N);

  { emptied: the comment goes, the others stay }
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Comment := '';
  WriteTags(P, Orig, Cur);
  AssertEquals('', TagsOf(P).Comment);
  AssertTrue('The gapless frame after that', HasBytes(P, 'eng' + 'iTunSMPB' + #0 + SMPB));
  PlainCommentLanguage(P, N);
  AssertEquals('Two comment frames', 2, N);
end;

{ no comment yet: the field is empty, and a typed comment becomes a frame of
  its own with a language other programs show }
procedure TTestMetadataCustodian.ANewCommentIsAddedBesideTheFramesOfOtherPrograms;
const
  SMPB = ' 00000000 00000210 00000A2C 0000000000A1B2C3';
var
  P: string;
  Orig, Cur: TAudioTagValues;
  N: Integer;
begin
  P := FDir + 'track.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Title', 'COMM', Comm('eng', 'iTunSMPB', SMPB)]);
  Orig := TagsOf(P);
  AssertEquals('No comment of the owner', '', Orig.Comment);
  Cur := Orig;
  Cur.Comment := 'First comment';
  WriteTags(P, Orig, Cur);
  AssertEquals('First comment', TagsOf(P).Comment);
  AssertTrue('The gapless frame is there byte for byte', HasBytes(P, 'eng' + 'iTunSMPB' + #0 + SMPB));
  AssertEquals('English, as most programs expect', 'eng', PlainCommentLanguage(P, N));
  AssertEquals('Two comment frames', 2, N);
end;

{ ---- a drive that cannot put a new file in the place of an old one ---- }

var
  // the file of the test, and what the drive refuses
  XFile: string;
  XNoReplace: Boolean;          // replacing is not supported (Windows error 50)
  XNewFileGetsNoName: Boolean;  // the new file cannot be renamed to the file's name
  XNothingGetsTheName: Boolean; // nor can anything else
  XDeletePends: Boolean;        // a delete of the file answers True, the file stays
  XDeleteAsked: Boolean;        // a delete of the file was asked for

function RefusingDrive(AStep: TTagExchangeStep; const AFrom, ATo: string; out AOk: Boolean;
  out AErr: Cardinal): Boolean;
begin
  Result := False;
  AOk := False;
  AErr := 0;
  case AStep of
    xsReplace:
      if XNoReplace then
      begin
        AErr := 50;
        Result := True;
      end;
    xsRename:
      if SameText(ATo, XFile) and
         (XNothingGetsTheName or (XNewFileGetsNoName and SameText(AFrom, TagTempName(XFile)))) then
        Result := True;
    xsDelete:
      if SameText(AFrom, XFile) then
      begin
        XDeleteAsked := True;
        if XDeletePends then
        begin
          AOk := True;
          Result := True;
        end;
      end;
  end;
end;

procedure UseRefusingDrive(const AFile: string; ANewFileGetsNoName, ANothingGetsTheName, ADeletePends: Boolean);
begin
  XFile := AFile;
  XNoReplace := True;
  XNewFileGetsNoName := ANewFileGetsNoName;
  XNothingGetsTheName := ANothingGetsTheName;
  XDeletePends := ADeletePends;
  XDeleteAsked := False;
  TagExchangeHook := @RefusingDrive;
end;

function TitleJob(const APath, ATitle: string): PMetadataJob;
begin
  New(Result);
  Result^ := Default(TMetadataJob);
  Result^.FilePath := APath;
  Result^.ActionType := matTagEditor;
  Result^.TagEditor.Current.Title := ATitle;
  Result^.TagEditor.IsModified := True;
end;

{ the replace is refused, renaming works: the file is saved, and its old
  version was moved aside and never deleted under its own name }
procedure TTestMetadataCustodian.ADriveThatCannotReplaceNeverDeletesTheOriginal;
var
  P: string;
  Audio: TBytes;
begin
  P := FDir + 'track.flac';
  WritePatternFlac(P, 4096);
  Audio := FlacAudio(P);
  UseRefusingDrive(P, False, False, False);
  AssertTrue('Saved', RunJob(TitleJob(P, 'New Title')));
  AssertEquals('New Title', TagsOf(P).Title);
  AssertTrue('The sound is the same', SameBytes(Audio, FlacAudio(P)));
  AssertFalse('The file was not deleted on the way', XDeleteAsked);
  AssertFalse('No new file left over', FileExists(TagTempName(P)));
  AssertFalse('No old file left over', FileExists(TagAsideName(P)));
end;

{ the new file cannot take the name, and a delete of the old file would
  answer "done" while another program still holds it: the old file is back
  in its place, untouched }
procedure TTestMetadataCustodian.ANewFileThatCannotTakeTheNameLeavesTheOriginal;
var
  P: string;
  Before: TBytes;
begin
  P := FDir + 'track.flac';
  WritePatternFlac(P, 4096);
  Before := ReadAll(P);
  UseRefusingDrive(P, True, False, True);
  AssertFalse('Not saved', RunJob(TitleJob(P, 'New Title'), True));
  AssertFalse('The file was never deleted', XDeleteAsked);
  AssertTrue('It is in its place', FileExists(P));
  AssertTrue('Byte for byte as before', SameBytes(Before, ReadAll(P)));
  AssertFalse('No old file left over', FileExists(TagAsideName(P)));
  AssertFalse('No new file left over', FileExists(TagTempName(P)));
end;

{ nothing can take the name any more, the old file neither: both files stay
  under their other names, and the next save puts the old one back first }
procedure TTestMetadataCustodian.WhenTheOriginalCannotComeBackBothFilesStay;
var
  P: string;
  Before, Audio: TBytes;
begin
  P := FDir + 'track.flac';
  WritePatternFlac(P, 4096);
  Before := ReadAll(P);
  Audio := FlacAudio(P);
  UseRefusingDrive(P, True, True, False);
  AssertFalse('Not saved', RunJob(TitleJob(P, 'New Title'), True));
  AssertFalse('The name is free', FileExists(P));
  AssertTrue('The old file is kept', FileExists(TagAsideName(P)));
  AssertTrue('Byte for byte', SameBytes(Before, ReadAll(TagAsideName(P))));
  AssertTrue('The new file is kept too', FileExists(TagTempName(P)));

  { the drive works again }
  TagExchangeHook := nil;
  AssertTrue('Saved now', RunJob(TitleJob(P, 'Second Title')));
  AssertEquals('Second Title', TagsOf(P).Title);
  AssertTrue('The sound is the same', SameBytes(Audio, FlacAudio(P)));
  AssertFalse('No old file left over', FileExists(TagAsideName(P)));
  AssertFalse('No new file left over', FileExists(TagTempName(P)));
end;

function TTestMetadataCustodian.TagsOf(const APath: string): TAudioTagValues;
var
  M: TAudioMetadata;
begin
  M := ReadTrackMetadata(APath, False, False, True);
  Result := Default(TAudioTagValues);
  Result.Title := M.Title;
  Result.Artist := M.Artist;
  Result.AlbumArtist := M.AlbumArtist;
  Result.Album := M.Album;
  Result.Genre := M.Genre;
  Result.Composer := M.Composer;
  Result.Performer := M.Performer;
  Result.Work := M.Work;
  Result.Comment := M.Comment;
  Result.Track := M.TrackNumber;
  Result.Disc := M.DiscNumber;
  Result.DateStr := M.DateStr;
end;

{ one tag editor job, done when the custodian logs the end of the batch }
procedure TTestMetadataCustodian.WriteTags(const APath: string; const AOrig, ACur: TAudioTagValues);
var
  Job: PMetadataJob;
begin
  New(Job);
  Job^ := Default(TMetadataJob);
  Job^.FilePath := APath;
  Job^.AlbumName := ACur.Album;
  Job^.ActionType := matTagEditor;
  Job^.TagEditor.Original := AOrig;
  Job^.TagEditor.Current := ACur;
  Job^.TagEditor.IsModified := True;
  RunJob(Job);
end;

{ the custodian takes the job over }
function TTestMetadataCustodian.RunJob(Job: PMetadataJob; AMayFail: Boolean): Boolean;
begin
  Result := RunJobs([Job], AMayFail);
end;

var
  { the custodian of the batch that runs, for a hook on its thread }
  RunningCustodian: TMetadataCustodian = nil;

function TTestMetadataCustodian.RunJobs(const AJobs: array of PMetadataJob; AMayFail: Boolean): Boolean;
var
  C: TMetadataCustodian;
  L: TList;
  Start: QWord;
  LogStart, I: Integer;
  Done, Failed: Boolean;
begin
  LogStart := AppLog.Lines.Count;
  C := TMetadataCustodian.Create(FLib, nil);
  try
    RunningCustodian := C;
    L := TList.Create;
    try
      for I := 0 to High(AJobs) do L.Add(AJobs[I]);
      C.EnqueueBatch(L);
    finally
      L.Free;
    end;
    Start := GetTickCount64;
    Done := False;
    Failed := False;
    repeat
      CheckSynchronize(20);
      for I := LogStart to AppLog.Lines.Count - 1 do
      begin
        if Pos('[Metadata] Batch finished', AppLog.Lines[I]) > 0 then Done := True;
        if Pos('could not be updated', AppLog.Lines[I]) > 0 then Failed := True;
        if Pos('was not updated', AppLog.Lines[I]) > 0 then Failed := True;
      end;
      if GetTickCount64 - Start > 15000 then Fail('The custodian did not finish within 15 s');
    until Done;
  finally
    C.StrangleAndStop;
    RunningCustodian := nil;
    C.Free;
  end;
  Result := not Failed;
  if Failed and not AMayFail then
  begin
    for I := LogStart to AppLog.Lines.Count - 1 do
      if Pos('[Metadata]', AppLog.Lines[I]) > 0 then WriteLn(ErrOutput, AppLog.Lines[I]);
    Fail('The file was not updated (the log above says why)');
  end;
end;

{ an ID3v2.3 text frame (Latin-1) }
function TextFrame(const AID, AText: AnsiString): AnsiString;
var
  N: Integer;
begin
  N := Length(AText) + 1;
  Result := AID + AnsiChar(N shr 24) + AnsiChar((N shr 16) and $FF) + AnsiChar((N shr 8) and $FF) +
    AnsiChar(N and $FF) + #0#0 + #0 + AText;
end;

{ A WAV file with an ID3v2.3 tag at its end: a title, damaged bytes, then
  album and artist. The result is the tag. }
function WriteDamagedWav(const P: string): AnsiString;
const
  GARBAGE = #1#2#3#4#5#6#7#8#9#10#11#12;
var
  Tag, Chunk: AnsiString;
  B: TBytes;
  N: Integer;
begin
  WriteTestWav(P);
  Tag := TextFrame('TIT2', 'Old Title') + GARBAGE + TextFrame('TALB', 'The Album') +
    TextFrame('TPE1', 'The Artist') + StringOfChar(#0, 40);
  N := Length(Tag);
  Tag := 'ID3'#3#0#0 + AnsiChar((N shr 21) and $7F) + AnsiChar((N shr 14) and $7F) +
    AnsiChar((N shr 7) and $7F) + AnsiChar(N and $7F) + Tag;
  N := Length(Tag);
  Chunk := 'id3 ' + AnsiChar(N and $FF) + AnsiChar((N shr 8) and $FF) + AnsiChar((N shr 16) and $FF) +
    AnsiChar(N shr 24) + Tag;
  if Odd(N) then Chunk := Chunk + #0;
  B := ReadAll(P);
  N := Length(B);
  SetLength(B, N + Length(Chunk));
  Move(Chunk[1], B[N], Length(Chunk));
  N := Length(B) - 8;
  B[4] := N and $FF; B[5] := (N shr 8) and $FF; B[6] := (N shr 16) and $FF; B[7] := N shr 24;
  WriteFileBytes(P, B);
  Result := Tag;
end;

procedure TTestMetadataCustodian.RepairIsUndone;
var
  P, OldDir, Copy1, Found, FoundWhen: string;
  Before: TBytes;
  M: TAudioMetadata;
  Job: PMetadataJob;

  function NewJob: PMetadataJob;
  begin
    New(Result);
    Result^ := Default(TMetadataJob);
    Result^.FilePath := P;
    Result^.ActionType := matTagEditor;
  end;

begin
  P := FDir + 'track.wav';
  WriteDamagedWav(P);
  Before := ReadAll(P);
  OldDir := AppTagBackupDir;
  AppTagBackupDir := FDir + 'TagBackups' + PathDelim;
  try
    AssertEquals('No copy yet', '', FindTagBackup(P, AppTagBackupDir, FoundWhen));
    // the repair (no field changed)
    Job := NewJob;
    Job^.TagEditor.RepairTag := True;
    AssertTrue('Repaired', RunJob(Job));
    AssertFalse('Healthy now', ReadTrackMetadata(P, False, False, True).TagDamaged);
    Copy1 := FindTagBackup(P, AppTagBackupDir, FoundWhen);
    AssertTrue('The copy is found for the file', Copy1 <> '');
    AssertTrue('With the time it was made: ' + FoundWhen, Length(FoundWhen) = 19);
    AssertEquals('Not for another file', '', FindTagBackup(FDir + 'other.wav', AppTagBackupDir, FoundWhen));
    AssertEquals('The path in another case is the same file', Copy1,
      FindTagBackup(UpperCase(P), AppTagBackupDir, FoundWhen));

    // a tag edit in between: lost by the undo, as the question says
    M := ReadTrackMetadata(P, False, False, True);
    Job := NewJob;
    Job^.TagEditor.Original.Title := M.Title;
    Job^.TagEditor.Current.Title := 'Edited Later';
    Job^.TagEditor.IsModified := True;
    AssertTrue('Edited', RunJob(Job));
    AssertEquals('The edit', 'Edited Later', ReadTrackMetadata(P, False, False, True).Title);

    // the undo
    Job := NewJob;
    Job^.TagEditor.RestoreTagFrom := Copy1;
    AssertTrue('Put back', RunJob(Job));
    AssertTrue('The file is byte for byte what it was', SameBytes(Before, ReadAll(P)));
    M := ReadTrackMetadata(P, False, False, True);
    AssertTrue('With its damage', M.TagDamaged);
    AssertEquals('And its old title', 'Old Title', M.Title);
    AssertTrue('The copy is kept', FileExists(Copy1));

    // a copy that is no tag, and one that is gone: nothing is written
    Job := NewJob;
    Job^.TagEditor.RestoreTagFrom := P;           // a WAV file is no tag
    AssertFalse('A file that is no tag is refused', RunJob(Job, True));
    Job := NewJob;
    Job^.TagEditor.RestoreTagFrom := FDir + 'gone.id3';
    AssertFalse('A missing copy is refused', RunJob(Job, True));
    AssertTrue('The file is untouched', SameBytes(Before, ReadAll(P)));

    // repaired again: the newest copy is the one found
    Job := NewJob;
    Job^.TagEditor.RepairTag := True;
    AssertTrue('Repaired again', RunJob(Job));
    Found := FindTagBackup(P, AppTagBackupDir, FoundWhen);
    AssertTrue('A copy is found', Found <> '');
    DeleteFile(Found);
    Found := FindTagBackup(P, AppTagBackupDir, FoundWhen);
    AssertTrue('Without the newest the one before it (or none when both were made in the same second)',
      (Found = '') or FileExists(Found));
  finally
    AppTagBackupDir := OldDir;
  end;
end;

procedure TTestMetadataCustodian.DamagedTagIsRepairedWithACopy;
var
  P, OldDir, Index: string;
  Tag: AnsiString;
  B, Audio, Before: TBytes;
  M: TAudioMetadata;
  Orig, Cur: TAudioTagValues;
  Job: PMetadataJob;
  SR: TSearchRec;
  Copies: Integer;
  CopyName: string;
  SL: TStringList;
begin
  P := FDir + 'track.wav';
  Tag := WriteDamagedWav(P);
  Audio := WavAudio(P);
  Before := ReadAll(P);

  M := ReadTrackMetadata(P, False, False, True);
  AssertTrue('The damage is seen', M.TagDamaged);
  AssertEquals('The title in front of it', 'Old Title', M.Title);
  AssertEquals('Nothing from behind it', '', M.Album);
  M := ReadTrackMetadata(P, False, False, True, True);
  AssertEquals('A repairing read has the album', 'The Album', M.Album);
  AssertEquals('And the artist', 'The Artist', M.Artist);

  OldDir := AppTagBackupDir;
  AppTagBackupDir := FDir + 'TagBackups' + PathDelim;
  try
    // a normal job: refused, the file stays
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Title := 'New Title';
    New(Job);
    Job^ := Default(TMetadataJob);
    Job^.FilePath := P;
    Job^.ActionType := matTagEditor;
    Job^.TagEditor.Original := Orig;
    Job^.TagEditor.Current := Cur;
    Job^.TagEditor.IsModified := True;
    AssertFalse('A normal save is refused', RunJob(Job, True));
    AssertTrue('The file is as it was', SameBytes(Before, ReadAll(P)));
    AssertFalse('No copy was made', DirectoryExists(AppTagBackupDir));

    // the repair, with a changed title
    M := ReadTrackMetadata(P, False, False, True, True);
    Orig := Default(TAudioTagValues);
    Orig.Title := M.Title;
    Orig.Album := M.Album;
    Orig.Artist := M.Artist;
    Cur := Orig;
    Cur.Title := 'New Title';
    New(Job);
    Job^ := Default(TMetadataJob);
    Job^.FilePath := P;
    Job^.ActionType := matTagEditor;
    Job^.TagEditor.Original := Orig;
    Job^.TagEditor.Current := Cur;
    Job^.TagEditor.IsModified := True;
    Job^.TagEditor.RepairTag := True;
    AssertTrue('The repair is written', RunJob(Job));

    M := ReadTrackMetadata(P, False, False, True);
    AssertFalse('No damage any more', M.TagDamaged);
    AssertEquals('The new title', 'New Title', M.Title);
    AssertEquals('The album from behind the damage', 'The Album', M.Album);
    AssertEquals('The artist', 'The Artist', M.Artist);
    AssertTrue('The audio is unchanged', SameBytes(Audio, WavAudio(P)));

    // the copy of the old tag and its line in the list
    Copies := 0;
    CopyName := '';
    if FindFirst(AppTagBackupDir + '*.id3', faAnyFile, SR) = 0 then
    begin
      repeat
        Inc(Copies);
        CopyName := SR.Name;
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
    AssertEquals('One copy', 1, Copies);
    AssertTrue('Named after the file: ' + CopyName, Pos('track.wav.', CopyName) = 1);
    B := ReadAll(AppTagBackupDir + CopyName);
    AssertEquals('The old tag, whole', Length(Tag), Length(B));
    AssertTrue('Byte for byte', CompareMem(@B[0], @Tag[1], Length(Tag)));
    SL := TStringList.Create;
    try
      SL.LoadFromFile(AppTagBackupDir + 'index.txt');
      Index := SL.Text;
    finally
      SL.Free;
    end;
    AssertTrue('The list names the copy', Pos(CopyName, Index) > 0);
    AssertTrue('And the file it belongs to', Pos(P, Index) > 0);

    // a job with RepairTag on a healthy file: a normal save, no copy more
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Title := 'Third Title';
    New(Job);
    Job^ := Default(TMetadataJob);
    Job^.FilePath := P;
    Job^.ActionType := matTagEditor;
    Job^.TagEditor.Original := Orig;
    Job^.TagEditor.Current := Cur;
    Job^.TagEditor.IsModified := True;
    Job^.TagEditor.RepairTag := True;
    AssertTrue('Written', RunJob(Job));
    AssertEquals('The title', 'Third Title', TagsOf(P).Title);
    Copies := 0;
    if FindFirst(AppTagBackupDir + '*.id3', faAnyFile, SR) = 0 then
    begin
      repeat
        Inc(Copies);
      until FindNext(SR) <> 0;
      FindClose(SR);
    end;
    AssertEquals('Still one copy', 1, Copies);
  finally
    AppTagBackupDir := OldDir;
  end;
end;

{ how many fields of the file's tag hold the work: WORK fields of a Vorbis
  comment, TXXX frames with the description WORK of an ID3 tag }
function TTestMetadataCustodian.WorkFields(const APath: string): Integer;
var
  R: TTagReader;
  I: Integer;
  F: TFrameElement;
  Desc, Val: string;
begin
  Result := 0;
  R := GetFileTagsObject(APath);
  try
    for I := 0 to R.Tags.Count - 1 do
    begin
      F := R.Tags.Frames[I];
      if F = nil then Continue;
      if SameText(F.ID, 'WORK') then Inc(Result)
      else if (F is TID3Frame) and SameText(F.ID, 'TXXX') and TID3Frame(F).SplitTextPair(Desc, Val) and
              SameText(Trim(Desc), 'WORK') then Inc(Result);
    end;
  finally
    R.Free;
  end;
end;

{ the Work field in all four formats: written, changed (one field, not two)
  and removed, with the other fields left alone }
procedure TTestMetadataCustodian.WorkIsWrittenInEveryFormat;
const
  // Typed: UTF-8 strings, compared byte for byte
  WORK_A: string = 'Symphony No. 9 in D minor, Op. 125 «Choral»';
  WORK_B: string = 'Dvořák: Symphony No. 9';
var
  Files: array[0..3] of string;
  I: Integer;
  P: string;
  Orig, Cur, Got: TAudioTagValues;
begin
  Files[0] := FDir + 'w.wav';
  Files[1] := FDir + 'w.flac';
  Files[2] := FDir + 'w.dsf';
  Files[3] := FDir + 'w.dff';
  WriteTestWav(Files[0]);
  AddWavId3Tag(Files[0], ['TIT2', 'The Title', 'TPE1', 'The Artist']);
  WritePatternFlac(Files[1], 4096);
  WriteTestDsf(Files[2], 8192);
  WriteTestDff(Files[3], 8192);
  for I := 0 to High(Files) do
  begin
    P := Files[I];
    { a title first, so every file has a tag with something else in it }
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Title := 'The Title';
    Cur.Composer := 'A Composer';
    WriteTags(P, Orig, Cur);
    AssertEquals(P + ': no work yet', 0, WorkFields(P));
    AssertEquals(P + ': read as empty', '', TagsOf(P).Work);

    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Work := WORK_A;
    WriteTags(P, Orig, Cur);
    Got := TagsOf(P);
    AssertEquals(P + ': the work', WORK_A, Got.Work);
    AssertEquals(P + ': one field', 1, WorkFields(P));
    AssertEquals(P + ': the title stays', 'The Title', Got.Title);
    AssertEquals(P + ': the composer stays', 'A Composer', Got.Composer);

    Orig := Got;
    Cur := Orig;
    Cur.Work := WORK_B;
    WriteTags(P, Orig, Cur);
    AssertEquals(P + ': the new work', WORK_B, TagsOf(P).Work);
    AssertEquals(P + ': still one field', 1, WorkFields(P));

    { another field edited: the work is not touched }
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Title := 'Another Title';
    WriteTags(P, Orig, Cur);
    AssertEquals(P + ': the work after another edit', WORK_B, TagsOf(P).Work);

    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Work := '';
    WriteTags(P, Orig, Cur);
    Got := TagsOf(P);
    AssertEquals(P + ': the work removed', '', Got.Work);
    AssertEquals(P + ': no field left', 0, WorkFields(P));
    AssertEquals(P + ': the title is still there', 'Another Title', Got.Title);
  end;
end;

procedure TTestMetadataCustodian.WavChangedFieldsAreWritten;
var
  P: string;
  Orig, Cur, Got: TAudioTagValues;
  Audio: TBytes;
begin
  P := FDir + 'track.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Old Title', 'TPE1', 'Old Artist', 'TALB', 'The Album']);
  Audio := WavAudio(P);
  Orig := TagsOf(P);
  AssertEquals('read back: title', 'Old Title', Orig.Title);
  Cur := Orig;
  Cur.Title := 'New Title';
  Cur.Artist := 'New Artist';
  Cur.Track := 7;
  Cur.Comment := 'Line one' + LineEnding + 'Line two';
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertEquals('title', 'New Title', Got.Title);
  AssertEquals('artist', 'New Artist', Got.Artist);
  AssertEquals('album unchanged', 'The Album', Got.Album);
  AssertEquals('track', 7, Got.Track);
  AssertTrue('comment with both lines: ' + Got.Comment,
    (Pos('Line one', Got.Comment) > 0) and (Pos('Line two', Got.Comment) > 0));
  AssertTrue('audio unchanged', SameBytes(Audio, WavAudio(P)));
end;

{ A comment longer than a frame the editor shows: what is written must still
  be shown, and a later comment must take its place }
procedure TTestMetadataCustodian.AVeryLongCommentIsStillShownAndReplaced;
var
  P, Long: string;
  Orig, Cur, Got: TAudioTagValues;
  I: Integer;
begin
  P := FDir + 'track.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Old Title']);
  Orig := TagsOf(P);
  Long := '';
  for I := 1 to 1800 do
    Long := Long + 'word ';
  Cur := Orig;
  Cur.Comment := Long;
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertTrue('The comment is shown', Pos('word word', Got.Comment) = 1);

  Cur := Got;
  Cur.Comment := 'Short';
  WriteTags(P, Got, Cur);
  Got := TagsOf(P);
  AssertEquals('And replaced by the next one', 'Short', Got.Comment);
end;

function Words(ACount: Integer): string;
var
  I: Integer;
  SB: TStringBuilder;
begin
  SB := TStringBuilder.Create;
  try
    for I := 1 to ACount do
      SB.Append('word ');
    Result := Trim(SB.ToString);
  finally
    SB.Free;
  end;
end;

{ Lyrics or a long review as a comment: written and shown to the last letter,
  in an ID3 tag and in a FLAC file }
procedure TTestMetadataCustodian.ALongCommentIsWrittenAndShownInFull;
var
  P, Long: string;
  Orig, Cur, Got: TAudioTagValues;
  I: Integer;
begin
  for I := 0 to 1 do
  begin
    if I = 0 then
    begin
      P := FDir + 'long.wav';
      WriteTestWav(P);
      AddWavId3Tag(P, ['TIT2', 'Old Title']);
      Long := Words(6000) + ' end';             // 30 003 characters
    end
    else
    begin
      P := FDir + 'long.flac';
      WritePatternFlac(P, 4096);
      Long := Words(10000) + ' end';            // more than an ID3 tag takes
    end;
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Comment := Long;
    WriteTags(P, Orig, Cur);
    Got := TagsOf(P);
    AssertEquals(P + ': the length', Length(Long), Length(Got.Comment));
    AssertTrue(P + ': the text', Got.Comment = Long);

    Cur := Got;
    Cur.Comment := 'Short';
    WriteTags(P, Got, Cur);
    AssertEquals(P + ': replaced by the next one', 'Short', TagsOf(P).Comment);
  end;
end;

{ An ID3 comment has a longest length the editor shows again: a longer one is
  cut there, never in the middle of a character, the log says so, and what
  was written is still shown and replaced }
procedure TTestMetadataCustodian.ACommentTooLongForAnId3TagIsCutAndLogged;
var
  P, Long: string;
  Orig, Cur, Got: TAudioTagValues;
  I, K, LogStart: Integer;
  Said: Boolean;
begin
  for I := 0 to 1 do
  begin
    P := FDir + 'cut' + IntToStr(I) + '.wav';
    WriteTestWav(P);
    AddWavId3Tag(P, ['TIT2', 'Old Title']);
    if I = 0 then
      Long := Words(10000)                      // 49 999 characters
    else
    begin
      Long := #$E8#$AA#$9E;
      for K := 1 to 15 do
        Long := Long + Long;                    // 32 768 characters of three bytes
    end;
    LogStart := AppLog.Lines.Count;
    Orig := TagsOf(P);
    Cur := Orig;
    Cur.Comment := Long;
    WriteTags(P, Orig, Cur);
    Got := TagsOf(P);
    AssertTrue(P + ': shown, ' + IntToStr(Length(Got.Comment)) + ' bytes', Length(Got.Comment) > 20000);
    AssertTrue(P + ': shorter than typed', Length(Got.Comment) < Length(Long));
    AssertTrue(P + ': the start of what was typed', Copy(Long, 1, Length(Got.Comment)) = Got.Comment);
    AssertTrue(P + ': whole characters', UTF8Encode(UTF8Decode(Got.Comment)) = Got.Comment);
    Said := False;
    for K := LogStart to AppLog.Lines.Count - 1 do
      if Pos('was shortened', AppLog.Lines[K]) > 0 then Said := True;
    AssertTrue(P + ': the log says so', Said);

    Cur := Got;
    Cur.Comment := 'Short';
    WriteTags(P, Got, Cur);
    AssertEquals(P + ': replaced by the next one', 'Short', TagsOf(P).Comment);
  end;
end;

{ The library record of a file is older than the file (another program wrote
  to it): after a save the record must not get the file's new date, or a
  refresh scan would never read what the other program changed }
procedure TTestMetadataCustodian.ARecordThatWasBehindTheFileIsReadAgainByTheNextScan;
var
  PA, PB: string;
  Tracks: TTrackInfoArray;
  Folders, Links: TStringList;
  Orig, Cur: TAudioTagValues;
  T: TTrackInfo;
begin
  PA := FDir + 'behind.wav';
  PB := FDir + 'unknown.wav';
  WriteTestWav(PA);
  AddWavId3Tag(PA, ['TIT2', 'Old Title']);
  WriteTestWav(PB);
  AddWavId3Tag(PB, ['TIT2', 'Old Title']);

  Tracks := nil;
  SetLength(Tracks, 2);
  Tracks[0] := Default(TTrackInfo);
  Tracks[0].FilePath := PA;
  Tracks[0].Title := 'Old Title';
  Tracks[0].LastModified := 12345;       // not the date of the file
  Tracks[0].FileSize := 1;
  Tracks[1] := Default(TTrackInfo);
  Tracks[1].FilePath := PB;
  Tracks[1].Title := 'Old Title';        // no date known
  Folders := TStringList.Create;
  Links := TStringList.Create;
  FLib := TLibraryManager.Create(FDir + 'library.adb');
  try
    AssertEquals(2, FLib.ReplaceContent(Tracks, Folders, Links));

    Orig := TagsOf(PA);
    Cur := Orig;
    Cur.Title := 'New Title';
    WriteTags(PA, Orig, Cur);
    AssertTrue(FLib.TryGetTrack(PA, T));
    AssertEquals('The record has the new title', 'New Title', T.Title);
    AssertEquals('And still its old date, so the next scan reads the file', 12345, T.LastModified);

    Orig := TagsOf(PB);
    Cur := Orig;
    Cur.Title := 'New Title';
    WriteTags(PB, Orig, Cur);
    AssertTrue(FLib.TryGetTrack(PB, T));
    AssertTrue('A record without a date gets the date of the saved file', T.LastModified > 12345);
  finally
    FreeAndNil(FLib);
    Links.Free;
    Folders.Free;
  end;
end;

// The values of a scan belong to the file as it was measured: a file that
// changed since then keeps its tags, and the library no longer counts it as
// scanned, so the next scan of what is missing measures its album again
procedure TTestMetadataCustodian.ReplayGainOfAFileChangedSinceItWasMeasuredIsNotWritten;
var
  P, Tags: string;
  Tracks: TTrackInfoArray;
  Folders, Links: TStringList;
  T: TTrackInfo;
  STime, SSize: Int64;

  function GainJob: PMetadataJob;
  begin
    New(Result);
    Result^ := Default(TMetadataJob);
    Result^.FilePath := P;
    Result^.ActionType := matReplayGain;
    Result^.ReplayGain.TrackGain := -6.2;
    Result^.ReplayGain.TrackPeak := 0.912345;
    Result^.ReplayGain.AlbumGain := -7.15;
    Result^.ReplayGain.AlbumPeak := 0.987654;
  end;

var
  Job: PMetadataJob;
begin
  P := FDir + 'measured.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Title']);
  AssertTrue(GetScanStamp(P, STime, SSize));

  Tracks := nil;
  SetLength(Tracks, 1);
  Tracks[0] := Default(TTrackInfo);
  Tracks[0].FilePath := P;
  Tracks[0].Title := 'Title';
  Tracks[0].HasReplayGain := True;
  Tracks[0].LastModified := STime;
  Tracks[0].FileSize := SSize;
  Folders := TStringList.Create;
  Links := TStringList.Create;
  FLib := TLibraryManager.Create(FDir + 'library.adb');
  try
    AssertEquals(1, FLib.ReplaceContent(Tracks, Folders, Links));

    Job := GainJob;
    Job^.ReplayGain.ExpectTime := STime;
    Job^.ReplayGain.ExpectSize := SSize + 1;     // measured as another file
    AssertFalse('Not saved', RunJob(Job, True));
    Tags := UpperCase(ReadTrackMetadata(P, False, True).AllTags);
    AssertTrue('No value in the file: ' + Tags, Pos('-6.20 DB', Tags) = 0);
    AssertTrue(FLib.TryGetTrack(P, T));
    AssertFalse('The library no longer counts it as scanned', T.HasReplayGain);

    Job := GainJob;
    Job^.ReplayGain.ExpectTime := STime;
    Job^.ReplayGain.ExpectSize := SSize;
    AssertTrue('The file as it was measured is saved', RunJob(Job));
    Tags := UpperCase(ReadTrackMetadata(P, False, True).AllTags);
    AssertTrue('The value is in the file: ' + Tags, Pos('-6.20 DB', Tags) > 0);
    AssertTrue(FLib.TryGetTrack(P, T));
    AssertTrue('And the library counts it as scanned', T.HasReplayGain);
  finally
    FreeAndNil(FLib);
    Links.Free;
    Folders.Free;
  end;
end;

procedure TTestMetadataCustodian.WavUnchangedFieldsStay;
var
  P: string;
  Orig, Cur, Got: TAudioTagValues;
begin
  P := FDir + 'track.wav';
  WriteTestWav(P);
  AddWavId3Tag(P, ['TIT2', 'Title', 'TPE1', 'Artist', 'TCON', 'Jazz', 'TRCK', '5/12']);
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Genre := 'Blues';
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertEquals('genre', 'Blues', Got.Genre);
  AssertEquals('title', 'Title', Got.Title);
  AssertEquals('artist', 'Artist', Got.Artist);
  AssertEquals('track (the total stays in the file)', 5, Got.Track);
end;

procedure TTestMetadataCustodian.FlacTagsAreWrittenWithSeveralArtists;
var
  P: string;
  Orig, Cur, Got: TAudioTagValues;
  Audio: TBytes;
  R: TTagReader;
  I, N: Integer;
begin
  P := FDir + 'track.flac';
  WritePatternFlac(P, 4096);
  Audio := FlacAudio(P);
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Title := 'Flac Title';
  Cur.Artist := 'Artist A; Artist B';
  Cur.Album := 'Flac Album';
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertEquals('title', 'Flac Title', Got.Title);
  AssertEquals('album', 'Flac Album', Got.Album);
  AssertTrue('both artists: ' + Got.Artist, (Pos('Artist A', Got.Artist) > 0) and (Pos('Artist B', Got.Artist) > 0));
  { two ARTIST fields, the Vorbis comment way }
  R := GetFileTagsObject(P);
  try
    N := 0;
    for I := 0 to R.Tags.Count - 1 do
      if SameText(R.Tags.Frames[I].ID, 'ARTIST') then Inc(N);
    AssertEquals('ARTIST fields', 2, N);
  finally
    R.Free;
  end;
  AssertTrue('audio frames unchanged', SameBytes(Audio, FlacAudio(P)));
end;

procedure TTestMetadataCustodian.DsfTagsAreWritten;
var
  P: string;
  Orig, Cur, Got: TAudioTagValues;
  Audio: TBytes;
begin
  P := FDir + 'track.dsf';
  WriteTestDsf(P, 8192);
  Audio := DsfAudio(P);
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Title := 'Dsf Title';
  Cur.AlbumArtist := 'Dsf Album Artist';
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertEquals('title', 'Dsf Title', Got.Title);
  AssertEquals('album artist', 'Dsf Album Artist', Got.AlbumArtist);
  AssertTrue('DSD data unchanged', SameBytes(Audio, DsfAudio(P)));
end;

procedure TTestMetadataCustodian.DffTagsAreWritten;
var
  P: string;
  Orig, Cur, Got: TAudioTagValues;
  Audio, After: TBytes;
  N: Integer;
  R: TDffTagReader;
begin
  P := FDir + 'track.dff';
  WriteTestDff(P, 8192);
  Audio := DffChunk(P, 'DSD ', N);
  AssertEquals('one DSD chunk', 1, N);
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Title := 'Dff Title';
  Cur.Artist := 'Dff Artist';
  Cur.DateStr := '1977';
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertEquals('title', 'Dff Title', Got.Title);
  AssertEquals('artist', 'Dff Artist', Got.Artist);
  AssertEquals('year', '1977', Got.DateStr);
  After := DffChunk(P, 'DSD ', N);
  AssertEquals('still one DSD chunk', 1, N);
  AssertTrue('DSD data unchanged', SameBytes(Audio, After));
  DffChunk(P, 'ID3 ', N);
  AssertEquals('one ID3 chunk', 1, N);
  { still a valid DSDIFF file with its format }
  R := TDffTagReader.Create;
  try
    AssertTrue('loads', R.LoadFromFile(P));
    AssertEquals('sample rate', 2822400, R.MediaProperty.Sampling);
    AssertEquals('channels', 2, R.MediaProperty.Channels);
  finally
    R.Free;
  end;
end;

procedure TTestMetadataCustodian.DffTagIsReplacedNotAdded;
var
  P: string;
  Orig, Cur, Got: TAudioTagValues;
  N: Integer;
begin
  P := FDir + 'track.dff';
  WriteTestDff(P, 4096);
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Title := 'First';
  WriteTags(P, Orig, Cur);
  Orig := TagsOf(P);
  Cur := Orig;
  Cur.Title := 'Second';
  WriteTags(P, Orig, Cur);
  Got := TagsOf(P);
  AssertEquals('title', 'Second', Got.Title);
  DffChunk(P, 'ID3 ', N);
  AssertEquals('one ID3 chunk after two saves', 1, N);
end;

procedure TTestMetadataCustodian.ReplayGainTagsAreWritten;
var
  P, Tags: string;
  Job: PMetadataJob;
  I: Integer;
begin
  for I := 0 to 1 do
  begin
    if I = 0 then
    begin
      P := FDir + 'rg.wav';
      WriteTestWav(P);
      AddWavId3Tag(P, ['TIT2', 'Title']);
    end
    else
    begin
      P := FDir + 'rg.flac';
      WritePatternFlac(P, 4096);
    end;
    New(Job);
    Job^ := Default(TMetadataJob);
    Job^.FilePath := P;
    Job^.ActionType := matReplayGain;
    Job^.ReplayGain.TrackGain := -6.2;
    Job^.ReplayGain.TrackPeak := 0.912345;
    Job^.ReplayGain.AlbumGain := -7.15;
    Job^.ReplayGain.AlbumPeak := 0.987654;
    RunJob(Job);
    Tags := UpperCase(ReadTrackMetadata(P, False, True).AllTags);
    AssertTrue(P + ': track gain in ' + Tags, Pos('-6.20 DB', Tags) > 0);
    AssertTrue(P + ': album gain', Pos('-7.15 DB', Tags) > 0);
    AssertTrue(P + ': track peak', Pos('0.912345', Tags) > 0);
    AssertTrue(P + ': album peak', Pos('0.987654', Tags) > 0);
  end;
end;

// A track without an album tag: the track gain and peak are
// written, the album gain and peak a former scan left are taken out
procedure TTestMetadataCustodian.TrackOnlyReplayGainRemovesTheAlbumValues;
var
  P, Tags: string;
  Job: PMetadataJob;
  I, Pass: Integer;
begin
  for I := 0 to 1 do
  begin
    if I = 0 then
    begin
      P := FDir + 'loose.wav';
      WriteTestWav(P);
      AddWavId3Tag(P, ['TIT2', 'Title']);
    end
    else
    begin
      P := FDir + 'loose.flac';
      WritePatternFlac(P, 4096);
    end;
    // first with album values, as an earlier scan wrote them; then track only
    for Pass := 0 to 1 do
    begin
      New(Job);
      Job^ := Default(TMetadataJob);
      Job^.FilePath := P;
      Job^.ActionType := matReplayGain;
      Job^.ReplayGain.TrackGain := -6.2 - Pass;
      Job^.ReplayGain.TrackPeak := 0.912345;
      Job^.ReplayGain.AlbumGain := -7.15;
      Job^.ReplayGain.AlbumPeak := 0.987654;
      Job^.ReplayGain.TrackOnly := Pass = 1;
      RunJob(Job);
    end;
    Tags := UpperCase(ReadTrackMetadata(P, False, True).AllTags);
    AssertTrue(P + ': the new track gain in ' + Tags, Pos('-7.20 DB', Tags) > 0);
    AssertTrue(P + ': track peak', Pos('0.912345', Tags) > 0);
    AssertEquals(P + ': no album gain', 0, Pos('REPLAYGAIN_ALBUM_GAIN', Tags));
    AssertEquals(P + ': no album peak', 0, Pos('REPLAYGAIN_ALBUM_PEAK', Tags));
    AssertEquals(P + ': the old album value is gone', 0, Pos('-7.15', Tags));
  end;
end;

{ ---- how far a save is ---- }

procedure TTestMetadataCustodian.CountWritten(ABytes: Int64);
begin
  Inc(FCounted, ABytes);
end;

{ a thread that sets AuWriteCounter is told every byte of the new file its
  save writes; a save on another thread tells it nothing }
procedure TTestMetadataCustodian.TheBytesOfASaveAreCounted;
var
  P: string;
  R: TTagReader;
begin
  P := FDir + 'count.flac';
  WritePatternFlac(P, 20000);
  FCounted := 0;
  AuWriteCounter := @CountWritten;
  try
    R := GetFileTagsObject(P);
    try
      AssertTrue('Saved', R.UpdateFile);
    finally
      R.Free;
    end;
    AssertEquals('Every byte of the new file', Length(ReadAll(P)), FCounted);
    { the custodian saves on its own thread }
    FCounted := 0;
    AssertTrue('Saved by the custodian', RunJob(TitleJob(P, 'Another Title')));
    AssertEquals('Another thread is not counted here', 0, FCounted);
  finally
    AuWriteCounter := nil;
  end;
  { without a counter a save is as before }
  FCounted := 0;
  R := GetFileTagsObject(P);
  try
    AssertTrue('Saved without a counter', R.UpdateFile);
  finally
    R.Free;
  end;
  AssertEquals('Nothing counted', 0, FCounted);
  AssertEquals('Another Title', TagsOf(P).Title);
end;

var
  { what the status line said each time a new file was written and the old
    one not yet replaced }
  SeenTexts: array of string;
  SeenPcts: array of Double;

procedure NoteStatus(const AFile: string);
var
  N: Integer;
begin
  if RunningCustodian = nil then Exit;
  N := Length(SeenTexts);
  SetLength(SeenTexts, N + 1);
  SetLength(SeenPcts, N + 1);
  RunningCustodian.StatusNow(SeenTexts[N], SeenPcts[N]);
end;

{ while a file is saved the status names that file's number, not the number
  of files done, and its written share counts in the text and in the bar }
procedure TTestMetadataCustodian.TheFileBeingSavedIsNamedWithItsShare;
var
  A, B: string;
  Was: QWord;
begin
  A := FDir + 'one.flac';
  B := FDir + 'two.flac';
  WritePatternFlac(A, 20000);
  WritePatternFlac(B, 20000);
  SeenTexts := nil;
  SeenPcts := nil;
  Was := SavePercentAfterMs;
  SavePercentAfterMs := 0;
  TagSavedHook := @NoteStatus;
  try
    AssertTrue('Saved', RunJobs([TitleJob(A, 'First'), TitleJob(B, 'Second')]));
  finally
    TagSavedHook := nil;
    SavePercentAfterMs := Was;
  end;
  AssertEquals('Two saves seen', 2, Length(SeenTexts));
  AssertEquals('Saving track metadata (1 / 2), 99 %...', SeenTexts[0]);
  AssertEquals('Saving track metadata (2 / 2), 99 %...', SeenTexts[1]);
  AssertEquals('The first file nearly done', 49.5, SeenPcts[0], 0.01);
  AssertEquals('The second file nearly done', 99.5, SeenPcts[1], 0.01);
  AssertEquals('First', TagsOf(A).Title);
  AssertEquals('Second', TagsOf(B).Title);
end;

{ a save that is over within the waiting time shows its file's number alone }
procedure TTestMetadataCustodian.AShortSaveShowsNoPercentage;
var
  A: string;
  Was: QWord;
begin
  A := FDir + 'short.flac';
  WritePatternFlac(A, 20000);
  SeenTexts := nil;
  SeenPcts := nil;
  Was := SavePercentAfterMs;
  SavePercentAfterMs := 600000;
  TagSavedHook := @NoteStatus;
  try
    AssertTrue('Saved', RunJob(TitleJob(A, 'Short')));
  finally
    TagSavedHook := nil;
    SavePercentAfterMs := Was;
  end;
  AssertEquals('One save seen', 1, Length(SeenTexts));
  AssertEquals('Saving track metadata (1 / 1)...', SeenTexts[0]);
  AssertEquals('The bar still moves', 99.0, SeenPcts[0], 0.01);
end;

initialization
  RegisterTest(TTestMetadataCustodian);

end.
