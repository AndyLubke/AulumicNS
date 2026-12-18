unit TestDamagedFiles;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestDamagedFiles
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Damaged files of every format the program plays: a good, tagged file is
  cut short or has some of its bytes changed, a few hundred different ways
  (the same ones at every run), and each damaged file goes through what the
  program does with a file - its tags are read and a changed title is saved,
  the library reads its properties, the engine opens, reads and seeks it.

  A damaged file may be refused, and the engine may say so with an exception
  of its own. What must never happen: an access violation, a range or
  overflow error, a division by zero, an invalid pointer, running out of
  memory over a size read from the file - and the tag library must never
  raise at all. The test program counts memory blocks: none may be left.

  The damaged files exist in memory only. The readers open every file
  through AuAudioTypes.AuOpenFile, and this test answers for the names that
  start with "mem:\" - so no damaged file is ever written to a disk, where a
  virus scanner would take a randomly damaged media file for an attack on a
  player and raise an alarm. The good files are made on the disk as usual
  and read into memory once. Before any damage is done, each good file goes
  through the same steps from memory and must give its title and its sound:
  that is the proof that the steps really read the file in memory.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestDamagedFiles = class(TTestCase)
  private
    FDir: string;
    FProblems: TStringList;
    procedure Tag(const AFile, AID, AID3: string);
    procedure Exercise(const AFile, AWhat: string);
    procedure CheckGood(const AGood: TBytes; const AExt: string);
    procedure Damage(const AGood: TBytes; const AExt: string; ARounds: Integer);
    procedure Report(const AFormat: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure DamagedM4aFiles;
    procedure DamagedMp3Files;
    procedure DamagedAacFiles;
    procedure DamagedAiffFiles;
    procedure DamagedWavFiles;
    procedure DamagedFlacFiles;
    procedure AnOggFlacNamedFlacIsNotRewritten;
    procedure AFlacWhoseStartIsNotInOrderIsNotRewritten;
    procedure ADsfThatIsCutOrPointsWrongIsNotRewritten;
    procedure ADffWhoseChunksDoNotFitIsNotRewritten;
    procedure AWavOrAiffThatEndsInsideAChunkHeaderIsNotRewritten;
    procedure AFlacCommentBlockWithMoreThanItCountsIsNotRewritten;
    procedure AnId3TagThatHidesDataIsNotRewritten;
    procedure AnMp3TagWithoutItsFooterKeepsTheSound;
    procedure AnM4aWithoutAReadableTrackIsNotRewritten;
    procedure AReadErrorWhileATagIsLoadedStopsTheSave;
    procedure AFileChangedWhileItIsSavedIsNotReplaced;
    procedure ARepairKeepsTheSoundInsideATagThatClaimsTooMuch;
    procedure TheVendorTextOfAFlacFileIsKeptAsItIs;
    procedure ReplayGainOfAnId3v22TagIsRead;
    procedure ACoverOfAnId3v22TagIsReadAndWritten;
    procedure AnEmptiedTagDoesNotBringTheOldId3v1ValuesBack;
    procedure AnM4aEntryKeepsItsOwnName;
    procedure ATagChunkWithoutATagIsNotOverwritten;
    procedure TheCopyForARepairHoldsTheFooter;
    procedure DamagedDsfFiles;
    procedure DamagedDffFiles;
    procedure ADffWithASubChunkThatPointsBackIsRefused;
    procedure AFlacFrameWithMoreWastedBitsThanItsSizeIsRefused;
    procedure ADamagedFlacFrameIsSilenceOfItsLength;
    procedure ADamagedAlacPacketIsSilenceOfItsLength;
    procedure AFlacWithoutItsLengthGetsIt;
    procedure AFlacSeekTableOfAnotherFileIsNotBelieved;
    procedure AFlacOfOnlyDamagedFramesEnds;
    procedure ADamagedApeFrameIsSilenceOfItsLength;
    procedure DamagedApeFilesAreReadWithoutAFault;
    procedure AnApeTagThatDoesNotFitIsNotRewritten;
    procedure DamagedApeFiles;
    procedure AnApeHeadIsNotBelievedBeforeItIsChecked;
    procedure AnApeFileCutShortPlaysWhatItHas;
    procedure ASeekForgetsTheDamagedApeFramesBeforeIt;
    procedure AfterTooManyDamagedApeFramesTheTrackStaysEnded;
    procedure AnApeTagOverTheLimitIsNotReadOrSaved;
    procedure AnApeTagThatReachesIntoTheSoundIsNotSaved;
    procedure BytesLikeAnId3v1TagInsideApeSoundAreSound;
    procedure DamagedOggFilesAreReadAndSavedWithoutAFault;
    procedure DamagedWmaTagsAreReadAndSavedWithoutAFault;
    procedure DamagedVorbisFiles;
    procedure DamagedOpusFiles;
    procedure DamagedWmaFiles;
    procedure ALostVorbisPageIsSilenceCountedByTheSource;
  end;

implementation

uses
  Windows, base64, AuAudioTypes, ALReaderFLAC, ALReaderALAC, ALReaderAPE, ALMp4, ALAudioTypes, ALReaders, ALSourceFactory, ALMetadata, AudioTag, baseTag, tag_id3v2,
  tag_vorbis, file_ape, file_ogg, file_wma, AuWaveform, TestApe, TestOggTags, TestWmaTags, TestWma, TestHelpers;

{$I AlacFixtures.inc}
{$I Mp3Fixtures.inc}
{$I AacFixtures.inc}
{$I ApeFixtures.inc}
{$I VorbisFixtures.inc}
{$I OpusFixtures.inc}

const
  ROUNDS = 1000;
  MEM = 'mem:\';            // the names of the files that live in memory

var
  Seed: Cardinal;

{ ---- files in memory ---- }

type
  TMemFile = class
    Data: TBytes;
  end;

  // A file being written: its bytes go into the list when it is closed
  TMemOutStream = class(TMemoryStream)
  private
    FName: string;
  public
    constructor Create(const AName: string);
    destructor Destroy; override;
  end;

  // A file whose first read that touches FailAt returns nothing, once: a
  // read error that is gone a moment later
  TFlakyStream = class(TMemoryStream)
  private
    FFailAt: Int64;
    FFired: Boolean;
  public
    function Read(var Buffer; Count: LongInt): LongInt; override;
  end;

var
  MemFiles: TStringList = nil;
  // >= 0: the next file opened for reading fails once at this position
  FlakyAt: Int64 = -1;

function TFlakyStream.Read(var Buffer; Count: LongInt): LongInt;
begin
  if (not FFired) and (FFailAt >= Position) and (FFailAt < Position + Count) then
  begin
    FFired := True;
    Exit(0);
  end;
  Result := inherited Read(Buffer, Count);
end;

function IsMemName(const AName: string): Boolean;
begin
  Result := (MemFiles <> nil) and (Pos(MEM, AName) = 1);
end;

procedure PutMemFile(const AName: string; const AData: TBytes);
var
  I: Integer;
  F: TMemFile;
begin
  I := MemFiles.IndexOf(AName);
  if I < 0 then
  begin
    F := TMemFile.Create;
    MemFiles.AddObject(AName, F);
  end
  else
    F := TMemFile(MemFiles.Objects[I]);
  F.Data := Copy(AData, 0, Length(AData));
end;

function GetMemFile(const AName: string): TBytes;
var
  I: Integer;
begin
  I := MemFiles.IndexOf(AName);
  if I < 0 then Result := nil else Result := TMemFile(MemFiles.Objects[I]).Data;
end;

constructor TMemOutStream.Create(const AName: string);
begin
  inherited Create;
  FName := AName;
end;

destructor TMemOutStream.Destroy;
var
  B: TBytes;
begin
  B := nil;
  SetLength(B, Size);
  if Size > 0 then
    Move(Memory^, B[0], Size);
  if MemFiles <> nil then
    PutMemFile(FName, B);
  inherited Destroy;
end;

function MemOpen(const AFileName: string; AMode: Word; out AStream: TStream): Boolean;
var
  I: Integer;
  M: TMemoryStream;
begin
  AStream := nil;
  Result  := IsMemName(AFileName);
  if not Result then
    Exit;
  if (AMode and fmCreate) = fmCreate then
  begin
    AStream := TMemOutStream.Create(AFileName);
    Exit;
  end;
  I := MemFiles.IndexOf(AFileName);
  if I < 0 then
    raise EFOpenError.CreateFmt('Unable to open file "%s"', [AFileName]);
  if FlakyAt >= 0 then
  begin
    M := TFlakyStream.Create;
    TFlakyStream(M).FFailAt := FlakyAt;
    FlakyAt := -1;
  end
  else
    M := TMemoryStream.Create;
  if Length(TMemFile(MemFiles.Objects[I]).Data) > 0 then
    M.WriteBuffer(TMemFile(MemFiles.Objects[I]).Data[0], Length(TMemFile(MemFiles.Objects[I]).Data));
  M.Position := 0;
  AStream := M;
end;

function MemExists(const AFileName: string; out AExists: Boolean): Boolean;
begin
  Result  := IsMemName(AFileName);
  AExists := Result and (MemFiles.IndexOf(AFileName) >= 0);
end;

function MemDelete(const AFileName: string): Boolean;
var
  I: Integer;
begin
  Result := IsMemName(AFileName);
  if not Result then
    Exit;
  I := MemFiles.IndexOf(AFileName);
  if I >= 0 then
  begin
    MemFiles.Objects[I].Free;
    MemFiles.Delete(I);
  end;
end;

// The same numbers at every run
function Next(ARange: Integer): Integer;
begin
  {$push}{$Q-}{$R-}
  Seed := Seed * 1664525 + 1013904223;
  {$pop}
  if ARange <= 0 then
    Result := 0
  else
    Result := Integer((Seed shr 8) mod Cardinal(ARange));
end;

function Min(A, B: Integer): Integer;
begin
  if A < B then Result := A else Result := B;
end;

// An exception that says the code went wrong, not the file
function IsFault(E: Exception): Boolean;
begin
  Result := (E is EAccessViolation) or (E is ERangeError) or (E is EIntOverflow) or (E is EDivByZero) or
            (E is EInvalidPointer) or (E is EOutOfMemory) or (E is EInvalidCast) or (E is EZeroDivide) or
            (E is EOverflow) or (E is EInvalidOp) or (E is EAuGuard);
end;

procedure TTestDamagedFiles.SetUp;
begin
  FDir := CreateTestDir;
  FProblems := TStringList.Create;
  Seed := 20261125;
  MemFiles := TStringList.Create;
  MemFiles.CaseSensitive := False;
  AuOpenFileHook   := @MemOpen;
  AuFileExistsHook := @MemExists;
  AuDeleteFileHook := @MemDelete;
end;

procedure TTestDamagedFiles.TearDown;
var
  I: Integer;
begin
  AuOpenFileHook   := nil;
  AuFileExistsHook := nil;
  AuDeleteFileHook := nil;
  for I := 0 to MemFiles.Count - 1 do
    MemFiles.Objects[I].Free;
  FreeAndNil(MemFiles);
  FProblems.Free;
  RemoveTestDir(FDir);
end;

// Gives a good file a title (and an M4A file a picture) through the tag library
procedure TTestDamagedFiles.Tag(const AFile, AID, AID3: string);
var
  R: TTagReader;
  Pic: TImageElement;
  Data: AnsiString;
begin
  R := GetFileTagsObject(AFile);
  try
    AssertFalse('The good file is read', R.LoadFailed);
    if R.Tags is TID3Tags then
      R.Tags.SetFrameValue(AID3, 'A title', TID3Frame)
    else
    begin
      R.Tags.SetFrameValue(AID, 'A title', TVorbisFrame);
      R.Tags.SetFrameValue('ARTIST', 'An artist', TVorbisFrame);
      if LowerCase(ExtractFileExt(AFile)) = '.m4a' then
      begin
        Data := #$FF#$D8#$FF#$E0 + StringOfChar(#5, 600);
        Pic := TImageElement.Create;
        Pic.MIMEType := 'image/jpeg';
        Pic.PictureType := 3;
        Pic.Image.WriteBuffer(Data[1], Length(Data));
        Pic.Image.Position := 0;
        R.Tags.AddImage(Pic);
      end;
    end;
    AssertTrue('The good file is saved', R.UpdateFile);
  finally
    R.Free;
  end;
end;

// Everything the program does with a file; what goes wrong is noted with AWhat
procedure TTestDamagedFiles.Exercise(const AFile, AWhat: string);
var
  R: TTagReader;
  M: TAudioMetadata;
  S: TAudioSource;
  C: TPlayThreadConfig;
  Wave: TWaveform;
  InRate, OutRate, I: Integer;
  Buf: array[0..16383] of Byte;

  // where it was raised: the first frames of the call stack
  procedure Note(const AStep: string; E: Exception);
  var
    Where: string;
    K: Integer;
  begin
    if FProblems.Count >= 12 then
      Exit;
    Where := Trim(BackTraceStrFunc(ExceptAddr));
    for K := 0 to ExceptFrameCount - 1 do
      if K < 3 then
        Where := Where + ' < ' + Trim(BackTraceStrFunc(ExceptFrames[K]));
    FProblems.Add(Format('%s, %s: %s "%s" at %s', [AWhat, AStep, E.ClassName, E.Message, Where]));
  end;

begin
  // the tag library: read, change, save - it answers, it never raises
  try
    R := GetFileTagsObject(AFile);
    try
      if Assigned(R) and (not R.LoadFailed) and Assigned(R.Tags) then
      begin
        for I := 0 to R.Tags.Count - 1 do
          if Assigned(R.Tags.Frames[I]) then
            R.Tags.Frames[I].AsString;
        if R.Tags is TID3Tags then
          R.Tags.SetFrameValue('TIT2', 'Another title', TID3Frame)
        else if R.Tags is TVorbisTags then
          R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
        // the new file is written beside it, in memory as well
        R.SaveToFile(MEM + 'saved' + ExtractFileExt(AFile));
      end;
    finally
      R.Free;
    end;
  except
    on E: Exception do
      Note('tags', E);
  end;

  // the library's view of the file
  try
    M := ReadTrackMetadata(AFile, False);
    if M.Title = #0 then ;
  except
    on E: Exception do
      Note('metadata', E);
  end;

  // the engine: it may refuse a file with an exception of its own
  S := nil;
  try
    try
      C := Default(TPlayThreadConfig);
      S := CreateSourceFor(C, 0, nil, AFile, InRate, OutRate);
      if Assigned(S) then
      begin
        for I := 1 to 8 do
          if S.ReadData(@Buf[0], SizeOf(Buf)) <= 0 then
            Break;
        S.Seek(0.5);
        S.ReadData(@Buf[0], SizeOf(Buf));
        S.Seek(0.999);
        S.ReadData(@Buf[0], SizeOf(Buf));
        S.GetDuration;
        S.GetProgress;
      end;
    except
      on E: Exception do
        if IsFault(E) then
          Note('engine', E);
    end;
  finally
    S.Free;
  end;

  // the loudness shape for the seek bar reads the whole file
  Wave := TWaveform.Create(AFile, 16);
  try
    try
      ReadWaveformRaising(Wave, nil);
    except
      on E: Exception do
        if IsFault(E) then
          Note('waveform', E);
    end;
  finally
    Wave.Free;
  end;
end;

// The good file, from memory, through the same steps: its title is read and
// a new one is saved and read back, the library has its title, the engine
// reads its sound. So the steps really work on the file in memory.
procedure TTestDamagedFiles.CheckGood(const AGood: TBytes; const AExt: string);
var
  F, Saved, Title: string;
  R: TTagReader;
  M: TAudioMetadata;
  S: TAudioSource;
  C: TPlayThreadConfig;
  InRate, OutRate, Got: Integer;
  Buf: array[0..4095] of Byte;
  HasTitle, CanSave: Boolean;
begin
  F     := MEM + 'good' + AExt;
  Saved := MEM + 'goodsaved' + AExt;
  PutMemFile(F, AGood);
  AssertTrue('The file is found in memory', AuFileExists(F));
  AssertFalse('And no such file is on a disk', FileExists(F));

  R := GetFileTagsObject(F);
  try
    AssertFalse(AExt + ': the tags are read from memory', R.LoadFailed);
    if R.Tags is TID3Tags then Title := R.Tags.GetFrameValue('TIT2') else Title := R.Tags.GetFrameValue('TITLE');
    HasTitle := Title <> '';
    if HasTitle then
      AssertEquals(AExt + ': the title', 'A title', Title);
    if R.Tags is TID3Tags then
      R.Tags.SetFrameValue('TIT2', 'Another title', TID3Frame)
    else
      R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
    // a format whose tags are read only refuses the save
    CanSave := R.isUpdateable;
    AssertEquals(AExt + ': saved into memory', CanSave, R.SaveToFile(Saved));
  finally
    R.Free;
  end;
  if CanSave then
  begin
    AssertTrue('The saved file is in memory', Length(GetMemFile(Saved)) > 0);
    R := GetFileTagsObject(Saved);
    try
      if R.Tags is TID3Tags then Title := R.Tags.GetFrameValue('TIT2') else Title := R.Tags.GetFrameValue('TITLE');
      AssertEquals(AExt + ': the saved title reads back', 'Another title', Title);
    finally
      R.Free;
    end;
  end;

  M := ReadTrackMetadata(F, False);
  AssertTrue(AExt + ': the library reads it from memory', M.ReadOk and (M.SampleRate > 0));
  if HasTitle then
    AssertEquals(AExt + ': the library has the title', 'A title', M.Title);

  C := Default(TPlayThreadConfig);
  S := CreateSourceFor(C, 0, nil, F, InRate, OutRate);
  try
    AssertTrue(AExt + ': the engine opens it from memory', Assigned(S));
    Got := S.ReadData(@Buf[0], SizeOf(Buf));
    AssertTrue(AExt + ': and reads its sound', Got > 0);
  finally
    S.Free;
  end;
end;

// ARounds damaged copies of AGood, each through Exercise
procedure TTestDamagedFiles.Damage(const AGood: TBytes; const AExt: string; ARounds: Integer);
var
  Round, Kind, Pos, N, I, Len: Integer;
  Bad: TBytes;
  F, What: string;

  // most damage near the start and the end, where the descriptions are
  function Where: Integer;
  begin
    case Next(4) of
      0, 1: Result := Next(Min(Length(AGood), 1024));
      2:    Result := Length(AGood) - 1 - Next(Min(Length(AGood), 2048));
    else
      Result := Next(Length(AGood));
    end;
    if Result < 0 then Result := 0;
    if Result >= Length(AGood) then Result := Length(AGood) - 1;
  end;

begin
  CheckGood(AGood, AExt);
  F := MEM + 'bad' + AExt;
  for Round := 1 to ARounds do
  begin
    Bad := Copy(AGood, 0, Length(AGood));
    Kind := Next(5);
    Pos  := Where;
    case Kind of
      0: begin                               // cut short
           Len := Next(Length(AGood));
           SetLength(Bad, Len);
           What := Format('cut to %d bytes', [Len]);
         end;
      1: begin                               // some bytes changed
           N := 1 + Next(8);
           for I := 1 to N do
             Bad[Where] := Byte(Next(256));
           What := Format('%d bytes changed', [N]);
         end;
      2: begin                               // a size that says "everything"
           for I := 0 to 3 do
             if Pos + I < Length(Bad) then Bad[Pos + I] := $FF;
           What := Format('FF FF FF FF at %d', [Pos]);
         end;
      3: begin                               // a size that says "nothing"
           for I := 0 to 3 do
             if Pos + I < Length(Bad) then Bad[Pos + I] := 0;
           What := Format('00 00 00 00 at %d', [Pos]);
         end;
    else
      begin                                  // a piece taken out
        N := 1 + Next(64);
        if Pos + N < Length(Bad) then
        begin
          Move(Bad[Pos + N], Bad[Pos], Length(Bad) - Pos - N);
          SetLength(Bad, Length(Bad) - N);
        end;
        What := Format('%d bytes taken out at %d', [N, Pos]);
      end;
    end;
    What := Format('round %d (%s)', [Round, What]);
    PutMemFile(F, Bad);
    Exercise(F, What);
  end;
end;

procedure TTestDamagedFiles.Report(const AFormat: string);
begin
  if FProblems.Count > 0 then
    Fail(AFormat + ': ' + IntToStr(FProblems.Count) + ' faults, the first ones:' + LineEnding + FProblems.Text);
end;

function FromString(const S: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if Length(S) > 0 then
    Move(S[1], Result[0], Length(S));
end;

procedure TTestDamagedFiles.DamagedM4aFiles;
var
  F: string;
begin
  // a compressed file of another encoder, with tags and a picture
  F := FDir + 'good.m4a';
  WriteFileBytes(F, FromString(DecodeStringBase64(ALAC_FIX16_B64)));
  Tag(F, 'TITLE', '');
  Damage(ReadFileBytes(F), '.m4a', ROUNDS);
  // and as that encoder wrote it (its description behind the sound, no tags)
  Damage(FromString(DecodeStringBase64(ALAC_FIX24_B64)), '.m4a', ROUNDS);
  Report('M4A');
end;

procedure TTestDamagedFiles.DamagedApeFiles;
begin
  // a file of the official library with a tag (a title, a picture) ...
  Damage(FromString(DecodeStringBase64(APE_D16_3000_B64) + ApeTagBytes(ApeItem('Title', 0, 'A title') +
    ApeItem('Cover Art (Front)', 2, 'Cover Art (Front).jpg'#0#$FF#$D8#$FF#$E0 + StringOfChar(#7, 600)), 2)),
    '.ape', ROUNDS);
  // ... and one without, in 24 bit
  Damage(FromString(DecodeStringBase64(APE_L24_3000_B64)), '.ape', ROUNDS);
  Report('APE');
end;

// The tags of Ogg files with Vorbis and Opus: the good file is read and saved
// in memory, then damaged files go through the tag library, which answers
// and never raises
procedure TTestDamagedFiles.DamagedOggFilesAreReadAndSavedWithoutAFault;
var
  Kind, Round, I, N, At: Integer;
  Good, Bad: TBytes;
  Ext, F: string;
  R: TTagReader;
  Pic: AnsiString;
begin
  Pic := #0#0#0#3#0#0#0#10'image/jpeg'#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#2#88#$FF#$D8#$FF#$E0 +
    StringOfChar(#7, 596);
  for Kind := 0 to 1 do
  begin
    if Kind = 0 then
    begin
      Ext := '.ogg';
      Good := OggVorbisFile(OggCommentPacket(False, 'An encoder', ['TITLE=A title', 'ARTIST=An artist',
        'METADATA_BLOCK_PICTURE=' + EncodeStringBase64(Pic)], #1), 40);
    end
    else
    begin
      Ext := '.opus';
      Good := OggOpusFile(OggCommentPacket(True, 'An encoder', ['TITLE=A title', 'R128_TRACK_GAIN=-512',
        'METADATA_BLOCK_PICTURE=' + EncodeStringBase64(Pic)], #0#0#0#0));
    end;
    F := MEM + 'good' + Ext;
    PutMemFile(F, Good);
    R := GetFileTagsObject(F);
    try
      AssertTrue(Ext + ': its own reader', R is TOggTagReader);
      AssertFalse(Ext + ': the tags are read from memory', R.LoadFailed);
      AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
      AssertEquals(Ext + ': the picture', 1, R.Tags.ImageCount);
      R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
      AssertTrue(Ext + ': saved into memory', R.SaveToFile(MEM + 'goodsaved' + Ext));
    finally
      R.Free;
    end;
    R := GetFileTagsObject(MEM + 'goodsaved' + Ext);
    try
      AssertEquals('Another title', R.Tags.GetFrameValue('TITLE'));
      AssertEquals(1, R.Tags.ImageCount);
    finally
      R.Free;
    end;

    F := MEM + 'bad' + Ext;
    for Round := 1 to ROUNDS do
    begin
      Bad := Copy(Good, 0, Length(Good));
      case Next(4) of
        0: SetLength(Bad, Next(Length(Good)));
        1: begin
             // bytes changed, most of them where the header packets are
             N := 1 + Next(6);
             for I := 1 to N do
             begin
               if Next(3) = 0 then At := Next(Length(Bad)) else At := Next(Min(Length(Bad), 6000));
               Bad[At] := Byte(Next(256));
             end;
           end;
        2: begin
             // a size that says "everything"
             At := Next(Min(Length(Bad) - 4, 6000));
             for I := 0 to 3 do
               Bad[At + I] := $FF;
           end;
      else
        begin
          // a piece taken out
          At := Next(Length(Bad) - 1);
          N := 1 + Next(Min(Length(Bad) - At - 1, 3000));
          Move(Bad[At + N], Bad[At], Length(Bad) - At - N);
          SetLength(Bad, Length(Bad) - N);
        end;
      end;
      PutMemFile(F, Bad);
      try
        R := GetFileTagsObject(F);
        try
          if Assigned(R) and (not R.LoadFailed) and Assigned(R.Tags) then
          begin
            for I := 0 to R.Tags.Count - 1 do
              if Assigned(R.Tags.Frames[I]) then
                R.Tags.Frames[I].AsString;
            R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
            if Next(3) = 0 then
              R.Tags.ClearImages;
            R.SaveToFile(MEM + 'saved' + Ext);
          end;
        finally
          R.Free;
        end;
      except
        on E: Exception do
          if FProblems.Count < 12 then
            FProblems.Add(Format('%s round %d: %s "%s" at %s', [Ext, Round, E.ClassName, E.Message,
              Trim(BackTraceStrFunc(ExceptAddr))]));
      end;
    end;
  end;
  Report('Ogg tags');
end;

{ The tags of a Windows Media Audio file: the header with its objects damaged
  every way, read and saved in memory }
procedure TTestDamagedFiles.DamagedWmaTagsAreReadAndSavedWithoutAFault;
var
  Round, I, N, At, Head: Integer;
  Good, Bad: TBytes;
  F: string;
  R: TTagReader;
begin
  Good := WmaTaggedFile;
  Head := Length(Good) - 13400;             // about where the header ends
  F := MEM + 'good.wma';
  PutMemFile(F, Good);
  R := GetFileTagsObject(F);
  try
    AssertTrue('its own reader', R is TWmaTagReader);
    AssertFalse('the tags are read from memory', R.LoadFailed);
    AssertEquals('A title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals('both pictures', 2, R.Tags.ImageCount);
    R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
    AssertTrue('saved into memory', R.SaveToFile(MEM + 'goodsaved.wma'));
  finally
    R.Free;
  end;
  R := GetFileTagsObject(MEM + 'goodsaved.wma');
  try
    AssertEquals('Another title', R.Tags.GetFrameValue('TITLE'));
    AssertEquals(2, R.Tags.ImageCount);
  finally
    R.Free;
  end;

  F := MEM + 'bad.wma';
  for Round := 1 to ROUNDS do
  begin
    Bad := Copy(Good, 0, Length(Good));
    case Next(5) of
      0: SetLength(Bad, Next(Length(Good)));
      1: begin
           // bytes changed, most of them where the small objects of the header are
           N := 1 + Next(6);
           for I := 1 to N do
           begin
             case Next(4) of
               0: At := Next(Length(Bad));
               1: At := Next(Head);
             else
               At := Next(Min(Length(Bad), 3000));
             end;
             Bad[At] := Byte(Next(256));
           end;
         end;
      2: begin
           // a size that says "everything"
           At := Next(Min(Length(Bad) - 4, 3000));
           for I := 0 to 3 do
             Bad[At + I] := $FF;
         end;
      3: begin
           // a size or a count that says "nothing"
           At := Next(Min(Length(Bad) - 4, 3000));
           N := 1 + Next(4);
           for I := 0 to N - 1 do
             Bad[At + I] := 0;
         end;
    else
      begin
        // a piece taken out
        At := Next(Min(Length(Bad) - 1, Head));
        N := 1 + Next(Min(Length(Bad) - At - 1, 3000));
        Move(Bad[At + N], Bad[At], Length(Bad) - At - N);
        SetLength(Bad, Length(Bad) - N);
      end;
    end;
    PutMemFile(F, Bad);
    try
      R := GetFileTagsObject(F, Next(4) = 0);
      try
        if Assigned(R) and (not R.LoadFailed) and Assigned(R.Tags) then
        begin
          for I := 0 to R.Tags.Count - 1 do
            if Assigned(R.Tags.Frames[I]) then
              R.Tags.Frames[I].AsString;
          R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
          R.Tags.SetFrameValue('GENRE', 'Another genre', TVorbisFrame);
          if Next(3) = 0 then
            R.Tags.ClearImages;
          R.SaveToFile(MEM + 'saved.wma');
        end;
      finally
        R.Free;
      end;
    except
      on E: Exception do
        if FProblems.Count < 12 then
          FProblems.Add(Format('.wma round %d: %s "%s" at %s', [Round, E.ClassName, E.Message,
            Trim(BackTraceStrFunc(ExceptAddr))]));
    end;
  end;
  Report('WMA tags');
end;

procedure TTestDamagedFiles.DamagedVorbisFiles;var
  Pic: AnsiString;
begin
  Pic := #0#0#0#3#0#0#0#10'image/jpeg'#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#0#2#88#$FF#$D8#$FF#$E0 +
    StringOfChar(#7, 596);
  // stereo with tags and a picture, in small pages
  Damage(OggVorbisFile(OggCommentPacket(False, 'An encoder', ['TITLE=A title', 'ARTIST=An artist',
    'METADATA_BLOCK_PICTURE=' + EncodeStringBase64(Pic)], #1), 40), '.ogg', ROUNDS);
  // six channels, which go through the mix
  Damage(FromString(DecodeStringBase64(VORBIS_C_B64)), '.oga', ROUNDS);
  Report('Ogg Vorbis');
end;

procedure TTestDamagedFiles.DamagedOpusFiles;
begin
  // the music codec in stereo
  Damage(FromString(DecodeStringBase64(OPUS_A_B64)), '.opus', ROUNDS);
  // the speech codec, and both codecs with changes between them, under the
  // name of an Ogg file
  Damage(FromString(DecodeStringBase64(OPUS_G_B64)), '.ogg', ROUNDS div 2);
  Damage(FromString(DecodeStringBase64(OPUS_K_B64)), '.opus', ROUNDS div 2);
  // six channels in several streams, which go through the mix
  Damage(FromString(DecodeStringBase64(OPUS_M_B64)), '.opus', ROUNDS);
  Report('Ogg Opus');
end;

procedure TTestDamagedFiles.DamagedWmaFiles;
var
  Frames: Integer;
begin
  // a small file with every kind of tag and two pictures
  Damage(WmaTaggedFile, '.wma', ROUNDS);
  // 24 bit in six channels, which go through the mix
  Damage(WmaFixtureNamed('C', Frames), '.wma', ROUNDS div 2);
  Report('WMA Lossless');
end;

{ A page of a Vorbis file whose bytes were changed is lost: the file plays to
  its full length with silence there, and the source counts the place }
procedure TTestDamagedFiles.ALostVorbisPageIsSilenceCountedByTheSource;
var
  G, Bad, Buf: TBytes;
  S: TAudioSource;
  At, Page, I, Body, Got: Integer;
  Total: Int64;
begin
  G := FromString(DecodeStringBase64(VORBIS_L_B64));
  // the first page that begins behind the middle of the file
  At := 0;
  Page := 0;
  while At < Length(G) div 2 do
  begin
    AssertTrue('a page begins here', (At + 27 < Length(G)) and (G[At] = Ord('O')) and (G[At + 1] = Ord('g')));
    Body := 0;
    for I := 0 to G[At + 26] - 1 do Inc(Body, G[At + 27 + I]);
    Inc(At, 27 + G[At + 26] + Body);
    Inc(Page);
  end;
  AssertTrue('pages of sound lie in front of it', Page > 4);
  AssertTrue('inside the file', At + 200 < Length(G));
  Bad := Copy(G, 0, Length(G));
  Bad[At + 27 + Bad[At + 26] + 5] := Bad[At + 27 + Bad[At + 26] + 5] xor $FF;
  PutMemFile(MEM + 'good.ogg', G);
  PutMemFile(MEM + 'bad.ogg', Bad);
  Buf := nil;
  SetLength(Buf, 6000);
  for I := 0 to 1 do
  begin
    if I = 0 then S := CreatePcmFileSource(MEM + 'good.ogg') else S := CreatePcmFileSource(MEM + 'bad.ogg');
    try
      AssertTrue('A Vorbis source', S is TVorbisSource);
      Total := 0;
      repeat
        Got := S.ReadData(@Buf[0], Length(Buf));
        if Got > 0 then Inc(Total, Got);
      until Got <= 0;
      AssertEquals('The whole length is handed out', Int64(VORBIS_L_FRAMES) * 6, Total);
      if I = 0 then
        AssertEquals('Nothing is lost in the good file', 0, DamagedFramesOf(S))
      else
        AssertTrue('The lost page is counted', DamagedFramesOf(S) > 0);
    finally
      S.Free;
    end;
  end;
end;

procedure TTestDamagedFiles.DamagedMp3Files;
begin
  // a file of another encoder with a tag and the header frame of the encoder
  Damage(FromString(DecodeStringBase64(MP3_FIXA_B64)), '.mp3', ROUNDS);
  // and one without either, in the format of the low sample rates
  Damage(FromString(DecodeStringBase64(MP3_FIXB_B64)), '.mp3', ROUNDS);
  Report('MP3');
end;

procedure TTestDamagedFiles.DamagedAacFiles;
begin
  // AAC in an MP4 file, of two encoders, the first with tags
  Damage(FromString(DecodeStringBase64(AAC_FIXA_B64)), '.m4a', ROUNDS);
  Damage(FromString(DecodeStringBase64(AAC_FIXC_B64)), '.m4a', ROUNDS);
  // and as a row of frames with a header each
  Damage(FromString(DecodeStringBase64(AAC_FIXB_B64)), '.aac', ROUNDS);
  Report('AAC');
end;

procedure TTestDamagedFiles.DamagedAiffFiles;
var
  F: string;
  S, Snd: AnsiString;
  I: Integer;
begin
  // FORM AIFF: a description, the sound, then the tag the library adds
  Snd := '';
  SetLength(Snd, 8000);
  for I := 1 to Length(Snd) do
    Snd[I] := AnsiChar((I * 31) and $FF);
  S := 'AIFF' +
    'COMM' + #0#0#0#18 + #0#2 + #0#0#$07#$D0 + #0#16 + #$40#$0E#$AC#$44#0#0#0#0#0#0 +
    'SSND' + #0#0#$1F#$48 + #0#0#0#0 + #0#0#0#0 + Snd;
  S := 'FORM' + AnsiChar(Length(S) shr 24) + AnsiChar((Length(S) shr 16) and $FF) +
       AnsiChar((Length(S) shr 8) and $FF) + AnsiChar(Length(S) and $FF) + S;
  F := FDir + 'good.aiff';
  WriteFileBytes(F, FromString(S));
  Tag(F, '', 'TIT2');
  Damage(ReadFileBytes(F), '.aiff', ROUNDS);
  Report('AIFF');
end;

procedure TTestDamagedFiles.DamagedWavFiles;
var
  F: string;
begin
  F := FDir + 'good.wav';
  WritePatternWav(F, 3000);
  Tag(F, '', 'TIT2');
  Damage(ReadFileBytes(F), '.wav', ROUNDS);
  Report('WAV');
end;

procedure TTestDamagedFiles.DamagedFlacFiles;
var
  F: string;
begin
  F := FDir + 'good.flac';
  WritePatternFlac(F, 9000);
  Tag(F, 'TITLE', '');
  Damage(ReadFileBytes(F), '.flac', ROUNDS);
  Report('FLAC');
end;

{ ---- FLAC data that does not begin as a FLAC file does ---- }

function Bytes(const S: AnsiString): TBytes;
begin
  Result := nil;
  SetLength(Result, Length(S));
  if S <> '' then Move(S[1], Result[0], Length(S));
end;

function FlacBlockOf(AType: Byte; ALast: Boolean; const AData: AnsiString): AnsiString;
begin
  if ALast then AType := AType or $80;
  Result := AnsiChar(AType) + AnsiChar((Length(AData) shr 16) and $FF) +
    AnsiChar((Length(AData) shr 8) and $FF) + AnsiChar(Length(AData) and $FF) + AData;
end;

// 44.1 kHz, stereo, 16 bit
function PlainStreamInfo: AnsiString;
begin
  Result := #$10#$00#$10#$00#0#0#0#0#0#0#$0A#$C4#$42#$F0#$00#$00#$AC#$44 +
    #1#2#3#4#5#6#7#8#9#10#11#12#13#14#15#16;
end;

function PlainComments: AnsiString;
begin
  Result := #4#0#0#0'test' + #1#0#0#0 + #9#0#0#0'TITLE=Old';
end;

// Tries to save the file with a new title under another name; True when the
// tag library says it did
function Retitled(const AFile: string): Boolean;
var
  R: TTagReader;
begin
  Result := False;
  R := GetFileTagsObject(AFile);
  if R = nil then Exit;
  try
    if R.LoadFailed or not R.isUpdateable then Exit;
    R.Tags.SetFrameValue('TITLE', 'New title', TVorbisFrame);
    Result := R.SaveToFile(MEM + 'saved' + ExtractFileExt(AFile));
  finally
    R.Free;
  end;
end;

function SameData(const A, B: TBytes): Boolean;
begin
  Result := (Length(A) = Length(B)) and ((Length(A) = 0) or CompareMem(@A[0], @B[0], Length(A)));
end;

{ An Ogg stream that holds FLAC has the FLAC marker and the stream info at
  byte 37; the bytes of the next Ogg page behind them are no metadata blocks.
  Such a file under the name .flac must stay as it is. }
procedure TTestDamagedFiles.AnOggFlacNamedFlacIsNotRewritten;
const
  PAGE_AS_BLOCK = $676753;        // 'ggS' read as the length of a block
var
  F: string;
  Before: TBytes;
begin
  F := MEM + 'ogg.flac';
  Before := Bytes(
    'OggS'#0#2 + StringOfChar(#0, 8) + 'SERI' + StringOfChar(#0, 4) + 'CRC!' + #1#51 +
    #$7F'FLAC'#1#0#0#1 +
    'fLaC' + FlacBlockOf(0, False, PlainStreamInfo) +
    'OggS' + StringOfChar(#$55, PAGE_AS_BLOCK) +
    FlacBlockOf(1, True, '') +
    #$FF#$F8 + StringOfChar(#$33, 2000));
  PutMemFile(F, Before);
  AssertFalse('Nothing is written', Retitled(F));
  AssertTrue('The file is as it was', SameData(Before, GetMemFile(F)));
end;

{ A save is refused when the FLAC marker is not at the start of the file or
  right behind an ID3v2 tag, when a block is of no known kind, and when no
  frame follows the last block }
procedure TTestDamagedFiles.AFlacWhoseStartIsNotInOrderIsNotRewritten;
var
  Sound, Blocks: AnsiString;

  procedure Refused(const AName: string; const AFile: AnsiString);
  var
    F: string;
  begin
    F := MEM + AName + '.flac';
    PutMemFile(F, Bytes(AFile));
    AssertFalse(AName + ': nothing is written', Retitled(F));
    AssertTrue(AName + ': the file is as it was', SameData(Bytes(AFile), GetMemFile(F)));
  end;

begin
  Sound := #$FF#$F8 + StringOfChar(#$33, 2000);
  Blocks := FlacBlockOf(0, False, PlainStreamInfo) + FlacBlockOf(4, False, PlainComments);

  // the same file in order is saved
  PutMemFile(MEM + 'good.flac', Bytes('fLaC' + Blocks + FlacBlockOf(1, True, '') + Sound));
  AssertTrue('A file in order is written', Retitled(MEM + 'good.flac'));
  PutMemFile(MEM + 'tagged.flac', Bytes('ID3'#3#0#0#0#0#0#12 + StringOfChar(#0, 12) +
    'fLaC' + Blocks + FlacBlockOf(1, True, '') + Sound));
  AssertTrue('So is one with an ID3 tag in front', Retitled(MEM + 'tagged.flac'));
  PutMemFile(MEM + 'empty.flac', Bytes('fLaC' + Blocks + FlacBlockOf(1, True, '')));
  AssertTrue('And one without sound', Retitled(MEM + 'empty.flac'));

  Refused('bytes in front', 'some bytes..' + 'fLaC' + Blocks + FlacBlockOf(1, True, '') + Sound);
  Refused('unknown block', 'fLaC' + Blocks + FlacBlockOf(79, False, 'abcd') + FlacBlockOf(1, True, '') + Sound);
  Refused('no frame', 'fLaC' + Blocks + FlacBlockOf(1, True, '') + 'OggS' + StringOfChar(#$33, 2000));
end;

{ ---- files whose layout says "do not rewrite me" ---- }

function Str(const B: TBytes): AnsiString;
begin
  Result := '';
  SetLength(Result, Length(B));
  if Length(B) > 0 then Move(B[0], Result[1], Length(B));
end;

function LE32Str(V: Cardinal): AnsiString;
begin
  Result := AnsiChar(V and $FF) + AnsiChar((V shr 8) and $FF) + AnsiChar((V shr 16) and $FF) + AnsiChar(V shr 24);
end;

function BE32Str(V: Cardinal): AnsiString;
begin
  Result := AnsiChar(V shr 24) + AnsiChar((V shr 16) and $FF) + AnsiChar((V shr 8) and $FF) + AnsiChar(V and $FF);
end;

function LE64At(const S: AnsiString; APos: Integer): Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 7 downto 0 do Result := (Result shl 8) or Ord(S[APos + I]);
end;

function BE64At(const S: AnsiString; APos: Integer): Int64;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to 7 do Result := (Result shl 8) or Ord(S[APos + I]);
end;

function LE64Str(V: Int64): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to 7 do Result := Result + AnsiChar((V shr (8 * I)) and $FF);
end;

function BE64Str(V: Int64): AnsiString;
var
  I: Integer;
begin
  Result := '';
  for I := 7 downto 0 do Result := Result + AnsiChar((V shr (8 * I)) and $FF);
end;

// An ID3v2.3 text frame and a tag around frames (APadding zero bytes behind them)
function TextFrame(const AID, AText: AnsiString): AnsiString;
begin
  Result := AID + BE32Str(1 + Length(AText)) + #0#0 + #0 + AText;
end;

function Id3Of(const AFrames: AnsiString; APadding: Integer = 0): AnsiString;
var
  N: Integer;
begin
  N := Length(AFrames) + APadding;
  Result := 'ID3'#3#0#0 + AnsiChar((N shr 21) and $7F) + AnsiChar((N shr 14) and $7F) +
    AnsiChar((N shr 7) and $7F) + AnsiChar(N and $7F) + AFrames + StringOfChar(#0, APadding);
end;

// Tries to save the file with a new title (an ID3 frame) under another name
function RetitledId3(const AFile: string): Boolean;
var
  R: TTagReader;
begin
  Result := False;
  R := GetFileTagsObject(AFile);
  if R = nil then Exit;
  try
    if R.LoadFailed or not R.isUpdateable then Exit;
    R.Tags.SetFrameValue('TIT2', 'New title', TID3Frame);
    Result := R.SaveToFile(MEM + 'saved' + ExtractFileExt(AFile));
  finally
    R.Free;
  end;
end;

{ A DSF file that is shorter than its sound chunk says, and one whose pointer
  to the tag is not accepted: a save would append a tag at the wrong place }
procedure TTestDamagedFiles.ADsfThatIsCutOrPointsWrongIsNotRewritten;
var
  F: string;
  Plain, Tagged, S: AnsiString;
  TagLen: Int64;
begin
  F := FDir + 'good.dsf';
  WriteTestDsf(F, 3 * 4096, dpSquare);
  Plain := Str(ReadFileBytes(F));
  Tag(F, '', 'TIT2');
  Tagged := Str(ReadFileBytes(F));

  PutMemFile(MEM + 'plain.dsf', Bytes(Plain));
  AssertTrue('A whole file is written', RetitledId3(MEM + 'plain.dsf'));
  PutMemFile(MEM + 'tagged.dsf', Bytes(Tagged));
  AssertTrue('So is one with a tag', RetitledId3(MEM + 'tagged.dsf'));

  // the end of the sound is missing
  S := Copy(Plain, 1, Length(Plain) - 2000);
  PutMemFile(MEM + 'cut.dsf', Bytes(S));
  AssertFalse('A file cut inside its sound is not written', RetitledId3(MEM + 'cut.dsf'));

  // the sound chunk also counts the tag, so the pointer lies "inside the sound"
  AssertEquals('The sound chunk of the fixture', 'data', Copy(Tagged, 81, 4));
  TagLen := Length(Tagged) - LE64At(Tagged, 21);
  AssertTrue('The fixture has a tag', (TagLen > 10) and (TagLen < 4096));
  S := Copy(Tagged, 1, 84) + LE64Str(LE64At(Tagged, 85) + TagLen) + Copy(Tagged, 93, MaxInt);
  PutMemFile(MEM + 'pointer.dsf', Bytes(S));
  AssertFalse('A pointer that is not accepted: not written', RetitledId3(MEM + 'pointer.dsf'));
end;

{ A DFF file whose container ends in front of its chunks, and one with a tag
  chunk in front of compressed sound (the index of that sound holds positions) }
procedure TTestDamagedFiles.ADffWhoseChunksDoNotFitIsNotRewritten;
var
  F: string;
  Good, S, TagChunk, Id3: AnsiString;
  P, SoundPos: Integer;
  Size: Int64;
begin
  F := FDir + 'good.dff';
  WriteTestDff(F, 3 * 4096, dpSquare);
  Good := Str(ReadFileBytes(F));
  PutMemFile(MEM + 'good.dff', Bytes(Good));
  AssertTrue('A file in order is written', RetitledId3(MEM + 'good.dff'));

  // a container size of 0
  S := Copy(Good, 1, 4) + StringOfChar(#0, 8) + Copy(Good, 13, MaxInt);
  PutMemFile(MEM + 'empty.dff', Bytes(S));
  AssertFalse('A container that ends in front of its chunks: not written', RetitledId3(MEM + 'empty.dff'));

  // where the sound chunk is
  SoundPos := 0;
  P := 17;
  while P + 12 <= Length(Good) do
  begin
    Size := BE64At(Good, P + 4);
    if Copy(Good, P, 4) = 'DSD ' then SoundPos := P;
    P := P + 12 + Size + (Size and 1);
  end;
  AssertTrue('The fixture has its sound chunk', SoundPos > 0);
  Id3 := Id3Of(TextFrame('TIT2', 'Old'));
  TagChunk := 'ID3 ' + BE64Str(Length(Id3)) + Id3;
  AssertEquals('An even chunk', 0, Length(TagChunk) and 1);

  // the sound called compressed, the tag behind it: written
  S := Copy(Good, 1, SoundPos - 1) + 'DST ' + Copy(Good, SoundPos + 4, MaxInt) + TagChunk;
  S := Copy(S, 1, 4) + BE64Str(Length(S) - 12) + Copy(S, 13, MaxInt);
  PutMemFile(MEM + 'behind.dff', Bytes(S));
  AssertTrue('A tag behind compressed sound is replaced', RetitledId3(MEM + 'behind.dff'));

  // the tag in front of it: taking it out would move the sound
  S := Copy(Good, 1, SoundPos - 1) + TagChunk + 'DST ' + Copy(Good, SoundPos + 4, MaxInt);
  S := Copy(S, 1, 4) + BE64Str(Length(S) - 12) + Copy(S, 13, MaxInt);
  PutMemFile(MEM + 'front.dff', Bytes(S));
  AssertFalse('A tag in front of compressed sound: not written', RetitledId3(MEM + 'front.dff'));
end;

{ A container whose size ends inside the header of a chunk: the bytes of that
  header would be lost }
procedure TTestDamagedFiles.AWavOrAiffThatEndsInsideAChunkHeaderIsNotRewritten;
var
  F: string;
  Good, S, Snd: AnsiString;
  I: Integer;
begin
  F := FDir + 'good.wav';
  WritePatternWav(F, 3000);
  Good := Str(ReadFileBytes(F));
  PutMemFile(MEM + 'good.wav', Bytes(Good));
  AssertTrue('A WAV file in order is written', RetitledId3(MEM + 'good.wav'));
  S := Good + 'LIST' + LE32Str(4) + 'INFO';
  S := Copy(S, 1, 4) + LE32Str(Length(Good) - 8 + 4) + Copy(S, 9, MaxInt);
  PutMemFile(MEM + 'inside.wav', Bytes(S));
  AssertFalse('WAV: not written', RetitledId3(MEM + 'inside.wav'));

  Snd := '';
  SetLength(Snd, 8000);
  for I := 1 to Length(Snd) do Snd[I] := AnsiChar((I * 31) and $FF);
  Good := 'AIFF' +
    'COMM' + #0#0#0#18 + #0#2 + #0#0#$07#$D0 + #0#16 + #$40#$0E#$AC#$44#0#0#0#0#0#0 +
    'SSND' + #0#0#$1F#$48 + #0#0#0#0 + #0#0#0#0 + Snd;
  Good := 'FORM' + BE32Str(Length(Good)) + Good;
  PutMemFile(MEM + 'good.aiff', Bytes(Good));
  AssertTrue('An AIFF file in order is written', RetitledId3(MEM + 'good.aiff'));
  S := Good + 'ANNO' + BE32Str(4) + 'text';
  S := Copy(S, 1, 4) + BE32Str(Length(Good) - 8 + 4) + Copy(S, 9, MaxInt);
  PutMemFile(MEM + 'inside.aiff', Bytes(S));
  AssertFalse('AIFF: not written', RetitledId3(MEM + 'inside.aiff'));
end;

{ A comment block that announces one comment and holds two: the second one
  would be lost }
procedure TTestDamagedFiles.AFlacCommentBlockWithMoreThanItCountsIsNotRewritten;
var
  Sound: AnsiString;
begin
  Sound := #$FF#$F8 + StringOfChar(#$33, 2000);
  PutMemFile(MEM + 'more.flac', Bytes('fLaC' + FlacBlockOf(0, False, PlainStreamInfo) +
    FlacBlockOf(4, True, PlainComments + #9#0#0#0'ARTIST=Xy') + Sound));
  AssertFalse('Not written', Retitled(MEM + 'more.flac'));
  // zero bytes behind the comments are nothing to lose
  PutMemFile(MEM + 'zeros.flac', Bytes('fLaC' + FlacBlockOf(0, False, PlainStreamInfo) +
    FlacBlockOf(4, True, PlainComments + #0#0#0#0#0#0) + Sound));
  AssertTrue('Zero bytes behind the comments: written', Retitled(MEM + 'zeros.flac'));
end;

{ An ID3 tag with a frame behind more padding than is looked through, and one
  whose size is not written as the format asks: both read as less than they
  hold }
procedure TTestDamagedFiles.AnId3TagThatHidesDataIsNotRewritten;
var
  F: string;
  Good, Tag_: AnsiString;

  function WavWith(const ATag: AnsiString): TBytes;
  var
    S: AnsiString;
  begin
    S := Good + 'id3 ' + LE32Str(Length(ATag)) + ATag;
    if Odd(Length(ATag)) then S := S + #0;
    Result := Bytes(Copy(S, 1, 4) + LE32Str(Length(S) - 8) + Copy(S, 9, MaxInt));
  end;

begin
  F := FDir + 'good.wav';
  WritePatternWav(F, 3000);
  Good := Str(ReadFileBytes(F));

  PutMemFile(MEM + 'tag.wav', WavWith(Id3Of(TextFrame('TIT2', 'Old'), 600)));
  AssertTrue('A tag with padding is written', RetitledId3(MEM + 'tag.wav'));

  // a frame behind 20 MB of zeros
  Tag_ := TextFrame('TIT2', 'Old') + StringOfChar(#0, 20 * 1024 * 1024) + TextFrame('TPE1', 'Hidden');
  PutMemFile(MEM + 'far.wav', WavWith(Id3Of(Tag_)));
  AssertFalse('A frame behind a long run of zeros: not written', RetitledId3(MEM + 'far.wav'));

  // the size as a plain number (384): a byte with its top bit set
  Tag_ := TextFrame('TIT2', 'Old');
  Tag_ := 'ID3'#3#0#0#0#0#1#$80 + Tag_ + StringOfChar(#0, 384 - Length(Tag_));
  PutMemFile(MEM + 'size.wav', WavWith(Tag_));
  AssertFalse('A size that is not written as the format asks: not written', RetitledId3(MEM + 'size.wav'));
end;

{ A tag header that announces a footer which is not there: the ten bytes
  behind the tag are sound }
procedure TTestDamagedFiles.AnMp3TagWithoutItsFooterKeepsTheSound;
var
  Sound, S: AnsiString;
  After: TBytes;
  Tail: AnsiString;
begin
  Sound := DecodeStringBase64(MP3_FIXB_B64);
  S := 'ID3'#4#0#$10#0#0#0#20 + StringOfChar(#0, 20) + Sound;
  PutMemFile(MEM + 'footer.mp3', Bytes(S));
  AssertTrue('Written', RetitledId3(MEM + 'footer.mp3'));
  After := GetMemFile(MEM + 'saved.mp3');
  AssertTrue('Longer than the sound', Length(After) > Length(Sound));
  Tail := Copy(Str(After), Length(After) - Length(Sound) + 1, Length(Sound));
  AssertTrue('The whole sound is the end of the file', Tail = Sound);
end;

{ An M4A file whose track cannot be read: a save could not move the positions
  of the sound and has nothing to compare afterwards }
procedure TTestDamagedFiles.AnM4aWithoutAReadableTrackIsNotRewritten;
var
  F: string;
  Good, S: AnsiString;
  P: Integer;
begin
  F := FDir + 'good.m4a';
  WriteFileBytes(F, FromString(DecodeStringBase64(ALAC_FIX16_B64)));
  Tag(F, 'TITLE', '');
  Good := Str(ReadFileBytes(F));
  PutMemFile(MEM + 'good.m4a', Bytes(Good));
  AssertTrue('A file in order is written', Retitled(MEM + 'good.m4a'));

  P := Pos('tkhd', Good);
  AssertTrue('The fixture has a track header', P > 4);
  S := Copy(Good, 1, P - 5) + #0#0#0#0 + Copy(Good, P, MaxInt);
  PutMemFile(MEM + 'track.m4a', Bytes(S));
  AssertFalse('Not written', Retitled(MEM + 'track.m4a'));
end;

{ ---- what a save must leave as it was ---- }

function Holds(const AFile: TBytes; const APart: AnsiString): Boolean;
begin
  Result := Pos(APart, Str(AFile)) > 0;
end;

{ A tag header that says 144 bytes where the tag has 16: the sound begins
  inside what the header claims, and a repair must not take it for tag }
procedure TTestDamagedFiles.ARepairKeepsTheSoundInsideATagThatClaimsTooMuch;
var
  Sound, S, Tail: AnsiString;
  R: TTagReader;
  Ok: Boolean;
  After: TBytes;
begin
  Sound := DecodeStringBase64(MP3_FIXB_B64);
  AssertEquals('A frame of 16 bytes', 16, Length(TextFrame('TIT2', 'Title')));
  S := 'ID3'#3#0#0#0#0#1#16 + TextFrame('TIT2', 'Title') + Sound;
  PutMemFile(MEM + 'claims.mp3', Bytes(S));

  // an ordinary read refuses to save such a tag
  AssertFalse('Not written without a repair', RetitledId3(MEM + 'claims.mp3'));

  Ok := False;
  R := GetFileTagsObject(MEM + 'claims.mp3', False, True);
  try
    AssertTrue('Read for a repair', (R <> nil) and (not R.LoadFailed) and TID3Tags(R.Tags).Recovered);
    R.Tags.SetFrameValue('TIT2', 'New title', TID3Frame);
    Ok := R.SaveToFile(MEM + 'saved.mp3');
  finally
    R.Free;
  end;
  AssertTrue('The repair is written', Ok);
  After := GetMemFile(MEM + 'saved.mp3');
  AssertTrue('Longer than the sound', Length(After) > Length(Sound));
  Tail := Copy(Str(After), Length(After) - Length(Sound) + 1, Length(Sound));
  AssertTrue('The whole sound is the end of the file', Tail = Sound);
end;

{ Another program changes the file while its new version is being written:
  the new version was made from the old bytes and must not replace it }
procedure OtherProgramWrites(const AFile: string);
var
  S: TFileStream;
  B: Byte;
begin
  S := TFileStream.Create(AFile, fmOpenReadWrite or fmShareDenyNone);
  try
    S.Seek(0, soEnd);
    B := $5A;
    S.WriteBuffer(B, 1);
  finally
    S.Free;
  end;
end;

procedure TTestDamagedFiles.AFileChangedWhileItIsSavedIsNotReplaced;
var
  F: string;
  Before, After: TBytes;
  R: TTagReader;
  Ok: Boolean;
begin
  F := FDir + 'shared.wav';
  WritePatternWav(F, 3000);
  Before := ReadFileBytes(F);

  R := GetFileTagsObject(F);
  try
    R.Tags.SetFrameValue('TIT2', 'New title', TID3Frame);
    TagSavedHook := @OtherProgramWrites;
    try
      Ok := R.UpdateFile;
    finally
      TagSavedHook := nil;
    end;
    AssertFalse('Not replaced', Ok);
    AssertTrue('The reason is given', Pos('changed', R.LastUpdateError) > 0);
  finally
    R.Free;
  end;
  After := ReadFileBytes(F);
  AssertEquals('The file is what the other program made of it', Length(Before) + 1, Length(After));
  AssertTrue('Its bytes', CompareMem(@Before[0], @After[0], Length(Before)) and (After[High(After)] = $5A));
  AssertFalse('No temporary file is left', FileExists(TagTempName(F)));

  // without a change in between, the save goes through
  R := GetFileTagsObject(F);
  try
    R.Tags.SetFrameValue('TIT2', 'New title', TID3Frame);
    AssertTrue('Replaced', R.UpdateFile);
  finally
    R.Free;
  end;
end;

{ One read fails while the file is loaded, exactly where the tag is found:
  the tag must not count as absent, or the save would replace it }
procedure TTestDamagedFiles.AReadErrorWhileATagIsLoadedStopsTheSave;
var
  F: string;
  Good, Tag_, S, Snd: AnsiString;
  I: Integer;
begin
  Tag_ := Id3Of(TextFrame('TIT2', 'Old') + TextFrame('TPE1', 'Someone'));
  F := FDir + 'good.wav';
  WritePatternWav(F, 3000);
  Good := Str(ReadFileBytes(F));
  S := Good + 'id3 ' + LE32Str(Length(Tag_)) + Tag_;
  S := Copy(S, 1, 4) + LE32Str(Length(S) - 8) + Copy(S, 9, MaxInt);
  PutMemFile(MEM + 'flaky.wav', Bytes(S));
  AssertTrue('WAV: written when every read works', RetitledId3(MEM + 'flaky.wav'));
  FlakyAt := Length(Good);
  AssertFalse('WAV: not written after a failed read', RetitledId3(MEM + 'flaky.wav'));
  AssertEquals('The read did fail', -1, FlakyAt);

  Snd := '';
  SetLength(Snd, 8000);
  for I := 1 to Length(Snd) do Snd[I] := AnsiChar((I * 31) and $FF);
  Good := 'AIFF' +
    'COMM' + #0#0#0#18 + #0#2 + #0#0#$07#$D0 + #0#16 + #$40#$0E#$AC#$44#0#0#0#0#0#0 +
    'SSND' + #0#0#$1F#$48 + #0#0#0#0 + #0#0#0#0 + Snd;
  S := Good + 'ID3 ' + BE32Str(Length(Tag_)) + Tag_;
  S := 'FORM' + BE32Str(Length(S)) + S;
  PutMemFile(MEM + 'flaky.aiff', Bytes(S));
  FlakyAt := 8 + Length(Good);
  AssertFalse('AIFF: not written after a failed read', RetitledId3(MEM + 'flaky.aiff'));

  F := FDir + 'good.dff';
  WriteTestDff(F, 3 * 4096, dpSquare);
  Good := Str(ReadFileBytes(F));
  S := Good + 'ID3 ' + BE64Str(Length(Tag_)) + Tag_;
  S := Copy(S, 1, 4) + BE64Str(Length(S) - 12) + Copy(S, 13, MaxInt);
  PutMemFile(MEM + 'flaky.dff', Bytes(S));
  AssertTrue('DFF: written when every read works', RetitledId3(MEM + 'flaky.dff'));
  FlakyAt := Length(Good);
  AssertFalse('DFF: not written after a failed read', RetitledId3(MEM + 'flaky.dff'));

  F := FDir + 'good.dsf';
  WriteTestDsf(F, 3 * 4096, dpSquare);
  Tag(F, '', 'TIT2');
  S := Str(ReadFileBytes(F));
  PutMemFile(MEM + 'flaky.dsf', Bytes(S));
  FlakyAt := LE64At(S, 21);
  AssertFalse('DSF: not written after a failed read', RetitledId3(MEM + 'flaky.dsf'));

  S := Id3Of(TextFrame('TIT2', 'Old') + TextFrame('TPE1', 'Someone') + TextFrame('TALB', 'Album'), 40) +
    DecodeStringBase64(MP3_FIXB_B64);
  PutMemFile(MEM + 'flaky.mp3', Bytes(S));
  FlakyAt := 10 + Length(TextFrame('TIT2', 'Old'));
  AssertFalse('MP3: not written after a failed read', RetitledId3(MEM + 'flaky.mp3'));
end;

{ The text that names the encoder ends with a space: it is written back so }
procedure TTestDamagedFiles.TheVendorTextOfAFlacFileIsKeptAsItIs;
var
  Vendor: AnsiString;
begin
  Vendor := #5#0#0#0'test ';
  PutMemFile(MEM + 'vendor.flac', Bytes('fLaC' + FlacBlockOf(0, False, PlainStreamInfo) +
    FlacBlockOf(4, True, Vendor + #1#0#0#0 + #9#0#0#0'TITLE=Old') + #$FF#$F8 + StringOfChar(#$33, 2000)));
  AssertTrue('Written', Retitled(MEM + 'vendor.flac'));
  AssertTrue('The vendor text with its space', Holds(GetMemFile(MEM + 'saved.flac'), Vendor + #1#0#0#0));
end;

{ An ID3v2.2 tag names its free text frames TXX }
procedure TTestDamagedFiles.ReplayGainOfAnId3v22TagIsRead;
var
  Frames, Body: AnsiString;
  N: Integer;
  M: TAudioMetadata;
begin
  Body := #0'replaygain_track_gain'#0'-6.50 dB';
  Frames := 'TXX' + AnsiChar(0) + AnsiChar(0) + AnsiChar(Length(Body)) + Body;
  N := Length(Frames);
  PutMemFile(MEM + 'v22.mp3', Bytes('ID3'#2#0#0#0#0#0 + AnsiChar(N) + Frames + DecodeStringBase64(MP3_FIXB_B64)));
  M := ReadTrackMetadata(MEM + 'v22.mp3', False);
  AssertTrue('Read', M.ReadOk);
  AssertTrue('The track gain is among the ReplayGain fields: ' + M.AllTags,
    (Pos('REPLAYGAIN_TRACK_GAIN', UpperCase(M.AllTags)) > 0) and (Pos('-6.50', M.AllTags) > 0));
end;

{ The picture frame of ID3v2.2: three letters for the format (no end mark),
  the kind of picture, a description, the picture }
procedure TTestDamagedFiles.ACoverOfAnId3v22TagIsReadAndWritten;
var
  Pic, Body, Frames: AnsiString;
  R: TTagReader;
  Fr: TID3Frame;
  M: TMemoryStream;
  I: Integer;
begin
  Pic := #$FF#$D8#$FF#$E0;
  for I := 1 to 40 do Pic := Pic + AnsiChar(I * 5);
  Body := #0'JPG'#3'Front'#0 + Pic;
  Frames := 'PIC' + AnsiChar(0) + AnsiChar(0) + AnsiChar(Length(Body)) + Body;
  PutMemFile(MEM + 'cover22.mp3', Bytes('ID3'#2#0#0#0#0#0 + AnsiChar(Length(Frames)) + Frames +
    DecodeStringBase64(MP3_FIXB_B64)));
  R := GetFileTagsObject(MEM + 'cover22.mp3');
  try
    AssertTrue('Read', (R <> nil) and (not R.LoadFailed));
    AssertEquals('One picture', 1, R.Tags.ImageCount);
    AssertEquals('Its kind', 3, R.Tags.Images[0].PictureType);
    AssertEquals('Its format', 'image/jpeg', R.Tags.Images[0].MIMEType);
    AssertEquals('Its description', 'Front', R.Tags.Images[0].Description);
    AssertEquals('Its bytes', Length(Pic), R.Tags.Images[0].Image.Size);
  finally
    R.Free;
  end;

  // written in the same form
  Body := #0'Old';
  Frames := 'TT2' + AnsiChar(0) + AnsiChar(0) + AnsiChar(Length(Body)) + Body;
  PutMemFile(MEM + 'plain22.mp3', Bytes('ID3'#2#0#0#0#0#0 + AnsiChar(Length(Frames)) + Frames +
    DecodeStringBase64(MP3_FIXB_B64)));
  R := GetFileTagsObject(MEM + 'plain22.mp3');
  M := TMemoryStream.Create;
  try
    AssertTrue('Read', (R <> nil) and (not R.LoadFailed));
    M.WriteBuffer(Pic[1], Length(Pic));
    Fr := TID3Frame.Create('PIC');
    Fr.Tagger := R.Tags;
    Fr.LoadFromImageStream(M, 'PNG', 3, True);
    R.Tags.Add(Fr);
    AssertTrue('Written', R.SaveToFile(MEM + 'saved.mp3'));
  finally
    M.Free;
    R.Free;
  end;
  AssertTrue('The frame as ID3v2.2 asks', Holds(GetMemFile(MEM + 'saved.mp3'), #0'PNG'#3#0 + Pic));
end;

{ A file with an ID3v2 tag and an ID3v1 tag at its end: when the last field
  is emptied, the values of the ID3v1 tag must not appear in its place }
procedure TTestDamagedFiles.AnEmptiedTagDoesNotBringTheOldId3v1ValuesBack;
var
  V1, S: AnsiString;
  R: TTagReader;
  Ok: Boolean;
  N: Integer;
begin
  V1 := 'TAG' + 'Thirty letters of an old title' + StringOfChar(#0, 125 - 30);
  AssertEquals(128, Length(V1));
  S := Id3Of(TextFrame('TIT2', 'The whole title')) + DecodeStringBase64(MP3_FIXB_B64) + V1;
  PutMemFile(MEM + 'both.mp3', Bytes(S));

  Ok := False;
  R := GetFileTagsObject(MEM + 'both.mp3');
  try
    AssertTrue('Read', (R <> nil) and (not R.LoadFailed));
    AssertEquals('The title of the ID3v2 tag', 'The whole title', R.GetCommonTags.Title);
    while R.Tags.Count > 0 do
      R.Tags.Remove(R.Tags.Frames[0]);
    Ok := R.SaveToFile(MEM + 'saved.mp3');
  finally
    R.Free;
  end;
  AssertTrue('Written', Ok);
  AssertTrue('The ID3v1 tag is still at the end', Copy(Str(GetMemFile(MEM + 'saved.mp3')),
    Length(GetMemFile(MEM + 'saved.mp3')) - 127, 128) = V1);

  R := GetFileTagsObject(MEM + 'saved.mp3');
  try
    AssertTrue('Read again', (R <> nil) and (not R.LoadFailed));
    N := R.Tags.Count;
    AssertEquals('No field came back: ' + R.GetCommonTags.Title, 0, N);
  finally
    R.Free;
  end;
end;

{ A free-form entry of another program has its own "mean" text: an edit of
  its value keeps it }
procedure TTestDamagedFiles.AnM4aEntryKeepsItsOwnName;
var
  F: string;
  S: AnsiString;
  R: TTagReader;
  Ok: Boolean;
begin
  F := FDir + 'own.m4a';
  WriteFileBytes(F, FromString(DecodeStringBase64(ALAC_FIX16_B64)));
  Tag(F, 'REPLAYGAIN_TRACK_GAIN', '');
  S := Str(ReadFileBytes(F));
  AssertTrue('The fixture has its free-form entry', Pos('com.apple.iTunes', S) > 0);
  S := StringReplace(S, 'com.apple.iTunes', 'org.example.tags', [rfReplaceAll]);
  PutMemFile(MEM + 'own.m4a', Bytes(S));

  Ok := False;
  R := GetFileTagsObject(MEM + 'own.m4a');
  try
    AssertTrue('Read', (R <> nil) and (not R.LoadFailed));
    R.Tags.SetFrameValue('REPLAYGAIN_TRACK_GAIN', '-3.21 dB', TVorbisFrame);
    Ok := R.SaveToFile(MEM + 'saved.m4a');
  finally
    R.Free;
  end;
  AssertTrue('Written', Ok);
  AssertTrue('The new value', Holds(GetMemFile(MEM + 'saved.m4a'), '-3.21 dB'));
  AssertTrue('Under its own name', Holds(GetMemFile(MEM + 'saved.m4a'), 'org.example.tags'));
  AssertFalse('Not under another', Holds(GetMemFile(MEM + 'saved.m4a'), 'com.apple.iTunes'));
end;

{ A tag chunk that holds bytes but no ID3 tag: what it is is not known }
procedure TTestDamagedFiles.ATagChunkWithoutATagIsNotOverwritten;
var
  F: string;
  Good, S, Snd, Junk: AnsiString;
  I: Integer;
begin
  Junk := 'XYZ' + StringOfChar(#$55, 21);
  F := FDir + 'good.wav';
  WritePatternWav(F, 3000);
  Good := Str(ReadFileBytes(F));
  S := Good + 'id3 ' + LE32Str(Length(Junk)) + Junk;
  S := Copy(S, 1, 4) + LE32Str(Length(S) - 8) + Copy(S, 9, MaxInt);
  PutMemFile(MEM + 'junk.wav', Bytes(S));
  AssertFalse('WAV: not written', RetitledId3(MEM + 'junk.wav'));
  // a chunk of zeros holds nothing
  S := Good + 'id3 ' + LE32Str(24) + StringOfChar(#0, 24);
  S := Copy(S, 1, 4) + LE32Str(Length(S) - 8) + Copy(S, 9, MaxInt);
  PutMemFile(MEM + 'zeros.wav', Bytes(S));
  AssertTrue('WAV: a chunk of zeros is replaced', RetitledId3(MEM + 'zeros.wav'));

  Snd := '';
  SetLength(Snd, 8000);
  for I := 1 to Length(Snd) do Snd[I] := AnsiChar((I * 31) and $FF);
  Good := 'AIFF' +
    'COMM' + #0#0#0#18 + #0#2 + #0#0#$07#$D0 + #0#16 + #$40#$0E#$AC#$44#0#0#0#0#0#0 +
    'SSND' + #0#0#$1F#$48 + #0#0#0#0 + #0#0#0#0 + Snd + 'ID3 ' + BE32Str(Length(Junk)) + Junk;
  Good := 'FORM' + BE32Str(Length(Good)) + Good;
  PutMemFile(MEM + 'junk.aiff', Bytes(Good));
  AssertFalse('AIFF: not written', RetitledId3(MEM + 'junk.aiff'));
end;

{ A damaged ID3v2.4 tag with a footer: the copy made before a repair is the
  whole tag, footer included }
procedure TTestDamagedFiles.TheCopyForARepairHoldsTheFooter;
var
  Frames, Head, Tag_: AnsiString;
  R: TTagReader;
  T: TID3Tags;
begin
  Frames := TextFrame('TIT2', 'Old') + '?!?!?' + TextFrame('TPE1', 'Someone') + TextFrame('TALB', 'Album');
  Head := #4#0#$10#0#0#0 + AnsiChar(Length(Frames));
  Tag_ := 'ID3' + Head + Frames + '3DI' + Head;
  PutMemFile(MEM + 'footer.mp3', Bytes(Tag_ + DecodeStringBase64(MP3_FIXB_B64)));
  R := GetFileTagsObject(MEM + 'footer.mp3', False, True);
  try
    AssertTrue('Read', (R <> nil) and (not R.LoadFailed) and (R.Tags is TID3Tags));
    T := TID3Tags(R.Tags);
    AssertTrue('Found the frames behind the damage', T.Recovered);
    AssertEquals('The copy is the tag with its footer', Length(Tag_), Length(T.RecoverRaw));
  finally
    R.Free;
  end;
end;

procedure TTestDamagedFiles.DamagedDsfFiles;
var
  F: string;
begin
  F := FDir + 'good.dsf';
  WriteTestDsf(F, 3 * 4096, dpSquare);
  Tag(F, '', 'TIT2');
  Damage(ReadFileBytes(F), '.dsf', ROUNDS);
  Report('DSF');
end;

procedure TTestDamagedFiles.DamagedDffFiles;
var
  F: string;
begin
  F := FDir + 'good.dff';
  WriteTestDff(F, 3 * 4096, dpSquare);
  Tag(F, '', 'TIT2');
  Damage(ReadFileBytes(F), '.dff', ROUNDS);
  Report('DFF');
end;

{ ---- a call that must come to an end ---- }

type
  TTimedCall = class(TThread)
  public
    Proc: TThreadMethod;
    Error: string;
    procedure Execute; override;
  end;

procedure TTimedCall.Execute;
begin
  try
    Proc();
  except
    on E: Exception do Error := E.ClassName + ': ' + E.Message;
  end;
end;

{ AProc on a thread of its own: False when it is still running after AMs. A
  thread that hangs is stopped where it is (its memory is lost, the test has
  failed anyway), so the test program can still end }
function EndsWithin(AProc: TThreadMethod; AMs: Cardinal; out AError: string): Boolean;
var
  T: TTimedCall;
begin
  AError := '';
  T := TTimedCall.Create(True);
  T.Proc := AProc;
  T.FreeOnTerminate := False;
  T.Start;
  Result := WaitForSingleObject(T.Handle, AMs) = WAIT_OBJECT_0;
  if Result then
  begin
    AError := T.Error;
    T.Free;
  end
  else
    TerminateThread(T.Handle, 1);
end;

var
  GChannels: Integer;
  GTimedFile: string;

type
  TTimedSteps = class
    procedure DffChannels;
    procedure FlacSeek;
  end;

procedure TTimedSteps.DffChannels;
begin
  GChannels := DsdFileChannels(GTimedFile);
end;

procedure TTimedSteps.FlacSeek;
var
  R: TFlacReader;
  Buf: array[0..4095] of Byte;
begin
  R := TFlacReader.Create(GTimedFile);
  try
    R.Seek(0.5);
    R.ReadData(@Buf[0], SizeOf(Buf));
  finally
    R.Free;
  end;
end;

{ A sub-chunk of PROP whose size is negative as a 64-bit number would send
  the reader back to its own header, again and again }
procedure TTestDamagedFiles.ADffWithASubChunkThatPointsBackIsRefused;
var
  F, Err: string;
  S: AnsiString;
  P: Integer;
  Steps: TTimedSteps;
begin
  F := FDir + 'good.dff';
  WriteTestDff(F, 3 * 4096, dpSquare);
  S := Str(ReadFileBytes(F));
  P := Pos('PROP', S);
  AssertTrue('The fixture has its PROP chunk', P > 0);
  AssertEquals('Its first sub-chunk is the rate', 'FS  ', Copy(S, P + 16, 4));
  S := Copy(S, 1, P + 19) + #$FF#$FF#$FF#$FF#$FF#$FF#$FF#$F4 + Copy(S, P + 28, MaxInt);
  PutMemFile(MEM + 'back.dff', Bytes(S));
  GTimedFile := MEM + 'back.dff';
  GChannels := -1;
  Steps := TTimedSteps.Create;
  try
    AssertTrue('The open comes to an end', EndsWithin(@Steps.DffChannels, 5000, Err));
  finally
    Steps.Free;
  end;
  AssertEquals('And refuses the file', 0, GChannels);
end;

function Crc8Of(const S: AnsiString): Byte;
var
  I, K: Integer;
begin
  Result := 0;
  for I := 1 to Length(S) do
  begin
    Result := Result xor Ord(S[I]);
    for K := 1 to 8 do
      if (Result and $80) <> 0 then Result := Byte((Result shl 1) xor $07)
      else Result := Byte(Result shl 1);
  end;
end;

{ A subframe that says more bits are wasted than a sample has: its sample
  size would turn negative, the reader would step back in front of the frame
  and find the same frame again for ever - a seek would never return }
procedure TTestDamagedFiles.AFlacFrameWithMoreWastedBitsThanItsSizeIsRefused;
var
  S, Head, Err: AnsiString;
  Steps: TTimedSteps;
  Ok: Boolean;
begin
  // STREAMINFO (mono, 16 bit, 44.1 kHz, blocks of 4096, 100000 samples) and 1 KB padding
  S := 'fLaC' + #0#0#0#34 + #$10#0#$10#0 + #0#0#0#0#0#0 +
    BE64Str((Int64(44100) shl 44) or (Int64(15) shl 36) or 100000) + StringOfChar(#0, 16) +
    #$81#0#4#0 + StringOfChar(#0, 1024);
  // a frame: fixed block size, 4096 samples, mono, 16 bit, frame number 0
  Head := #$FF#$F8#$C0#$08#0;
  Head := Head + AnsiChar(Crc8Of(Head));
  // a verbatim subframe with the wasted-bits flag and 17 wasted bits
  S := S + Head + #$03#0#0#$80 + StringOfChar(#0, 8192) + #0#0;
  PutMemFile(MEM + 'wasted.flac', Bytes(S));
  GTimedFile := MEM + 'wasted.flac';
  Steps := TTimedSteps.Create;
  try
    Ok := EndsWithin(@Steps.FlacSeek, 5000, Err);
  finally
    if Ok then Steps.Free;
  end;
  AssertTrue('Open and seek come to an end', Ok);
end;

{ One changed byte inside a FLAC frame (a bad sector, a broken download): the
  frame's checksum tells. It is silence of its length, the frames before and
  after it play as they are, and the track keeps its length }
procedure TTestDamagedFiles.ADamagedFlacFrameIsSilenceOfItsLength;
const
  BLOCK = 4096;
var
  S: AnsiString;
  FrameLen, Second, I, Ch, Total, Want, V, DamagedSeen: Integer;
  R: TFlacReader;
  Data: array of SmallInt;
begin
  WritePatternFlac(FDir + 'good.flac', 3 * BLOCK);
  S := Str(ReadFileBytes(FDir + 'good.flac'));
  FrameLen := (Length(S) - 42) div 3;
  Second := 42 + FrameLen + 1;           // 1-based: the second frame's first byte
  AssertEquals('The second frame begins with its sync code', #$FF#$F8, Copy(S, Second, 2));
  S[Second + 500] := AnsiChar(Ord(S[Second + 500]) xor $10);
  PutMemFile(MEM + 'dmg.flac', Bytes(S));
  R := TFlacReader.Create(MEM + 'dmg.flac');
  try
    Want := 3 * BLOCK * 4;
    SetLength(Data, 3 * BLOCK * 2 + 64);
    Total := 0;
    repeat
      I := R.ReadData(@Data[Total div 2], Want - Total);
      Inc(Total, I);
    until (I <= 0) or (Total >= Want);
    DamagedSeen := R.DamagedFrames;
  finally
    R.Free;
  end;
  AssertEquals('The track keeps its length', Want, Total);
  AssertEquals('And the reader says how many frames were damaged', 1, DamagedSeen);
  for I := 0 to 3 * BLOCK - 1 do
    for Ch := 0 to 1 do
    begin
      V := Data[I * 2 + Ch];
      if (I >= BLOCK) and (I < 2 * BLOCK) then
      begin
        if V <> 0 then Fail(Format('Frame %d of the damaged block is not silent: %d', [I, V]));
      end
      else if V <> PatternSample(I, Ch, 16) then
        Fail(Format('Frame %d, channel %d: %d instead of %d', [I, Ch, V, PatternSample(I, Ch, 16)]));
    end;
end;

function AlacDecoded(const AFile: string): TBytes;
var
  R: TAlacReader;
  Got, Total: Integer;
begin
  Result := nil;
  Total := 0;
  R := TAlacReader.Create(AFile);
  try
    repeat
      SetLength(Result, Total + 65536);
      Got := R.ReadData(@Result[Total], 65536);
      if Got > 0 then Inc(Total, Got);
    until Got <= 0;
  finally
    R.Free;
  end;
  SetLength(Result, Total);
end;

{ An Apple Lossless packet that cannot be decoded: silence of its length, as
  in an AAC file - the packets after it play as they are, the track keeps its
  length }
procedure TTestDamagedFiles.ADamagedAlacPacketIsSilenceOfItsLength;
var
  G, B, Good, Bad: TBytes;
  M: TMp4File;
  Off: Int64;
  Tail: Integer;
begin
  G := FromString(DecodeStringBase64(ALAC_FIX16_B64));
  PutMemFile(MEM + 'good.m4a', G);
  Good := AlacDecoded(MEM + 'good.m4a');
  M := TMp4File.Create(MEM + 'good.m4a');
  try
    AssertTrue('The fixture has two packets or more: ' + IntToStr(M.PacketCount), M.PacketCount >= 2);
    Off := M.PacketOffset(0);
  finally
    M.Free;
  end;
  { the first packet says it holds a frame count of its own: the 32 bits
    behind are its sound and make a count beyond the packet }
  B := Copy(G);
  B[Off + 2] := B[Off + 2] or $10;
  B[Off + 3] := $FF;
  PutMemFile(MEM + 'bad.m4a', B);
  Bad := AlacDecoded(MEM + 'bad.m4a');
  AssertEquals('As long as the good file', Length(Good), Length(Bad));
  Tail := Min(4096, Length(Good) div 8);
  AssertTrue('The end of the file is the same',
    CompareMem(@Good[Length(Good) - Tail], @Bad[Length(Bad) - Tail], Tail));
end;

// Everything a Monkey's Audio file in memory gives, and how many of its
// frames were damaged
function ApeDecoded(const AFile: string; out ADamaged: Integer): TBytes;
var
  R: TApeReader;
  N, Total: Integer;
begin
  Result := nil;
  Total := 0;
  R := TApeReader.Create(AFile);
  try
    repeat
      SetLength(Result, Total + 65536);
      N := R.ReadData(@Result[Total], 65536);
      Inc(Total, N);
    until N <= 0;
    ADamaged := R.DamagedFrames;
  finally
    R.Free;
  end;
  SetLength(Result, Total);
end;

{ A frame of a Monkey's Audio file whose bytes were changed is silence of its
  length, counted; the frames after it play as they are }
procedure TTestDamagedFiles.ADamagedApeFrameIsSilenceOfItsLength;
var
  G, B, Good, Bad: TBytes;
  S: TBytesStream;
  Info: TApeInfo;
  Damaged, I, Tail: Integer;
begin
  { five frames: four of silence, then sound }
  G := FromString(DecodeStringBase64(APE_SILENT16_1000_B64));
  PutMemFile(MEM + 'good.ape', G);
  Good := ApeDecoded(MEM + 'good.ape', Damaged);
  AssertEquals(0, Damaged);
  AssertEquals(APE_SILENT16_1000_BYTES, Length(Good));
  S := TBytesStream.Create(Copy(G));
  try
    ApeReadInfo(S, Info);
  finally
    S.Free;
  end;
  AssertEquals(Int64(5), Info.Frames);

  { the second frame: its checksum changed }
  B := Copy(G);
  B[Info.Seek[1] + 1] := B[Info.Seek[1] + 1] xor $20;
  PutMemFile(MEM + 'bad.ape', B);
  Bad := ApeDecoded(MEM + 'bad.ape', Damaged);
  AssertEquals('One frame was damaged', 1, Damaged);
  AssertEquals('As long as the good file', Length(Good), Length(Bad));
  AssertTrue('... and the same: the frame was silence, the others play', CompareMem(@Good[0], @Bad[0], Length(Good)));

  { the last frame, the one with the sound: silence in its place, the same length }
  B := Copy(G);
  I := Integer(Info.Seek[4] + (Info.DataEnd - Info.Seek[4]) div 2);
  B[I] := B[I] xor $08;
  PutMemFile(MEM + 'bad.ape', B);
  Bad := ApeDecoded(MEM + 'bad.ape', Damaged);
  AssertEquals(1, Damaged);
  AssertEquals(Length(Good), Length(Bad));
  Tail := Integer(Info.FinalBlocks) * 4;
  for I := Length(Bad) - Tail to High(Bad) do
    if Bad[I] <> 0 then Fail('The damaged frame is not silence');

  { the file cut off inside the last frame }
  B := Copy(G, 0, Integer(Info.Seek[4]) + 40);
  PutMemFile(MEM + 'bad.ape', B);
  Bad := ApeDecoded(MEM + 'bad.ape', Damaged);
  AssertEquals(1, Damaged);
  AssertEquals(Length(Good), Length(Bad));
end;

{ Monkey's Audio files damaged many ways, through the reader: opened, read to
  the end, read again from two places. No fault of the code, whatever the
  file says. (Tags and the engine follow when the format is in the program.) }
procedure TTestDamagedFiles.DamagedApeFilesAreReadWithoutAFault;
const
  ROUNDS = 400;
var
  Goods: array[0..4] of TBytes;
  T: TTagReader;
  G, Bad: TBytes;
  K, Round, Kind, Pos, N, I, Len, Total: Integer;
  What: string;
  R: TApeReader;
  Buf: TBytes;

  function Where: Integer;
  begin
    case Next(4) of
      0, 1: Result := Next(Min(Length(G), 256));
      2:    Result := Length(G) - 1 - Next(Min(Length(G), 512));
    else
      Result := Next(Length(G));
    end;
    if Result < 0 then Result := 0;
    if Result >= Length(G) then Result := Length(G) - 1;
  end;

begin
  Goods[0] := FromString(DecodeStringBase64(APE_D16_3000_B64));
  Goods[1] := FromString(DecodeStringBase64(APE_SILENT16_1000_B64));
  Goods[2] := FromString(DecodeStringBase64(APE_L24_3000_B64));
  Goods[3] := FromString(DecodeStringBase64(APE_A8_2000_B64));
  Goods[4] := FromString(ApeFileWithTags);
  Buf := nil;
  SetLength(Buf, 65536);
  for K := 0 to High(Goods) do
  begin
    G := Goods[K];
    for Round := 1 to ROUNDS do
    begin
      Bad := Copy(G);
      Kind := Next(5);
      Pos := Where;
      case Kind of
        0: begin
             Len := Next(Length(G));
             SetLength(Bad, Len);
             What := Format('cut to %d bytes', [Len]);
           end;
        1: begin
             N := 1 + Next(8);
             for I := 1 to N do Bad[Where] := Byte(Next(256));
             What := Format('%d bytes changed', [N]);
           end;
        2: begin
             for I := 0 to 3 do
               if Pos + I < Length(Bad) then Bad[Pos + I] := $FF;
             What := Format('FF FF FF FF at %d', [Pos]);
           end;
        3: begin
             for I := 0 to 3 do
               if Pos + I < Length(Bad) then Bad[Pos + I] := 0;
             What := Format('00 00 00 00 at %d', [Pos]);
           end;
      else
        begin
          N := 1 + Next(64);
          if Pos + N < Length(Bad) then
          begin
            Move(Bad[Pos + N], Bad[Pos], Length(Bad) - Pos - N);
            SetLength(Bad, Length(Bad) - N);
          end;
          What := Format('%d bytes taken out at %d', [N, Pos]);
        end;
      end;
      What := Format('file %d, round %d (%s)', [K, Round, What]);
      PutMemFile(MEM + 'bad.ape', Bad);
      try
        R := TApeReader.Create(MEM + 'bad.ape');
        try
          { to the end - but not for ever, whatever length the file claims }
          Total := 0;
          repeat
            N := R.ReadData(@Buf[0], Length(Buf));
            Inc(Total, N);
          until (N <= 0) or (Total > 64 * 1024 * 1024);
          R.Seek(0.37);
          R.ReadData(@Buf[0], Length(Buf));
          R.Seek(0.999);
          R.ReadData(@Buf[0], Length(Buf));
          R.Seek(0);
          R.ReadData(@Buf[0], 4096);
          R.GetProgress;
        finally
          R.Free;
        end;
      except
        on E: Exception do
          if IsFault(E) then
            FProblems.Add(What + ': ' + E.ClassName + ' ' + E.Message);
      end;
      { its tags read, a field set, saved: the tag library never raises }
      try
        T := GetFileTagsObject(MEM + 'bad.ape');
        try
          if T <> nil then
          begin
            T.Tags.GetFrameValue('TITLE');
            T.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
            T.SaveToFile(MEM + 'saved.ape');
          end;
        finally
          T.Free;
        end;
        T := GetFileTagsObject(MEM + 'bad.ape', True);
        T.Free;
      except
        on E: Exception do
          FProblems.Add(What + ': the tag library raised ' + E.ClassName + ' ' + E.Message);
      end;
    end;
  end;
  Report('APE');
end;

{ An APE tag whose numbers do not fit what is there was not read to its end:
  a save would lose what lay behind, so nothing is written }
procedure TTestDamagedFiles.AnApeTagThatDoesNotFitIsNotRewritten;
var
  Plain, Items, Good, S: AnsiString;
  N: Integer;

  function Retitle(const AFile: string): Boolean;
  var
    R: TTagReader;
  begin
    R := GetFileTagsObject(AFile);
    try
      Result := (R <> nil) and (not R.LoadFailed);
      if Result then
      begin
        R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
        { (a file in memory is saved beside itself: replacing needs a disk) }
        Result := R.SaveToFile(MEM + 'saved.ape');
      end;
    finally
      R.Free;
    end;
  end;

  procedure NotWritten(const AWhat: string; const AFile: AnsiString);
  begin
    PutMemFile(MEM + 'tag.ape', Bytes(AFile));
    AssertFalse(AWhat + ': not written', Retitle(MEM + 'tag.ape'));
    AssertTrue(AWhat + ': the file as it was', Str(GetMemFile(MEM + 'tag.ape')) = AFile);
  end;

begin
  Good := ApeFileWithTags;
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  Items := Copy(Good, Length(Plain) + 33, Length(Good) - Length(Plain) - 64);
  PutMemFile(MEM + 'good.ape', Bytes(Good));
  AssertTrue('A file in order is written', Retitle(MEM + 'good.ape'));
  S := Str(GetMemFile(MEM + 'saved.ape'));
  AssertTrue('... with its new title, and the sound in front of the tag',
    (Pos(ApeItem('TITLE', 0, 'Another title'), S) > 0) and (Copy(S, 1, Length(Plain)) = Plain));

  NotWritten('more items counted than there are', Plain + ApeTagBytes(Items, 12));
  NotWritten('fewer items counted than there are', Plain + ApeTagBytes(Items, 9));
  NotWritten('no item counted', Plain + ApeTagBytes(Items, 0));
  { the first item says its value is 16 MB long }
  S := Items;
  S[4] := #1;
  NotWritten('a value larger than the tag', Plain + ApeTagBytes(S, 10));
  { a name that never ends }
  NotWritten('a name without its end',
    Plain + ApeTagBytes(ApeItem(StringOfChar('A', 300), 0, 'x') + Items, 11));
  NotWritten('a name of one zero byte', Plain + ApeTagBytes(ApeItem('', 0, 'x') + Items, 11));
  { the foot: a size beyond the file, a size too small for a foot, the mark of a head }
  S := Plain + ApeTagBytes(Items, 10);
  N := Length(S) - 32 + 12;                       // the size, in the foot
  S[N + 1] := #$FF; S[N + 2] := #$FF; S[N + 3] := #$FF; S[N + 4] := #$7F;
  NotWritten('a tag larger than the file', S);
  S := Plain + ApeTagBytes(Items, 10);
  S[N + 1] := #5; S[N + 2] := #0; S[N + 3] := #0; S[N + 4] := #0;
  NotWritten('a tag smaller than its foot', S);
  S := Plain + ApeTagBytes(Items, 10);
  S[Length(S) - 32 + 20 + 4] := #$A0;
  NotWritten('a foot that says it is a head', S);
  { two items with one name: a save could keep only one }
  NotWritten('a name twice', Plain + ApeTagBytes(Items + ApeItem('Private Data', 2, 'again'), 11));
end;

{ A file whose frames are all damaged is not played as silence from end to
  end: after a number of them in a row the track ends there }
procedure TTestDamagedFiles.AFlacOfOnlyDamagedFramesEnds;
const
  BLOCK = 4096;
  FRAMES = 40;
var
  S: AnsiString;
  FrameLen, I, Got, Total: Integer;
  R: TFlacReader;
  Buf: array of Byte;
begin
  WritePatternFlac(FDir + 'good.flac', FRAMES * BLOCK);
  S := Str(ReadFileBytes(FDir + 'good.flac'));
  FrameLen := (Length(S) - 42) div FRAMES;
  for I := 0 to FRAMES - 1 do
    S[42 + I * FrameLen + 1 + 500] := AnsiChar(Ord(S[42 + I * FrameLen + 1 + 500]) xor $10);
  PutMemFile(MEM + 'alldmg.flac', Bytes(S));
  SetLength(Buf, 65536);
  Total := 0;
  R := TFlacReader.Create(MEM + 'alldmg.flac');
  try
    repeat
      Got := R.ReadData(@Buf[0], Length(Buf));
      Inc(Total, Got);
    until Got <= 0;
  finally
    R.Free;
  end;
  AssertTrue('It ends long before its length: ' + IntToStr(Total div 4) + ' frames',
    Total div 4 < 20 * BLOCK);
end;

{ STREAMINFO may give the length as 0, 'not known' (an encoder writing into
  a pipe, a stream recording): the length comes from the last frame, so the
  track has a length, a progress and a place to seek to }
procedure TTestDamagedFiles.AFlacWithoutItsLengthGetsIt;
const
  FRAMES = 5 * 4096 + 1000;
var
  S: AnsiString;
  R: TFlacReader;
  Buf: array[0..3] of SmallInt;
begin
  WritePatternFlac(FDir + 'good.flac', FRAMES);
  S := Str(ReadFileBytes(FDir + 'good.flac'));
  { the low 36 bits of the eight bytes from byte 18 on: the total }
  S[22] := AnsiChar(Ord(S[22]) and $F0);
  S[23] := #0; S[24] := #0; S[25] := #0; S[26] := #0;
  PutMemFile(MEM + 'nolength.flac', Bytes(S));
  R := TFlacReader.Create(MEM + 'nolength.flac');
  try
    AssertEquals('The length from the last frame', Int64(FRAMES) * 4, R.DataSize);
    R.Seek(0.5);
    AssertEquals('A whole frame at the middle', 8, R.ReadData(@Buf[0], 8));
    AssertEquals('The sample of the middle', PatternSample(FRAMES div 2, 0, 16), Buf[0]);
    AssertTrue('A progress', R.GetProgress > 0.45);
  finally
    R.Free;
  end;
end;

{ A seek table that belongs to another file (a cutting tool kept the table of
  the longer one): a point whose byte position lies in a later frame than the
  point says, or outside the file. The seek still arrives at its sample. }
procedure TTestDamagedFiles.AFlacSeekTableOfAnotherFileIsNotBelieved;
const
  BLOCK  = 4096;
  BLOCKS = 30;
  TARGET = 11 * BLOCK + 100;

  procedure Check(const AWhat: string; APointSample, APointFrame: Integer);
  var
    S: AnsiString;
    FrameLen: Integer;
    R: TFlacReader;
    Buf: array[0..3] of SmallInt;
  begin
    WritePatternFlac(FDir + 'good.flac', BLOCKS * BLOCK);
    S := Str(ReadFileBytes(FDir + 'good.flac'));
    FrameLen := (Length(S) - 42) div BLOCKS;
    // STREAMINFO is no longer the last block; a SEEKTABLE with one point follows
    S[5] := #0;
    Insert(#$83#0#0#18 + BE64Str(APointSample) + BE64Str(Int64(APointFrame) * FrameLen) +
      AnsiChar(BLOCK shr 8) + AnsiChar(BLOCK and $FF), S, 43);
    PutMemFile(MEM + 'table.flac', Bytes(S));
    R := TFlacReader.Create(MEM + 'table.flac');
    try
      R.Seek(TARGET / (BLOCKS * BLOCK));
      AssertEquals(AWhat + ': a whole frame', 8, R.ReadData(@Buf[0], 8));
      AssertEquals(AWhat + ': the left sample', PatternSample(TARGET, 0, 16), Buf[0]);
      AssertEquals(AWhat + ': the right sample', PatternSample(TARGET, 1, 16), Buf[1]);
      AssertEquals(AWhat + ': the left sample after it', PatternSample(TARGET + 1, 0, 16), Buf[2]);
      AssertEquals(AWhat + ': the progress', (TARGET + 2) / (BLOCKS * BLOCK), R.GetProgress, 0.00001);
    finally
      R.Free;
    end;
  end;

begin
  Check('A point that fits', 10 * BLOCK, 10);
  Check('A point in a later frame', 10 * BLOCK, 20);
  Check('A point outside the file', 10 * BLOCK, BLOCKS + 10);
  Check('A point in an earlier frame', 10 * BLOCK, 2);
end;

{ ---- Monkey's Audio: numbers of the file that are checked before they are used ---- }

type
  // counts what is read from it
  TCountingStream = class(TBytesStream)
  public
    BytesRead: Int64;
    function Read(var Buffer; Count: Longint): Longint; override;
  end;

function TCountingStream.Read(var Buffer; Count: Longint): Longint;
begin
  Result := inherited Read(Buffer, Count);
  if Result > 0 then Inc(BytesRead, Result);
end;

procedure Put32(var B: TBytes; AAt: Integer; AValue: Cardinal);
begin
  B[AAt] := AValue and $FF;
  B[AAt + 1] := (AValue shr 8) and $FF;
  B[AAt + 2] := (AValue shr 16) and $FF;
  B[AAt + 3] := AValue shr 24;
end;

function Get32(const B: TBytes; AAt: Integer): Cardinal;
begin
  Result := Cardinal(B[AAt]) or (Cardinal(B[AAt + 1]) shl 8) or (Cardinal(B[AAt + 2]) shl 16) or (Cardinal(B[AAt + 3]) shl 24);
end;

function ApeInfoOf(const AData: TBytes): TApeInfo;
var
  S: TBytesStream;
begin
  S := TBytesStream.Create(Copy(AData));
  try
    ApeReadInfo(S, Result);
  finally
    S.Free;
  end;
end;

// Sets the title and saves beside the file; False when nothing was written
function ApeRetitle(const AFile: string): Boolean;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile);
  try
    Result := (R <> nil) and (not R.LoadFailed);
    if Result then
    begin
      R.Tags.SetFrameValue('TITLE', 'Another title', TVorbisFrame);
      Result := R.SaveToFile(MEM + 'saved.ape');
    end;
  finally
    R.Free;
  end;
end;

function ApeField(const AFile, AField: string; ATextOnly: Boolean = False): string;
var
  R: TTagReader;
begin
  R := GetFileTagsObject(AFile, ATextOnly);
  try
    Result := R.Tags.GetFrameValue(AField);
  finally
    R.Free;
  end;
end;

{ A head that counts more frames than the file has room for is refused before
  the table of their places is read or anything is set aside for it }
procedure TTestDamagedFiles.AnApeHeadIsNotBelievedBeforeItIsChecked;
const
  TABLE = 2400000;
var
  G, B: TBytes;
  S: TCountingStream;
  Info: TApeInfo;
  HeadAt: Integer;
  Refused: Boolean;
begin
  G := FromString(DecodeStringBase64(APE_QUIET21_1000_B64));
  HeadAt := Get32(G, 8);
  B := nil;
  SetLength(B, HeadAt + 24 + TABLE + 100);
  Move(G[0], B[0], HeadAt + 24);
  Put32(B, 16, TABLE);              // the bytes of the table
  Put32(B, 20, 0);                  // nothing between the table and the frames
  Put32(B, 24, 100);                // the bytes of the frames
  Put32(B, 28, 0);
  Put32(B, 32, 0);
  Put32(B, HeadAt + 12, TABLE div 4);   // the frames: one for every place of the table
  S := TCountingStream.Create(B);
  try
    Refused := False;
    try
      ApeReadInfo(S, Info);
    except
      on E: EApeInvalid do Refused := True;
    end;
    AssertTrue('Refused as a damaged file', Refused);
    AssertTrue(Format('The table was not read (%d bytes were)', [S.BytesRead]), S.BytesRead < TABLE div 2);
  finally
    S.Free;
  end;
end;

{ A file that ends before its last frames (a download that broke off) plays
  the frames it has; the one that was cut is silence. A place past the end
  in a file of its full length is damage and is refused. }
procedure TTestDamagedFiles.AnApeFileCutShortPlaysWhatItHas;
var
  G, B, D: TBytes;
  Info: TApeInfo;
  Damaged, Per, At: Integer;
  T: TTagReader;
  R: TApeReader;
  Refused: Boolean;
begin
  G := FromString(DecodeStringBase64(APE_QUIET21_1000_B64));
  Info := ApeInfoOf(G);
  AssertEquals(Int64(21), Info.Frames);
  Per := Integer(Info.BlocksPerFrame) * 2;

  { inside the eleventh frame }
  B := Copy(G, 0, Integer(Info.Seek[10]) + 1);
  PutMemFile(MEM + 'cut.ape', B);
  D := ApeDecoded(MEM + 'cut.ape', Damaged);
  AssertEquals('Ten frames and the cut one', 11 * Per, Length(D));
  AssertEquals('The cut frame is counted', 1, Damaged);
  T := GetFileTagsObject(MEM + 'cut.ape');
  try
    AssertFalse('Its properties are read', T.LoadFailed);
  finally
    T.Free;
  end;

  { right in front of the eleventh frame }
  B := Copy(G, 0, Integer(Info.Seek[10]));
  PutMemFile(MEM + 'cut.ape', B);
  D := ApeDecoded(MEM + 'cut.ape', Damaged);
  AssertEquals('Ten whole frames', 10 * Per, Length(D));
  AssertEquals(0, Damaged);

  { the whole file with a place that lies past its end }
  B := Copy(G);
  At := Integer(Get32(G, 8) + Get32(G, 12)) + 5 * 4;
  Put32(B, At, $7FFFFFF0);
  PutMemFile(MEM + 'bad.ape', B);
  Refused := False;
  try
    R := TApeReader.Create(MEM + 'bad.ape');
    R.Free;
  except
    on E: Exception do Refused := True;
  end;
  AssertTrue('A damaged table in a whole file is refused', Refused);
end;

// AFrom .. ATo: the frames whose checksum is changed. A frame is read as
// 32-bit words, highest byte first, counted from the first frame: the lowest
// byte of its checksum is the fourth byte it is read from.
function ApeWithDamagedFrames(const AGood: TBytes; AFrom, ATo: Integer): TBytes;
var
  Info: TApeInfo;
  I, Rem, J: Integer;
  Word0: Int64;
begin
  Info := ApeInfoOf(AGood);
  Result := Copy(AGood);
  for I := AFrom to ATo do
  begin
    Rem := Integer((Info.Seek[I] - Info.Seek[0]) and 3);
    Word0 := Info.Seek[I] - Rem;
    J := Rem + 3;
    Result[Word0 + (J div 4) * 4 + (3 - J mod 4)] := Result[Word0 + (J div 4) * 4 + (3 - J mod 4)] xor $01;
  end;
end;

{ Damaged frames passed before a seek do not count towards the limit of
  damaged frames in a row after it }
procedure TTestDamagedFiles.ASeekForgetsTheDamagedApeFramesBeforeIt;
var
  G, Buf: TBytes;
  R: TApeReader;
  Per, Want, N, Total: Integer;
begin
  G := FromString(DecodeStringBase64(APE_QUIET21_1000_B64));
  PutMemFile(MEM + 'bad.ape', ApeWithDamagedFrames(G, 2, 11));
  R := TApeReader.Create(MEM + 'bad.ape');
  try
    Per := Integer(R.Info.BlocksPerFrame) * 2;
    Buf := nil;
    SetLength(Buf, Per);
    { the first twelve frames: ten of them damaged, in a row }
    Total := 0;
    while Total < 12 * Per do
    begin
      N := R.ReadData(@Buf[0], Per);
      AssertTrue(N > 0);
      Inc(Total, N);
    end;
    AssertEquals(10, R.DamagedFrames);
    { back in front of them, and on to the end of the file }
    R.Seek(2 * R.Info.BlocksPerFrame / R.Info.TotalBlocks);
    Want := APE_QUIET21_1000_BYTES - 2 * Per;
    Total := 0;
    repeat
      N := R.ReadData(@Buf[0], Per);
      Inc(Total, N);
    until N = 0;
    AssertEquals('From the target to the end of the file', Want, Total);
  finally
    R.Free;
  end;
end;

{ More damaged frames in a row than are given as silence: the track ends
  there, and stays ended however often it is read again }
procedure TTestDamagedFiles.AfterTooManyDamagedApeFramesTheTrackStaysEnded;
var
  G, Buf: TBytes;
  R: TApeReader;
  Per, N, Total, I: Integer;
begin
  G := FromString(DecodeStringBase64(APE_QUIET21_1000_B64));
  PutMemFile(MEM + 'bad.ape', ApeWithDamagedFrames(G, 1, 18));
  R := TApeReader.Create(MEM + 'bad.ape');
  try
    Per := Integer(R.Info.BlocksPerFrame) * 2;
    Buf := nil;
    SetLength(Buf, Per);
    Total := 0;
    repeat
      N := R.ReadData(@Buf[0], Per);
      Inc(Total, N);
    until N = 0;
    AssertEquals('The good frame and sixteen of silence', 17 * Per, Total);
    for I := 1 to 4 do
      AssertEquals('Nothing more after the end', 0, R.ReadData(@Buf[0], Per));
  finally
    R.Free;
  end;
end;

{ A tag above the limit is not read, shown or saved; a reader that wants the
  text alone passes over a text of a megabyte and more }
procedure TTestDamagedFiles.AnApeTagOverTheLimitIsNotReadOrSaved;
var
  Plain, S: AnsiString;
  Old: Int64;
begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  S := Plain + ApeTagBytes(ApeItem('Comment', 0, StringOfChar('x', 3000)) + ApeItem('Title', 0, 'A title'), 2);
  PutMemFile(MEM + 'tag.ape', Bytes(S));
  AssertEquals('Within the limit it is read', 'A title', ApeField(MEM + 'tag.ape', 'TITLE'));
  Old := ApeTagMaxBytes;
  ApeTagMaxBytes := 2000;
  try
    AssertEquals('Above it nothing is shown', '', ApeField(MEM + 'tag.ape', 'TITLE'));
    AssertFalse('... and nothing is written', ApeRetitle(MEM + 'tag.ape'));
  finally
    ApeTagMaxBytes := Old;
  end;

  S := Plain + ApeTagBytes(ApeItem('Lyrics', 0, StringOfChar('y', 1100000)) + ApeItem('Title', 0, 'A title'), 2);
  PutMemFile(MEM + 'tag.ape', Bytes(S));
  AssertEquals(1100000, Length(ApeField(MEM + 'tag.ape', 'LYRICS')));
  AssertEquals('The text alone: the long one is passed over', '', ApeField(MEM + 'tag.ape', 'LYRICS', True));
  AssertEquals('... the others are read', 'A title', ApeField(MEM + 'tag.ape', 'TITLE', True));
end;

{ A foot that says its tag begins inside the sound: the bytes there would be
  kept as items and moved by a save, so nothing is shown and nothing saved }
procedure TTestDamagedFiles.AnApeTagThatReachesIntoTheSoundIsNotSaved;
var
  Plain: AnsiString;
  B, Foot: TBytes;
  Info: TApeInfo;
  P, Len: Integer;
begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  B := Bytes(Plain);
  Info := ApeInfoOf(B);
  Len := Length(B);
  AssertEquals('The sound goes to the end of the file', Int64(Len), Info.DataEnd);
  { 100 bytes before the end of the sound: what reads as one item of other
    data that fills the rest }
  P := Len - 100;
  Put32(B, P, Len - P - 8 - 3);
  Put32(B, P + 4, 2);
  B[P + 8] := Ord('X'); B[P + 9] := Ord('x'); B[P + 10] := 0;
  Foot := Bytes('APETAGEX' + StringOfChar(#0, 24));
  Put32(Foot, 8, 2000);
  Put32(Foot, 12, Len - P + 32);
  Put32(Foot, 16, 1);
  SetLength(B, Len + 32);
  Move(Foot[0], B[Len], 32);
  PutMemFile(MEM + 'tag.ape', B);
  AssertFalse('Not written', ApeRetitle(MEM + 'tag.ape'));
  AssertTrue('The file as it was', SameData(B, GetMemFile(MEM + 'tag.ape')));
end;

{ The letters TAG 128 bytes before the end of a file whose sound goes to its
  end are sound: the new tag follows the whole file. Where the file does not
  say how long its sound is, an ID3v1 tag alone is shown but nothing is saved. }
procedure TTestDamagedFiles.BytesLikeAnId3v1TagInsideApeSoundAreSound;
var
  Plain, V1: AnsiString;
  B, Saved: TBytes;
  Len: Integer;
begin
  Plain := DecodeStringBase64(APE_D16_2000_B64);
  B := Bytes(Plain);
  Len := Length(B);
  AssertEquals(Int64(Len), ApeInfoOf(B).DataEnd);
  B[Len - 128] := Ord('T'); B[Len - 127] := Ord('A'); B[Len - 126] := Ord('G');
  PutMemFile(MEM + 'tag.ape', B);
  AssertEquals('No title out of the sound', '', ApeField(MEM + 'tag.ape', 'TITLE'));
  AssertTrue('Written', ApeRetitle(MEM + 'tag.ape'));
  Saved := GetMemFile(MEM + 'saved.ape');
  AssertTrue('Longer by the tag', Length(Saved) > Len);
  AssertTrue('The whole file in front of the new tag', CompareMem(@Saved[0], @B[0], Len));
  AssertEquals('Another title', ApeField(MEM + 'saved.ape', 'TITLE'));

  { a head that does not count its frames' bytes, and an ID3v1 tag alone }
  V1 := 'TAG' + 'Old title' + StringOfChar(#0, 116);
  B := Bytes(Plain + V1);
  Put32(B, 24, 0);
  Put32(B, 28, 0);
  PutMemFile(MEM + 'tag.ape', B);
  AssertEquals('Shown', 'Old title', ApeField(MEM + 'tag.ape', 'TITLE'));
  AssertFalse('Not written: where the sound ends is not known', ApeRetitle(MEM + 'tag.ape'));
  { the same file with an APE tag in front of the ID3v1 tag: the foot marks the place }
  B := Bytes(Plain + ApeTagBytes(ApeItem('Title', 0, 'A title'), 1) + V1);
  Put32(B, 24, 0);
  Put32(B, 28, 0);
  PutMemFile(MEM + 'tag.ape', B);
  AssertTrue('Written', ApeRetitle(MEM + 'tag.ape'));
end;

initialization
  RegisterTest(TTestDamagedFiles);

end.
