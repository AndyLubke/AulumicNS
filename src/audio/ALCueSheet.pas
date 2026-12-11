unit ALCueSheet;

{ ==============================================================================
  AulumicNS - ALCueSheet
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Cue sheets: the text file beside a music file that holds a whole album and
  says where each track begins.

  Every music file appears once, as itself or as the tracks of its cue sheet.
  Which of the two it is, is decided here alone (TCueFolder.SheetFor):

    - A sheet splits a music file when it names that file and lists two or
      more tracks in it. A sheet that names one file per track splits
      nothing: those files are tracks already.
    - The sheet names the file by its name, or - when no file of that name is
      there - by the same name with another extension (an album that was
      converted after the sheet was written).
    - Of several sheets for one file, the one named like the file counts
      ("Album.cue", then "Album.flac.cue"), else the first by name.
    - A sheet whose music file is not there splits nothing.
    - A FLAC or Monkey's Audio file may carry its sheet itself, as the text
      of its CUESHEET tag. That sheet counts when no cue file beside the
      music file splits it, and when it describes one file with two or more
      tracks.

  A track begins at its index 01; the pause in front of it (index 00) belongs
  to the track before, as on a CD player. Times are in CD frames, 75 to the
  second. A sheet that is neither UTF-8 nor UTF-16 is read in the code page it
  was written in, as far as that can be told (ALCueCodePage): the one in which
  its FILE line names a file of the folder, else the one its text fits, else
  the code page of Windows. CueCodePage sets one for all such sheets.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

const
  CUE_FRAMES_PER_SECOND = 75;

type
  // The text of the cue sheet a music file carries in its tags ('': none)
  TCueEmbeddedText = function(const AMusicFile: string): string;

var
  // Off: no sheet splits anything; every music file is itself
  CueFilesEnabled: Boolean = True;
  // Set by the unit that reads tags; asked for a music file that no cue file
  // beside it splits
  CueEmbeddedTextOf: TCueEmbeddedText = nil;
  // A library scan looks once into the tags of the long FLAC files it
  // already knows, for a sheet inside them (a library made before sheets
  // in tags were read, or with cue files switched off); cleared by the scan
  // that reached every folder
  CueRecheckEmbedded: Boolean = False;
  // ... of this many minutes and more (a whole album in one file is long)
  CueRecheckMinutes: Integer = 10;
  // The code page of the sheets that are neither UTF-8 nor UTF-16; 0: found
  // out per sheet
  CueCodePage: Integer = 0;
  // A library scan reads the tracks of such sheets once more, although
  // nothing changed on disk (their code page is found out another way, or
  // was set); cleared by the scan that reached every folder
  CueRecheckCodePages: Boolean = False;

type
  TCueTrack = record
    Number: Integer;         // as the sheet numbers it
    Title, Performer, Composer: string;
    // its REM REPLAYGAIN_TRACK_... lines, as "NAME: value" lines
    ReplayGain: string;
    StartFrames: Int64;      // from the start of its file
    EndFrames: Int64;        // -1: the end of the file
  end;

  // One music file of a sheet and the tracks in it
  TCueFile = record
    Name: string;
    Tracks: array of TCueTrack;
  end;

  TCueSheet = record
    Title, Performer, Composer, Genre, Date: string;
    DiscNumber: Integer;     // 0: not said
    // its REM REPLAYGAIN_ALBUM_... lines, as "NAME: value" lines
    ReplayGain: string;
    Files: array of TCueFile;
    // the code page a sheet from a file was read in; 0: it was UTF-8 or
    // UTF-16, or it is a sheet from a tag
    CodePage: Integer;
  end;

  { The cue sheets of one folder, read once }
  TCueFolder = class
  private
    FDir: string;
    FNames: TStringList;
    FSheets: array of TCueSheet;
    FTimes: array of Int64;
    function Names(const ASheet: TCueSheet; const AMusicFile: string): Integer;
  public
    // The folder with no sheet read (the start of Create and of Clone)
    constructor CreateEmpty(const ADir: string);
    constructor Create(const ADir: string);
    destructor Destroy; override;
    // The same sheets as an object of its own, without reading the disk
    function Clone: TCueFolder;
    function Count: Integer;
    // The sheet that splits AMusicFile (a file of this folder) and which of
    // its files that is; ACueTime: the file time of the sheet
    function SheetFor(const AMusicFile: string; out ASheet: TCueSheet; out AFileIndex: Integer;
      out ACueTime: Int64): Boolean;
  end;

// The text of a cue file: UTF-8 (with or without its mark), UTF-16, else a
// code page (CueCodePage, or the one found for this sheet). AFolder: where
// the sheet lies, for the test whether its FILE line names a file there ('':
// not asked). ACodePage: that code page, 0 for UTF-8 and UTF-16.
function DecodeCueBytes(const AData: TBytes): string; overload;
function DecodeCueBytes(const AData: TBytes; const AFolder: string; out ACodePage: Integer): string; overload;
// The sheets read in another code page than the system's since the last call,
// each once while the program runs, as "file<tab>code page" lines (for the
// log); CueNotesWaiting says without a lock whether there are any
function CueTakeCodePageNotes(AList: TStrings): Integer;
var
  CueNotesWaiting: Integer = 0;
function ParseCueText(const AText: string): TCueSheet;
function LoadCueFile(const AFileName: string; out ASheet: TCueSheet): Boolean;

// How many files of the sheet hold two or more tracks
function CueImageCount(const ASheet: TCueSheet): Integer;
// The place of AFileIndex among them (1 ..)
function CueImageOrdinal(const ASheet: TCueSheet; AFileIndex: Integer): Integer;

// The sheet a music file carries itself (AText: the text of its CUESHEET
// tag): usable when exactly one of its files holds two or more tracks, which
// then stands for the music file whatever name the sheet gives it
function EmbeddedCueSheet(const AText: string; out ASheet: TCueSheet; out AFileIndex: Integer): Boolean;
// True for the kinds of music file whose tags may hold such a sheet (FLAC,
// Monkey's Audio), by the file's name
function CueSheetInTags(const AMusicFile: string): Boolean;

// The sheet of one music file, and of one cue track (a path made by
// AuAudioTypes.CueTrackPath). The sheets of the few folders asked for last
// are kept for a moment, so the tracks of an album read them once. Any thread.
// AEmbedded: the text of the file's own sheet when the caller has read its
// tags already ('': asked for through CueEmbeddedTextOf when needed).
function CueSheetOf(const AMusicFile: string; out ASheet: TCueSheet; out AFileIndex: Integer;
  const AEmbedded: string = ''): Boolean;
function CueTrackOf(const ATrackPath: string; out ASheet: TCueSheet;
  out AFileIndex, ATrackIndex: Integer; const AEmbedded: string = ''): Boolean;
procedure ForgetCueSheets;
// Adds the paths of the tracks a cue sheet makes of AMusicFile, in the
// sheet's order, and returns their number (0: no sheet splits the file)
function CueTrackPathsOf(const AMusicFile: string; APaths: TStrings): Integer;
// Adds the music files the cue file ACueFile names and that lie in its
// folder, in the sheet's order, and returns their number. A file the sheet
// names with another extension than it has counts too. Nothing when cue
// files are switched off.
function CueMusicFilesOf(const ACueFile: string; AFiles: TStrings): Integer;

implementation

uses
  Windows, AuAudioTypes, uAudioUtils, ALCueCodePage;

const
  MAX_CUE_BYTES    = 4 * 1024 * 1024;
  CACHE_KEEP_MS    = 3000;
  CACHE_FOLDERS    = 4;

var
  CacheLock: TRTLCriticalSection;
  // the folders asked for last, each with the time it was read
  CacheFolders: array[0..CACHE_FOLDERS - 1] of record
    Folder: TCueFolder;
    Tick: QWord;
  end;
  // the sheet inside the file asked for last
  CacheEmbFile: string = '';
  CacheEmbText: string = '';
  CacheEmbTick: QWord = 0;
  // the sheets a note was made for, and the notes not yet taken
  NoteLock: TRTLCriticalSection;
  NotedFiles: TStringList = nil;
  WaitingNotes: TStringList = nil;

type
  { Does a sheet, read in one code page, name a music file of its folder?
    Only names with letters beyond ASCII count: the others read the same in
    every code page. }
  TCueNameProbe = class
  private
    FDir: string;
    FBases: TStringList;   // the music files of the folder without their extension
    procedure NeedBases;
  public
    constructor Create(const ADir: string);
    destructor Destroy; override;
    function Fits(const AText: string): Boolean;
  end;

constructor TCueNameProbe.Create(const ADir: string);
begin
  inherited Create;
  FDir := IncludeTrailingPathDelimiter(ADir);
end;

destructor TCueNameProbe.Destroy;
begin
  FBases.Free;
  inherited Destroy;
end;

procedure TCueNameProbe.NeedBases;
var
  SR: TSearchRec;
begin
  if FBases <> nil then
    Exit;
  FBases := TStringList.Create;
  if FindFirst(LongPath(FDir + '*'), faAnyFile and not faDirectory, SR) = 0 then
  begin
    try
      repeat
        if IsValidMusicFile(SR.Name) then
          FBases.Add(ChangeFileExt(SR.Name, ''));
      until FindNext(SR) <> 0;
    finally
      SysUtils.FindClose(SR);
    end;
  end;
end;

function TCueNameProbe.Fits(const AText: string): Boolean;
var
  Sheet: TCueSheet;
  I, K: Integer;
  Named: string;
  Beyond: Boolean;
begin
  Result := False;
  Sheet := ParseCueText(AText);
  for I := 0 to High(Sheet.Files) do
  begin
    Named := ChangeFileExt(ExtractFileName(StringReplace(Sheet.Files[I].Name, '/', '\', [rfReplaceAll])), '');
    Beyond := False;
    for K := 1 to Length(Named) do
      if Ord(Named[K]) >= 128 then
        Beyond := True;
    if not Beyond then
      Continue;
    NeedBases;
    for K := 0 to FBases.Count - 1 do
      if SameText(FBases[K], Named) then
        Exit(True);
  end;
end;

procedure NoteCodePage(const AFile: string; ACodePage: Integer);
var
  Idx: Integer;
begin
  EnterCriticalSection(NoteLock);
  try
    if NotedFiles = nil then
    begin
      NotedFiles := TStringList.Create;
      NotedFiles.Sorted := True;
      NotedFiles.CaseSensitive := False;
      WaitingNotes := TStringList.Create;
    end;
    // again when the same sheet is read in another code page (the setting)
    if NotedFiles.Find(AFile + #9 + IntToStr(ACodePage), Idx) then
      Exit;
    NotedFiles.Add(AFile + #9 + IntToStr(ACodePage));
    WaitingNotes.Add(AFile + #9 + IntToStr(ACodePage));
    InterlockedExchange(CueNotesWaiting, WaitingNotes.Count);
  finally
    LeaveCriticalSection(NoteLock);
  end;
end;

function CueTakeCodePageNotes(AList: TStrings): Integer;
begin
  Result := 0;
  EnterCriticalSection(NoteLock);
  try
    if WaitingNotes <> nil then
    begin
      Result := WaitingNotes.Count;
      AList.AddStrings(WaitingNotes);
      WaitingNotes.Clear;
    end;
    InterlockedExchange(CueNotesWaiting, 0);
  finally
    LeaveCriticalSection(NoteLock);
  end;
end;

function DecodeCueBytes(const AData: TBytes): string;
var
  Page: Integer;
begin
  Result := DecodeCueBytes(AData, '', Page);
end;

function DecodeCueBytes(const AData: TBytes; const AFolder: string; out ACodePage: Integer): string;
var
  W: UnicodeString;
  N, I: Integer;
  IsUtf8: Boolean;
  Tail: Integer;
  Probe: TCueNameProbe;
begin
  Result := '';
  ACodePage := 0;
  N := Length(AData);
  if N = 0 then
    Exit;
  if (N >= 3) and (AData[0] = $EF) and (AData[1] = $BB) and (AData[2] = $BF) then
  begin
    if N > 3 then
      SetString(Result, PAnsiChar(@AData[3]), N - 3);
    Exit;
  end;
  if (N >= 2) and (AData[0] = $FF) and (AData[1] = $FE) then
  begin
    W := '';
    SetLength(W, (N - 2) div 2);
    if Length(W) > 0 then
      Move(AData[2], W[1], Length(W) * 2);
    Exit(UTF8Encode(W));
  end;
  { UTF-16 with the high byte first }
  if (N >= 2) and (AData[0] = $FE) and (AData[1] = $FF) then
  begin
    W := '';
    SetLength(W, (N - 2) div 2);
    for I := 1 to Length(W) do
      W[I] := WideChar((Word(AData[2 * I]) shl 8) or AData[2 * I + 1]);
    Exit(UTF8Encode(W));
  end;

  // valid UTF-8: every byte from $80 on is part of a well-formed sequence
  IsUtf8 := True;
  I := 0;
  while I < N do
  begin
    if AData[I] < $80 then
      Tail := 0
    else if (AData[I] and $E0) = $C0 then
      Tail := 1
    else if (AData[I] and $F0) = $E0 then
      Tail := 2
    else if (AData[I] and $F8) = $F0 then
      Tail := 3
    else
    begin
      IsUtf8 := False;
      Break;
    end;
    Inc(I);
    while Tail > 0 do
    begin
      if (I >= N) or ((AData[I] and $C0) <> $80) then
      begin
        IsUtf8 := False;
        Break;
      end;
      Inc(I);
      Dec(Tail);
    end;
    if not IsUtf8 then
      Break;
  end;
  if IsUtf8 then
  begin
    SetString(Result, PAnsiChar(@AData[0]), N);
    Exit;
  end;

  // a code page: the one that is set, else the one this sheet is written in
  if (CueCodePage > 0) and IsValidCodePage(CueCodePage) then
    ACodePage := CueCodePage
  else if AFolder <> '' then
  begin
    Probe := TCueNameProbe.Create(AFolder);
    try
      ACodePage := GuessTextCodePage(AData, GetACP, @Probe.Fits);
    finally
      Probe.Free;
    end;
  end
  else
    ACodePage := GuessTextCodePage(AData, GetACP, nil);
  DecodeInCodePage(AData, ACodePage, Result);
end;

// "text" without its quotes; an unquoted value as it stands
function Unquoted(const S: string): string;
var
  A, B: Integer;
begin
  Result := Trim(S);
  A := Pos('"', Result);
  if A = 0 then
    Exit;
  B := Length(Result);
  while (B > A) and (Result[B] <> '"') do
    Dec(B);
  if B > A then
    Result := Copy(Result, A + 1, B - A - 1)
  else
    Result := Copy(Result, A + 1, MaxInt);
end;

// The file name of a FILE line: between its quotes, else all but the last
// word (the kind of file)
function FileNameOf(const S: string): string;
var
  T: string;
  P: Integer;
begin
  T := Trim(S);
  if Pos('"', T) > 0 then
    Exit(Unquoted(T));
  P := Length(T);
  while (P > 0) and (T[P] <> ' ') do
    Dec(P);
  if P > 0 then
    Result := Trim(Copy(T, 1, P - 1))
  else
    Result := T;
end;

// "mm:ss:ff" in CD frames; -1 when it is no time
function FramesOf(const S: string): Int64;
var
  Parts: TStringArray;
  M, Sec, F: Integer;
begin
  Result := -1;
  Parts := Trim(S).Split([':']);
  if Length(Parts) <> 3 then
    Exit;
  M   := StrToIntDef(Parts[0], -1);
  Sec := StrToIntDef(Parts[1], -1);
  F   := StrToIntDef(Parts[2], -1);
  if (M < 0) or (Sec < 0) or (Sec > 59) or (F < 0) or (F >= CUE_FRAMES_PER_SECOND) then
    Exit;
  Result := (Int64(M) * 60 + Sec) * CUE_FRAMES_PER_SECOND + F;
end;

function ParseCueText(const AText: string): TCueSheet;
var
  Lines: TStringList;
  I, P, FileIdx, TrackIdx, Nr, T, Kept: Integer;
  L, Cmd, Rest, Sub, Tmp: string;
  Pregap, Frames: Int64;
  Ok: Boolean;

  // S must not be the variable handed in as ARest: an out parameter is
  // cleared before the routine reads anything
  procedure SplitWord(const S: string; out AWord, ARest: string);
  var
    K: Integer;
  begin
    K := 1;
    while (K <= Length(S)) and not (S[K] in [' ', #9]) do
      Inc(K);
    AWord := UpperCase(Copy(S, 1, K - 1));
    ARest := Trim(Copy(S, K, MaxInt));
  end;

begin
  Result := Default(TCueSheet);
  FileIdx  := -1;
  TrackIdx := -1;
  Pregap   := -1;
  Lines := TStringList.Create;
  try
    Lines.Text := AText;
    for I := 0 to Lines.Count - 1 do
    begin
      L := Trim(Lines[I]);
      if L = '' then
        Continue;
      SplitWord(L, Cmd, Rest);
      if Cmd = 'REM' then
      begin
        Tmp := Rest; SplitWord(Tmp, Sub, Rest);
        // ReplayGain values, as a ripping program writes them: the album's
        // in front of the tracks, a track's inside it
        if Copy(Sub, 1, 11) = 'REPLAYGAIN_' then
        begin
          if TrackIdx >= 0 then
            Result.Files[FileIdx].Tracks[TrackIdx].ReplayGain :=
              Result.Files[FileIdx].Tracks[TrackIdx].ReplayGain + Sub + ': ' + Unquoted(Rest) + #13#10
          else
            Result.ReplayGain := Result.ReplayGain + Sub + ': ' + Unquoted(Rest) + #13#10;
        end
        else if TrackIdx >= 0 then
        begin
          if Sub = 'COMPOSER' then
            Result.Files[FileIdx].Tracks[TrackIdx].Composer := Unquoted(Rest);
        end
        else if Sub = 'GENRE' then
          Result.Genre := Unquoted(Rest)
        else if Sub = 'DATE' then
          Result.Date := Unquoted(Rest)
        else if Sub = 'COMPOSER' then
          Result.Composer := Unquoted(Rest)
        else if (Sub = 'DISCNUMBER') or (Sub = 'DISC') then
          Result.DiscNumber := StrToIntDef(Unquoted(Rest), 0);
      end
      else if Cmd = 'FILE' then
      begin
        SetLength(Result.Files, Length(Result.Files) + 1);
        FileIdx := High(Result.Files);
        Result.Files[FileIdx].Name := FileNameOf(Rest);
        Result.Files[FileIdx].Tracks := nil;
        // a track does not reach over into the next file
        TrackIdx := -1;
      end
      else if Cmd = 'TRACK' then
      begin
        TrackIdx := -1;
        Pregap   := -1;
        if FileIdx < 0 then
          Continue;
        Tmp := Rest; SplitWord(Tmp, Sub, Rest);
        Nr := StrToIntDef(Sub, 0);
        // only sound; a data track is passed over. A CD has the tracks 1 to
        // 99, and the path of a cue track holds no larger number.
        if (Nr <= 0) or (Nr > 99) or (UpperCase(Trim(Rest)) <> 'AUDIO') then
          Continue;
        SetLength(Result.Files[FileIdx].Tracks, Length(Result.Files[FileIdx].Tracks) + 1);
        TrackIdx := High(Result.Files[FileIdx].Tracks);
        Result.Files[FileIdx].Tracks[TrackIdx] := Default(TCueTrack);
        Result.Files[FileIdx].Tracks[TrackIdx].Number := Nr;
        Result.Files[FileIdx].Tracks[TrackIdx].StartFrames := -1;
        Result.Files[FileIdx].Tracks[TrackIdx].EndFrames := -1;
      end
      else if Cmd = 'INDEX' then
      begin
        if TrackIdx < 0 then
          Continue;
        Tmp := Rest; SplitWord(Tmp, Sub, Rest);
        Frames := FramesOf(Rest);
        if Frames < 0 then
          Continue;
        P := StrToIntDef(Sub, -1);
        if P = 1 then
          Result.Files[FileIdx].Tracks[TrackIdx].StartFrames := Frames
        else if P = 0 then
          Pregap := Frames;
      end
      else if (Cmd = 'TITLE') or (Cmd = 'PERFORMER') or (Cmd = 'SONGWRITER') then
      begin
        if TrackIdx >= 0 then
        begin
          if Cmd = 'TITLE' then
            Result.Files[FileIdx].Tracks[TrackIdx].Title := Unquoted(Rest)
          else if Cmd = 'PERFORMER' then
            Result.Files[FileIdx].Tracks[TrackIdx].Performer := Unquoted(Rest)
          else if Result.Files[FileIdx].Tracks[TrackIdx].Composer = '' then
            Result.Files[FileIdx].Tracks[TrackIdx].Composer := Unquoted(Rest);
        end
        // in front of the first track: the album's
        else if (FileIdx < 0) or (Length(Result.Files[FileIdx].Tracks) = 0) then
        begin
          if Cmd = 'TITLE' then
          begin
            if Result.Title = '' then Result.Title := Unquoted(Rest);
          end
          else if Cmd = 'PERFORMER' then
          begin
            if Result.Performer = '' then Result.Performer := Unquoted(Rest);
          end
          else if Result.Composer = '' then
            Result.Composer := Unquoted(Rest);
        end;
      end;
      // a track with a pause in front of it but no index 01 begins at the pause
      if (TrackIdx >= 0) and (Pregap >= 0) and (Cmd <> 'INDEX') and
         (Result.Files[FileIdx].Tracks[TrackIdx].StartFrames < 0) then
        Result.Files[FileIdx].Tracks[TrackIdx].StartFrames := Pregap;
    end;
    if (TrackIdx >= 0) and (Pregap >= 0) and (Result.Files[FileIdx].Tracks[TrackIdx].StartFrames < 0) then
      Result.Files[FileIdx].Tracks[TrackIdx].StartFrames := Pregap;
  finally
    Lines.Free;
  end;

  // Per file: only tracks with a start, in rising order; each ends where the
  // next one begins. A file whose tracks are out of order has none.
  for I := 0 to High(Result.Files) do
  begin
    Kept := 0;
    for T := 0 to High(Result.Files[I].Tracks) do
      if Result.Files[I].Tracks[T].StartFrames >= 0 then
      begin
        Result.Files[I].Tracks[Kept] := Result.Files[I].Tracks[T];
        Inc(Kept);
      end;
    SetLength(Result.Files[I].Tracks, Kept);
    Ok := True;
    for T := 1 to Kept - 1 do
    begin
      if Result.Files[I].Tracks[T].StartFrames <= Result.Files[I].Tracks[T - 1].StartFrames then
        Ok := False;
      // a number that comes twice would be one track twice in the library
      for P := 0 to T - 1 do
        if Result.Files[I].Tracks[P].Number = Result.Files[I].Tracks[T].Number then
          Ok := False;
    end;
    if not Ok then
    begin
      Result.Files[I].Tracks := nil;
      Continue;
    end;
    for T := 0 to Kept - 2 do
      Result.Files[I].Tracks[T].EndFrames := Result.Files[I].Tracks[T + 1].StartFrames;
  end;
end;

function LoadCueFile(const AFileName: string; out ASheet: TCueSheet): Boolean;
var
  S: TStream;
  Data: TBytes;
  Page: Integer;
begin
  Result := False;
  ASheet := Default(TCueSheet);
  Data := nil;
  try
    S := AuOpenFile(AFileName, fmOpenRead or fmShareDenyNone);
    try
      if (S.Size <= 0) or (S.Size > MAX_CUE_BYTES) then
        Exit;
      SetLength(Data, S.Size);
      S.ReadBuffer(Data[0], Length(Data));
    finally
      S.Free;
    end;
    ASheet := ParseCueText(DecodeCueBytes(Data, ExtractFilePath(AFileName), Page));
    ASheet.CodePage := Page;
    Result := Length(ASheet.Files) > 0;
    if Result and (Page > 0) and (Page <> Integer(GetACP)) then
      NoteCodePage(AFileName, Page);
  except
    ASheet := Default(TCueSheet);
    Result := False;
  end;
end;

function CueImageCount(const ASheet: TCueSheet): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(ASheet.Files) do
    if Length(ASheet.Files[I].Tracks) >= 2 then
      Inc(Result);
end;

function CueImageOrdinal(const ASheet: TCueSheet; AFileIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to AFileIndex do
    if (I <= High(ASheet.Files)) and (Length(ASheet.Files[I].Tracks) >= 2) then
      Inc(Result);
end;

{ TCueFolder }

constructor TCueFolder.CreateEmpty(const ADir: string);
begin
  inherited Create;
  FDir := IncludeTrailingPathDelimiter(ADir);
  FNames := TStringList.Create;
end;

constructor TCueFolder.Create(const ADir: string);
var
  SR: TSearchRec;
  I: Integer;
  Times: TStringList;
begin
  CreateEmpty(ADir);
  Times := TStringList.Create;
  try
    if FindFirst(LongPath(FDir + '*.cue'), faAnyFile and not faDirectory, SR) = 0 then
    begin
      try
        repeat
          // the pattern also finds "x.cue2" through its short name
          if SameText(ExtractFileExt(SR.Name), '.cue') then
            Times.AddObject(SR.Name, TObject(PtrInt(SR.Time)));
        until FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
    Times.Sort;
    SetLength(FSheets, Times.Count);
    SetLength(FTimes, Times.Count);
    for I := 0 to Times.Count - 1 do
    begin
      FNames.Add(Times[I]);
      FTimes[I] := PtrInt(Times.Objects[I]);
      LoadCueFile(FDir + Times[I], FSheets[I]);
    end;
  finally
    Times.Free;
  end;
end;

destructor TCueFolder.Destroy;
begin
  FNames.Free;
  inherited Destroy;
end;

{ The sheets and times are never changed once the folder is read, so the
  copy shares them }
function TCueFolder.Clone: TCueFolder;
begin
  Result := TCueFolder.CreateEmpty(FDir);
  Result.FNames.Assign(FNames);
  Result.FSheets := FSheets;
  Result.FTimes := FTimes;
end;

function TCueFolder.Count: Integer;
begin
  Result := FNames.Count;
end;

// Which file of ASheet is AMusicFile (-1: none): by its name, or by the same
// name with another extension when the file the sheet names is not there
function TCueFolder.Names(const ASheet: TCueSheet; const AMusicFile: string): Integer;
var
  I: Integer;
  Named, Music: string;
begin
  Result := -1;
  Music := ExtractFileName(AMusicFile);
  for I := 0 to High(ASheet.Files) do
  begin
    if Length(ASheet.Files[I].Tracks) < 2 then
      Continue;
    Named := ExtractFileName(StringReplace(ASheet.Files[I].Name, '/', '\', [rfReplaceAll]));
    if SameText(Named, Music) then
      Exit(I);
    if SameText(ChangeFileExt(Named, ''), ChangeFileExt(Music, '')) and
       not AuFileExists(FDir + Named) then
      Exit(I);
  end;
end;

function TCueFolder.SheetFor(const AMusicFile: string; out ASheet: TCueSheet; out AFileIndex: Integer;
  out ACueTime: Int64): Boolean;
var
  Order: array of Integer;
  I, K, N: Integer;
  Music: string;

  procedure Put(AIndex: Integer);
  var
    J: Integer;
  begin
    if AIndex < 0 then
      Exit;
    for J := 0 to N - 1 do
      if Order[J] = AIndex then
        Exit;
    Order[N] := AIndex;
    Inc(N);
  end;

begin
  Result := False;
  ASheet := Default(TCueSheet);
  AFileIndex := -1;
  ACueTime := 0;
  if (FNames.Count = 0) or not CueFilesEnabled then
    Exit;
  // only PCM files are split
  if SameText(ExtractFileExt(AMusicFile), '.dsf') or SameText(ExtractFileExt(AMusicFile), '.dff') then
    Exit;
  Music := ExtractFileName(AMusicFile);
  // the sheet named like the file first, then the others by name
  Order := nil;
  SetLength(Order, FNames.Count);
  N := 0;
  for I := 0 to FNames.Count - 1 do
    if SameText(FNames[I], ChangeFileExt(Music, '.cue')) then
      Put(I);
  for I := 0 to FNames.Count - 1 do
    if SameText(FNames[I], Music + '.cue') then
      Put(I);
  for I := 0 to FNames.Count - 1 do
    Put(I);
  for K := 0 to N - 1 do
  begin
    I := Names(FSheets[Order[K]], AMusicFile);
    if I >= 0 then
    begin
      ASheet := FSheets[Order[K]];
      AFileIndex := I;
      ACueTime := FTimes[Order[K]];
      Exit(True);
    end;
  end;
end;

function EmbeddedCueSheet(const AText: string; out ASheet: TCueSheet; out AFileIndex: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  AFileIndex := -1;
  ASheet := Default(TCueSheet);
  if (AText = '') or (Length(AText) > MAX_CUE_BYTES) then
    Exit;
  ASheet := ParseCueText(AText);
  if CueImageCount(ASheet) <> 1 then
    Exit;
  for I := 0 to High(ASheet.Files) do
    if Length(ASheet.Files[I].Tracks) >= 2 then
      AFileIndex := I;
  Result := AFileIndex >= 0;
end;

function CueSheetInTags(const AMusicFile: string): Boolean;
var
  Ext: string;
begin
  Ext := LowerCase(ExtractFileExt(AMusicFile));
  Result := (Ext = '.flac') or (Ext = '.ape');
end;

function CueSheetOf(const AMusicFile: string; out ASheet: TCueSheet; out AFileIndex: Integer;
  const AEmbedded: string): Boolean;
var
  Dir, Text: string;
  T: Int64;
  Mine: TCueFolder;
  Known: Boolean;
  I, Slot: Integer;
  Tick: QWord;
begin
  ASheet := Default(TCueSheet);
  AFileIndex := -1;
  Result := False;
  if not CueFilesEnabled then
    Exit;
  { The disk is read outside the lock (a folder listed, its cue files and a
    FLAC file's tags read, the question whether a named file is there:
    seconds on a drive that spins up), so a question about another folder
    does not wait for it. The lock only guards the cache: under it a thread
    takes a copy of its folder, or puts one in, and works on its own copy
    afterwards. A few folders are kept, so threads at work in different
    folders do not put each other's out. }
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(AMusicFile));
  Mine := nil;
  EnterCriticalSection(CacheLock);
  try
    Tick := GetTickCount64;
    for I := 0 to High(CacheFolders) do
      if (CacheFolders[I].Folder <> nil) and SameText(CacheFolders[I].Folder.FDir, Dir) and
         (Tick - CacheFolders[I].Tick <= CACHE_KEEP_MS) then
      begin
        Mine := CacheFolders[I].Folder.Clone;
        Break;
      end;
  finally
    LeaveCriticalSection(CacheLock);
  end;
  if Mine = nil then
  begin
    Mine := TCueFolder.Create(Dir);
    EnterCriticalSection(CacheLock);
    try
      // the place of this folder, else an empty one, else the oldest
      Slot := -1;
      for I := 0 to High(CacheFolders) do
        if (CacheFolders[I].Folder <> nil) and SameText(CacheFolders[I].Folder.FDir, Dir) then
          Slot := I;
      if Slot < 0 then
        for I := High(CacheFolders) downto 0 do
          if CacheFolders[I].Folder = nil then
            Slot := I;
      if Slot < 0 then
      begin
        Slot := 0;
        for I := 1 to High(CacheFolders) do
          if CacheFolders[I].Tick < CacheFolders[Slot].Tick then
            Slot := I;
      end;
      FreeAndNil(CacheFolders[Slot].Folder);
      CacheFolders[Slot].Folder := Mine.Clone;
      CacheFolders[Slot].Tick := GetTickCount64;
    finally
      LeaveCriticalSection(CacheLock);
    end;
  end;
  try
    Result := Mine.SheetFor(AMusicFile, ASheet, AFileIndex, T);
  finally
    Mine.Free;
  end;
  if Result then
    Exit;
  // no cue file beside it: the sheet the music file carries itself
  if not CueSheetInTags(AMusicFile) then
    Exit;
  EnterCriticalSection(CacheLock);
  try
    Text := AEmbedded;
    Known := Text <> '';
    if (not Known) and SameText(CacheEmbFile, AMusicFile) and
       (GetTickCount64 - CacheEmbTick <= CACHE_KEEP_MS) then
    begin
      Text := CacheEmbText;
      Known := True;
    end;
  finally
    LeaveCriticalSection(CacheLock);
  end;
  if (not Known) and Assigned(CueEmbeddedTextOf) then
  begin
    Text := CueEmbeddedTextOf(AMusicFile);
    EnterCriticalSection(CacheLock);
    try
      CacheEmbFile := AMusicFile;
      CacheEmbText := Text;
      CacheEmbTick := GetTickCount64;
    finally
      LeaveCriticalSection(CacheLock);
    end;
  end;
  Result := EmbeddedCueSheet(Text, ASheet, AFileIndex);
end;

function CueTrackPathsOf(const AMusicFile: string; APaths: TStrings): Integer;
var
  Sheet: TCueSheet;
  FileIdx, T: Integer;
begin
  Result := 0;
  if IsCuePath(AMusicFile) or not CueSheetOf(AMusicFile, Sheet, FileIdx) then
    Exit;
  for T := 0 to High(Sheet.Files[FileIdx].Tracks) do
  begin
    APaths.Add(CueTrackPath(AMusicFile, Sheet.Files[FileIdx].Tracks[T].Number));
    Inc(Result);
  end;
end;

function CueMusicFilesOf(const ACueFile: string; AFiles: TStrings): Integer;
var
  Sheet: TCueSheet;
  Dir, Named, Found: string;
  I: Integer;
  SR: TSearchRec;
begin
  Result := 0;
  if not CueFilesEnabled or not LoadCueFile(ACueFile, Sheet) then
    Exit;
  Dir := IncludeTrailingPathDelimiter(ExtractFilePath(ACueFile));
  for I := 0 to High(Sheet.Files) do
  begin
    Named := ExtractFileName(StringReplace(Sheet.Files[I].Name, '/', '\', [rfReplaceAll]));
    if Named = '' then
      Continue;
    Found := '';
    if IsValidMusicFile(Named) and AuFileExists(Dir + Named) then
      Found := Dir + Named
    else if FindFirst(LongPath(Dir + ChangeFileExt(Named, '') + '.*'), faAnyFile and not faDirectory, SR) = 0 then
    begin
      try
        repeat
          // the first by name of the music files with that base name
          if IsValidMusicFile(SR.Name) and SameText(ChangeFileExt(SR.Name, ''), ChangeFileExt(Named, '')) and
             ((Found = '') or (CompareText(Dir + SR.Name, Found) < 0)) then
            Found := Dir + SR.Name;
        until FindNext(SR) <> 0;
      finally
        SysUtils.FindClose(SR);
      end;
    end;
    if (Found <> '') and (AFiles.IndexOf(Found) < 0) then
    begin
      AFiles.Add(Found);
      Inc(Result);
    end;
  end;
end;

function CueTrackOf(const ATrackPath: string; out ASheet: TCueSheet;
  out AFileIndex, ATrackIndex: Integer; const AEmbedded: string): Boolean;
var
  Nr, I: Integer;
begin
  Result := False;
  ATrackIndex := -1;
  ASheet := Default(TCueSheet);
  AFileIndex := -1;
  Nr := CueTrackNumber(ATrackPath);
  if Nr <= 0 then
    Exit;
  if not CueSheetOf(CueRealFile(ATrackPath), ASheet, AFileIndex, AEmbedded) then
    Exit;
  for I := 0 to High(ASheet.Files[AFileIndex].Tracks) do
    if ASheet.Files[AFileIndex].Tracks[I].Number = Nr then
    begin
      ATrackIndex := I;
      Exit(True);
    end;
end;

procedure ForgetCueSheets;
var
  I: Integer;
begin
  EnterCriticalSection(CacheLock);
  try
    for I := 0 to High(CacheFolders) do
      FreeAndNil(CacheFolders[I].Folder);
    CacheEmbFile := '';
    CacheEmbText := '';
  finally
    LeaveCriticalSection(CacheLock);
  end;
end;

initialization
  InitCriticalSection(CacheLock);
  InitCriticalSection(NoteLock);

finalization
  ForgetCueSheets;
  DoneCriticalSection(CacheLock);
  FreeAndNil(NotedFiles);
  FreeAndNil(WaitingNotes);
  DoneCriticalSection(NoteLock);

end.
