unit ACFileList;

{ ==============================================================================
  Aulumic Converter - ACFileList
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The files to convert: music files, each once, in the order they were added.
  They come from single paths, from folders (walked with their sub folders),
  from the command line and from a text file that lists them (UTF-8, one path
  per line). A path may also be a track of a cue sheet, written as the music
  file's path with the track number in front of its extension ("Album|03.flac").

  A music file that a cue sheet cuts into tracks (a sheet beside it, or one in
  its tags) is taken as those tracks, and a cue file as the music files it
  names.

  The list holds no window. A path is taken when the file is there and its
  extension is one the decoders know; of a file only its tags are read, and
  only to look for a cue sheet.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

type
  TConvertItem = record
    Path: string;      // as it was added: a music file or a track of a cue sheet
    Name: string;      // the file name; a track of a cue sheet with its number
    Folder: string;    // without the delimiter at its end
    Format: string;    // FLAC, WAV ...
  end;

  { TConvertList }

  TConvertList = class
  private
    FItems: array of TConvertItem;
    FCount: Integer;
    FSeen: TStringList;          // the paths in the list, in small letters
    FSkipped: Integer;
    function GetItem(I: Integer): TConvertItem;
    function AddFolder(const ADir: string): Integer;
  public
    constructor Create;
    destructor Destroy; override;
    { One music file or one track of a cue sheet. False when it is in the list
      already, is not there or is no music file (the last two are counted in
      Skipped). }
    function AddFile(const APath: string): Boolean;
    { A file or a folder with everything below it; the number of files added }
    function AddPath(const APath: string): Integer;
    function AddPaths(const APaths: array of string): Integer;
    { The paths a text file lists; -1 when the file cannot be read }
    function AddListFile(const AFile: string): Integer;
    { ARows: positions in the list, in any order }
    procedure Remove(const ARows: array of Integer);
    procedure Clear;
    property Count: Integer read FCount;
    property Items[I: Integer]: TConvertItem read GetItem; default;
    { paths that were handed over and not taken, since the list was made or
      ResetSkipped was called }
    property Skipped: Integer read FSkipped;
    procedure ResetSkipped;
  end;

{ The lines of a text file in UTF-8 (a byte order mark is passed over, empty
  lines are left out). False when the file cannot be read. }
function ReadListFile(const AFile: string; ALines: TStrings): Boolean;

type
  TTextWidthFunc = function(const S: string): Single of object;

{ APath as it fits AMaxW: whole, or its end behind an ellipsis - as many
  folder names from the end as fit, else the end of the last one. The end
  of a path names the album; its start is the same for most files. }
function PathTail(const APath: string; AMaxW: Single; AWidth: TTextWidthFunc): string;

implementation

uses
  LazUTF8, AuAudioTypes, uAudioUtils, ALCueSheet,
  { reads the cue sheet a file carries in its tags }
  {%H-}ALMetadata;

const
  { a file that another program is still writing carries this in its name }
  TEMP_NAME_MARK = '.~.';

function ReadListFile(const AFile: string; ALines: TStrings): Boolean;
var
  F: TFileStream;
  S, Line: string;
  I, Start: Integer;
begin
  Result := False;
  S := '';
  try
    F := TFileStream.Create(LongPath(AFile), fmOpenRead or fmShareDenyWrite);
    try
      SetLength(S, F.Size);
      if F.Size > 0 then F.ReadBuffer(S[1], F.Size);
    finally
      F.Free;
    end;
  except
    Exit;
  end;
  Start := 1;
  if (Length(S) >= 3) and (S[1] = #$EF) and (S[2] = #$BB) and (S[3] = #$BF) then Start := 4;
  for I := Start to Length(S) + 1 do
    if (I > Length(S)) or (S[I] in [#10, #13]) then
    begin
      Line := Trim(Copy(S, Start, I - Start));
      if Line <> '' then ALines.Add(Line);
      Start := I + 1;
    end;
  Result := True;
end;

function CompareNames(AList: TStringList; A, B: Integer): Integer;
begin
  Result := UTF8CompareText(AList[A], AList[B]);
end;

{ TConvertList }

constructor TConvertList.Create;
begin
  inherited Create;
  FSeen := TStringList.Create;
  FSeen.Sorted := True;
  FSeen.CaseSensitive := True;
end;

destructor TConvertList.Destroy;
begin
  FSeen.Free;
  inherited Destroy;
end;

function TConvertList.GetItem(I: Integer): TConvertItem;
begin
  if (I < 0) or (I >= FCount) then Result := Default(TConvertItem)
  else Result := FItems[I];
end;

procedure TConvertList.ResetSkipped;
begin
  FSkipped := 0;
end;

function TConvertList.AddFile(const APath: string): Boolean;
var
  Real, Key: string;
  It: TConvertItem;
  Tracks: TStringList;
  I: Integer;
begin
  Result := False;
  if APath = '' then Exit;
  { a file with a cue sheet stands for the tracks the sheet cuts it into }
  if not IsCuePath(APath) then
  begin
    Tracks := TStringList.Create;
    try
      if IsValidMusicFile(APath) and (CueTrackPathsOf(APath, Tracks) > 0) then
      begin
        for I := 0 to Tracks.Count - 1 do
          if AddFile(Tracks[I]) then Result := True;
        Exit;
      end;
    finally
      Tracks.Free;
    end;
  end;
  Real := CueRealFile(APath);
  if (not IsValidMusicFile(Real)) or (Pos(TEMP_NAME_MARK, ExtractFileName(Real)) > 0) or
     (not AuFileExists(APath)) then
  begin
    Inc(FSkipped);
    Exit;
  end;
  Key := UTF8LowerCase(APath);
  if FSeen.IndexOf(Key) >= 0 then Exit;
  FSeen.Add(Key);
  It.Path := APath;
  It.Name := ExtractFileName(Real);
  if IsCuePath(APath) then It.Name := It.Name + Format(' (track %d)', [CueTrackNumber(APath)]);
  It.Folder := ExcludeTrailingPathDelimiter(ExtractFilePath(Real));
  It.Format := FormatNameOf(Real);
  if FCount = Length(FItems) then SetLength(FItems, FCount * 2 + 64);
  FItems[FCount] := It;
  Inc(FCount);
  Result := True;
end;

{ The files of a folder by name, then its sub folders by name }
function TConvertList.AddFolder(const ADir: string): Integer;
var
  Dir: string;
  SR: TSearchRec;
  Files, Dirs: TStringList;
  I, Before: Integer;
begin
  Result := 0;
  Dir := IncludeTrailingPathDelimiter(ADir);
  Files := TStringList.Create;
  Dirs := TStringList.Create;
  try
    if FindFirst(LongPath(Dir + '*'), faAnyFile, SR) = 0 then
    try
      repeat
        if (SR.Name = '.') or (SR.Name = '..') then Continue;
        if (SR.Attr and faDirectory) <> 0 then Dirs.Add(SR.Name)
        { other files of a folder (covers, booklets) are no reason to count }
        else if IsValidMusicFile(SR.Name) and (Pos(TEMP_NAME_MARK, SR.Name) = 0) then Files.Add(SR.Name);
      until FindNext(SR) <> 0;
    finally
      FindClose(SR);
    end;
    Files.CustomSort(@CompareNames);
    Dirs.CustomSort(@CompareNames);
    for I := 0 to Files.Count - 1 do
    begin
      Before := FCount;
      AddFile(Dir + Files[I]);
      Inc(Result, FCount - Before);
    end;
    for I := 0 to Dirs.Count - 1 do
      Inc(Result, AddFolder(Dir + Dirs[I]));
  finally
    Files.Free;
    Dirs.Free;
  end;
end;

function TConvertList.AddPath(const APath: string): Integer;
var
  Files: TStringList;
  I, Before: Integer;
begin
  Result := 0;
  if APath = '' then Exit;
  if (not IsCuePath(APath)) and DirectoryExists(LongPath(APath)) then Result := AddFolder(APath)
  else if SameText(ExtractFileExt(APath), '.cue') then
  begin
    { a cue file stands for the music files it names }
    Files := TStringList.Create;
    try
      CueMusicFilesOf(APath, Files);
      Before := FCount;
      for I := 0 to Files.Count - 1 do AddFile(Files[I]);
      Result := FCount - Before;
      if Files.Count = 0 then Inc(FSkipped);
    finally
      Files.Free;
    end;
  end
  else
  begin
    Before := FCount;
    AddFile(APath);
    Result := FCount - Before;
  end;
end;

function TConvertList.AddPaths(const APaths: array of string): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 0 to High(APaths) do Inc(Result, AddPath(APaths[I]));
end;

function TConvertList.AddListFile(const AFile: string): Integer;
var
  L: TStringList;
  I: Integer;
begin
  Result := 0;
  L := TStringList.Create;
  try
    if not ReadListFile(AFile, L) then Exit(-1);
    for I := 0 to L.Count - 1 do Inc(Result, AddPath(L[I]));
  finally
    L.Free;
  end;
end;

procedure TConvertList.Remove(const ARows: array of Integer);
var
  Gone: array of Boolean;
  I, N: Integer;
begin
  if FCount = 0 then Exit;
  Gone := nil;
  SetLength(Gone, FCount);
  for I := 0 to High(ARows) do
    if (ARows[I] >= 0) and (ARows[I] < FCount) then Gone[ARows[I]] := True;
  N := 0;
  FSeen.Clear;
  for I := 0 to FCount - 1 do
    if not Gone[I] then
    begin
      if N <> I then FItems[N] := FItems[I];
      FSeen.Add(UTF8LowerCase(FItems[N].Path));
      Inc(N);
    end;
  for I := N to FCount - 1 do FItems[I] := Default(TConvertItem);
  FCount := N;
end;

procedure TConvertList.Clear;
begin
  FItems := nil;
  FCount := 0;
  FSeen.Clear;
end;

function PathTail(const APath: string; AMaxW: Single; AWidth: TTextWidthFunc): string;
const
  DOTS = #$E2#$80#$A6;   // the ellipsis
var
  I, N: Integer;
  Tail: string;
begin
  Result := APath;
  if (APath = '') or (AMaxW <= 0) or (AWidth(APath) <= AMaxW) then Exit;
  { whole folder names from the end: the shortest tail that begins at a
    delimiter and fits }
  Result := '';
  for I := 2 to Length(APath) do
    if APath[I] in ['\', '/'] then
    begin
      Tail := DOTS + Copy(APath, I, MaxInt);
      if AWidth(Tail) <= AMaxW then
      begin
        Result := Tail;
        Exit;
      end;
    end;
  { not even the last name fits: the end of it, letter by letter (whole
    characters of UTF-8) }
  N := UTF8Length(APath);
  for I := 1 to N do
  begin
    Tail := DOTS + UTF8Copy(APath, I + 1, N);
    if AWidth(Tail) <= AMaxW then
    begin
      Result := Tail;
      Exit;
    end;
  end;
  Result := DOTS;
end;
end.
