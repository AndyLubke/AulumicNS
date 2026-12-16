unit ACAlbumRows;

{ ==============================================================================
  Aulumic Converter - ACAlbumRows
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The rows of the file list with its albums. Files that follow each other in
  one folder are an album: a row for the album in front of the rows of its
  files. An album whose files the conversion makes one stream of says so. In
  a folder where the conversion makes one or more streams, each stream is an
  album and the files converted on their own are rows of their own; a folder
  without a stream is one album. The streams are those of ACConvert.AlbumRunLength:
  the same two questions decide (SameFolder, the text of StreamKeyOf), so the
  list shows what the conversion does.

  Also what an album row says (its tracks, its state in a job, the line under
  the list), how a selection of an album row takes its tracks along, and the
  status line's "on n of m cores". No window and no file here: the caller says
  what is known of each file.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, ACJobs, ACSourceInfo;

type
  { What the rows are made from, for one file of the list }
  TRowFile = record
    Path: string;
    Known: Boolean;      // the file was looked at: Key holds
    Key: string;         // ACConvert.StreamKeyOf for the options in use
    Album: string;       // its album tag ('' when it has none or was not read)
  end;
  TRowFiles = array of TRowFile;

  TAlbumRow = record
    IsAlbum: Boolean;
    First: Integer;      // the file of the list (an album: its first)
    Count: Integer;      // an album: its files; a file: 1
    OneStream: Boolean;  // an album: the conversion makes one stream of its files
    Settled: Boolean;    // an album: every file of its folder was looked at
    Title: string;       // an album: the album tag its files share, else the folder's name
    Parent: Integer;     // a file: the row of its album, -1 for a file on its own
  end;
  TAlbumRows = array of TAlbumRow;

  { First .. First + Count - 1 of the list are converted as one stream }
  TStreamRun = record
    First, Count: Integer;
  end;
  TStreamRuns = array of TStreamRun;

function BuildAlbumRows(const AFiles: array of TRowFile): TAlbumRows;
{ the albums of the rows that are one stream, in the order of the list }
function StreamRunsOf(const ARows: TAlbumRows): TStreamRuns;
{ the row of a file of the list, -1 when there is none }
function RowOfFile(const ARows: TAlbumRows; AFile: Integer): Integer;
{ the name of the folder a file lies in (a track of a cue sheet: its music file's) }
function FolderNameOf(const APath: string): string;

type
  TIntArray = array of Integer;

  { what an album row shows in the State column while a job is there }
  TAlbumJobState = record
    Text: string;
    Bar: Boolean;        // a bar shows Fraction
    Fraction: Double;    // 0 .. 1: how much of the album is written
    AgainDB: Double;     // it is being made a second time, lowered by this (dB, below 0; 0: not)
  end;

{ '16 tracks', '16 tracks, one stream' }
function AlbumCountText(const ARow: TAlbumRow): string;
{ the album's files in AJob (nil: no job): Waiting, a percentage with a bar,
  then how it ended }
function AlbumJobState(AJob: TConvertJob; const ARow: TAlbumRow): TAlbumJobState;
{ the same from the album's files as the job has them }
function AlbumStateOf(const AFiles: array of TJobFile): TAlbumJobState;
{ The line under the list for an album: its tracks, length, what they are,
  and how they are converted. AFormats, AInfos, AKnown: one entry for each of
  its files, in order (AKnown: the information was read). }
function AlbumDetails(const ARow: TAlbumRow; const AFormats: array of string;
  const AInfos: array of TSourceInfo; const AKnown: array of Boolean): string;

{ An album row selected takes its tracks along, and the selection of the rows
  says what was chosen: ASel is the selection of every row, AWas whether each
  album row was selected before (both as long as ARows). A newly selected album
  selects all its tracks; an album whose tracks are not all selected any more
  is not; an album that was unselected while its tracks still all are (a
  Ctrl+click on it) unselects them; an album all of whose tracks are selected
  is. AWas is set to the selection that results. }
procedure SyncAlbumSelection(const ARows: TAlbumRows; var ASel, AWas: array of Boolean);
{ the files of the selected rows, in the order of the list, each once }
function FilesOfRows(const ARows: TAlbumRows; const ASel: array of Boolean): TIntArray;
{ The rows to select for these files: their rows, and the rows of the albums
  whose files are all among them }
function RowsOfFiles(const ARows: TAlbumRows; const AFiles: array of Integer): TIntArray;
{ 'Converting on 3 of 8 cores' }
function CoresText(ABusy, ACores: Integer): string;
{ '0.4 dB' (never less than 0.1) }
function LowerText(ADB: Double): string;
{ for the album row and a track's state: 'pass 2 of 2' (whether there is a second
  pass is only known when the first has ended, so the first is not named) }
function AgainText: string;
{ for the status line: 'an album is in pass 2 of 2, 0.4 dB lower to avoid clipping' }
function AgainStatusText(AAlbums, AFiles: Integer; ADB: Double): string;

implementation

uses
  AuAudioTypes, ACConvert;

function FolderNameOf(const APath: string): string;
var
  Dir: string;
begin
  Dir := ExcludeTrailingPathDelimiter(ExtractFilePath(CueRealFile(APath)));
  Result := ExtractFileName(Dir);
  { the top of a drive has no name of its own }
  if Result = '' then Result := Dir;
end;

function AlbumCountText(const ARow: TAlbumRow): string;
begin
  Result := Format('%d tracks', [ARow.Count]);
  if ARow.OneStream then Result := Result + ', one stream';
end;

function AlbumJobState(AJob: TConvertJob; const ARow: TAlbumRow): TAlbumJobState;
var
  Files: array of TJobFile;
  I: Integer;
begin
  Result := Default(TAlbumJobState);
  if (AJob = nil) or (ARow.First < 0) or (ARow.First + ARow.Count > AJob.Count) or (ARow.Count < 1) then Exit;
  Files := nil;
  SetLength(Files, ARow.Count);
  for I := 0 to ARow.Count - 1 do Files[I] := AJob.FileAt(ARow.First + I);
  Result := AlbumStateOf(Files);
end;

function AlbumStateOf(const AFiles: array of TJobFile): TAlbumJobState;
var
  I, Waiting, Running, Failed, Cancelled, Left, Lowered, Clipped: Integer;
  Sum: Double;
  F: TJobFile;
begin
  Result := Default(TAlbumJobState);
  if Length(AFiles) = 0 then Exit;
  Waiting := 0;
  Running := 0;
  Failed := 0;
  Cancelled := 0;
  Left := 0;
  Lowered := 0;
  Clipped := 0;
  Sum := 0;
  for I := 0 to High(AFiles) do
  begin
    F := AFiles[I];
    case F.State of
      jsWaiting:
        begin
          Inc(Waiting);
          if F.AgainDB < 0 then Result.AgainDB := F.AgainDB;
        end;
      jsRunning:
        begin
          Inc(Running);
          { how much is written; the check after it is short }
          if F.AgainDB < 0 then Result.AgainDB := F.AgainDB;
          if F.Progress >= CONVERT_SHARE then Sum := Sum + 1
          else if F.Progress > 0 then Sum := Sum + F.Progress / CONVERT_SHARE;
        end;
      jsDone:
        begin
          Sum := Sum + 1;
          if F.Res.LoweredDB < 0 then Inc(Lowered)
          else if F.Res.ClippedSamples > 0 then Inc(Clipped);
        end;
      jsLeft:
        begin
          Sum := Sum + 1;
          Inc(Left);
        end;
      jsFailed:
        begin
          Sum := Sum + 1;
          Inc(Failed);
        end;
      jsCancelled:
        begin
          Sum := Sum + 1;
          Inc(Cancelled);
        end;
    end;
  end;
  Result.Fraction := Sum / Length(AFiles);
  if Result.Fraction > 1 then Result.Fraction := 1;
  if Waiting = Length(AFiles) then Result.Text := 'Waiting'
  else if (Waiting > 0) or (Running > 0) then
  begin
    Result.Bar := True;
    Result.Text := Format('%d %%', [Round(Result.Fraction * 100)]);
  end
  else if Failed = Length(AFiles) then Result.Text := 'Failed'
  else if Failed > 0 then Result.Text := Format('%d failed', [Failed])
  else if Cancelled > 0 then Result.Text := 'Cancelled'
  else if Left = Length(AFiles) then Result.Text := 'Left (were there)'
  else if Lowered > 0 then Result.Text := 'Done, lowered'
  else if Clipped > 0 then Result.Text := 'Done, clipped'
  else Result.Text := 'Done';
end;

function AlbumDetails(const ARow: TAlbumRow; const AFormats: array of string;
  const AInfos: array of TSourceInfo; const AKnown: array of Boolean): string;
var
  I, Secs: Integer;
  AllKnown, SameFmt, SameBits, SameRate: Boolean;
  S: string;
begin
  Result := Format('%d tracks', [ARow.Count]);
  if Length(AFormats) = 0 then Exit;
  AllKnown := True;
  Secs := 0;
  for I := 0 to High(AKnown) do
    if not AKnown[I] or not AInfos[I].Readable then AllKnown := False
    else if AInfos[I].Seconds <= 0 then Secs := -1
    else if Secs >= 0 then Inc(Secs, AInfos[I].Seconds);
  SameFmt := True;
  for I := 1 to High(AFormats) do SameFmt := SameFmt and (AFormats[I] = AFormats[0]);
  SameBits := AllKnown;
  SameRate := AllKnown;
  if AllKnown then
    for I := 1 to High(AInfos) do
    begin
      SameBits := SameBits and (ACSourceInfo.BitsText(AInfos[I]) = ACSourceInfo.BitsText(AInfos[0]));
      SameRate := SameRate and (ACSourceInfo.RateText(AInfos[I]) = ACSourceInfo.RateText(AInfos[0]));
    end;
  if AllKnown and (Secs > 0) then Result := Result + ', ' + LengthText(Secs);
  if SameFmt and (AFormats[0] <> '') then Result := Result + ', ' + AFormats[0];
  if SameBits then
  begin
    S := ACSourceInfo.BitsText(AInfos[0]);
    if S <> '' then Result := Result + ', ' + S;
  end;
  if SameRate then
  begin
    S := ACSourceInfo.RateText(AInfos[0]);
    if S <> '' then Result := Result + ', ' + S;
  end;
  if not ARow.Settled then Result := Result + ' ...'
  else if ARow.OneStream then Result := Result + '. Converted as one stream, on one core.'
  else Result := Result + '. Each track is converted on its own.';
end;

procedure SyncAlbumSelection(const ARows: TAlbumRows; var ASel, AWas: array of Boolean);
var
  R, I: Integer;
  All_: Boolean;
begin
  for R := 0 to High(ARows) do
  begin
    if not ARows[R].IsAlbum then Continue;
    { its files are the rows behind it }
    All_ := True;
    for I := R + 1 to R + ARows[R].Count do
      if not ASel[I] then
      begin
        All_ := False;
        Break;
      end;
    if ASel[R] and not AWas[R] then
      for I := R + 1 to R + ARows[R].Count do ASel[I] := True
    else if ASel[R] and not All_ then ASel[R] := False
    else if (not ASel[R]) and AWas[R] and All_ then
      for I := R + 1 to R + ARows[R].Count do ASel[I] := False
    else if (not ASel[R]) and All_ then ASel[R] := True;
    AWas[R] := ASel[R];
  end;
end;

function FilesOfRows(const ARows: TAlbumRows; const ASel: array of Boolean): TIntArray;
var
  R, N: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ARows));
  N := 0;
  for R := 0 to High(ARows) do
    if (not ARows[R].IsAlbum) and ASel[R] then
    begin
      Result[N] := ARows[R].First;
      Inc(N);
    end;
  SetLength(Result, N);
end;

function RowsOfFiles(const ARows: TAlbumRows; const AFiles: array of Integer): TIntArray;
var
  Has: array of Boolean;
  R, I, N, Most: Integer;
  All_: Boolean;
begin
  Result := nil;
  Most := -1;
  for I := 0 to High(AFiles) do if AFiles[I] > Most then Most := AFiles[I];
  Has := nil;
  SetLength(Has, Most + 1);
  for I := 0 to High(AFiles) do if AFiles[I] >= 0 then Has[AFiles[I]] := True;
  SetLength(Result, Length(ARows));
  N := 0;
  for R := 0 to High(ARows) do
  begin
    if ARows[R].IsAlbum then
    begin
      All_ := True;
      for I := ARows[R].First to ARows[R].First + ARows[R].Count - 1 do
        if (I > Most) or not Has[I] then
        begin
          All_ := False;
          Break;
        end;
    end
    else
      All_ := (ARows[R].First <= Most) and Has[ARows[R].First];
    if All_ then
    begin
      Result[N] := R;
      Inc(N);
    end;
  end;
  SetLength(Result, N);
end;

function CoresText(ABusy, ACores: Integer): string;
begin
  if ABusy > ACores then ABusy := ACores;
  if ABusy < 0 then ABusy := 0;
  if ACores = 1 then Result := Format('Converting on %d of 1 core', [ABusy])
  else Result := Format('Converting on %d of %d cores', [ABusy, ACores]);
end;

function LowerText(ADB: Double): string;
var
  X: Double;
begin
  X := Abs(ADB);
  if X < 0.1 then X := 0.1;
  Result := FormatFloat('0.0', X) + ' dB';
end;

function AgainText: string;
begin
  Result := 'pass 2 of 2';
end;

function AgainStatusText(AAlbums, AFiles: Integer; ADB: Double): string;
begin
  Result := '';
  if AAlbums + AFiles <= 0 then Exit;
  if (AAlbums = 1) and (AFiles = 0) then Result := 'an album is in ' + AgainText + ', ' + LowerText(ADB) + ' lower'
  else if (AAlbums = 0) and (AFiles = 1) then Result := 'a file is in ' + AgainText + ', ' + LowerText(ADB) + ' lower'
  else if AFiles = 0 then Result := Format('%d albums are in ', [AAlbums]) + AgainText + ', lower,'
  else if AAlbums = 0 then Result := Format('%d files are in ', [AFiles]) + AgainText + ', lower,'
  else Result := Format('%d albums and files are in ', [AAlbums + AFiles]) + AgainText + ', lower,';
  Result := Result + ' to avoid clipping';
end;

function TitleOf(const AFiles: array of TRowFile; AFirst, ACount: Integer): string;
var
  I: Integer;
begin
  Result := Trim(AFiles[AFirst].Album);
  for I := AFirst + 1 to AFirst + ACount - 1 do
    if Trim(AFiles[I].Album) <> Result then
    begin
      Result := '';
      Break;
    end;
  if Result = '' then Result := FolderNameOf(AFiles[AFirst].Path);
end;

function BuildAlbumRows(const AFiles: array of TRowFile): TAlbumRows;
var
  Rows: TAlbumRows;
  N: Integer;

  procedure Add(const ARow: TAlbumRow);
  begin
    if N = Length(Rows) then SetLength(Rows, N * 2 + 16);
    Rows[N] := ARow;
    Inc(N);
  end;

  { the files AFirst .. AFirst + ACount - 1 go the same way }
  procedure AddPart(AFirst, ACount: Integer; AOneStream, ASettled: Boolean);
  var
    Row: TAlbumRow;
    I, Head: Integer;
  begin
    Head := -1;
    if ACount > 1 then
    begin
      Row := Default(TAlbumRow);
      Row.IsAlbum := True;
      Row.First := AFirst;
      Row.Count := ACount;
      Row.OneStream := AOneStream;
      Row.Settled := ASettled;
      Row.Title := TitleOf(AFiles, AFirst, ACount);
      Row.Parent := -1;
      Head := N;
      Add(Row);
    end;
    for I := AFirst to AFirst + ACount - 1 do
    begin
      Row := Default(TAlbumRow);
      Row.First := I;
      Row.Count := 1;
      Row.Parent := Head;
      Add(Row);
    end;
  end;

var
  I, FolderEnd, PartEnd, J: Integer;
  AllKnown, Streams: Boolean;

  { the end of the part of files with the key of AFrom }
  function PartFrom(AFrom: Integer): Integer;
  begin
    Result := AFrom;
    while (Result < FolderEnd) and (AFiles[Result + 1].Key = AFiles[AFrom].Key) do Inc(Result);
  end;

begin
  Rows := nil;
  N := 0;
  I := 0;
  while I <= High(AFiles) do
  begin
    { the files of one folder that follow each other }
    FolderEnd := I;
    AllKnown := AFiles[I].Known;
    while (FolderEnd < High(AFiles)) and SameFolder(AFiles[I].Path, AFiles[FolderEnd + 1].Path) do
    begin
      Inc(FolderEnd);
      AllKnown := AllKnown and AFiles[FolderEnd].Known;
    end;
    if not AllKnown then
      { one album until every file was looked at: nothing is said of streams
        before it is known }
      AddPart(I, FolderEnd - I + 1, False, False)
    else
    begin
      { a stream: two or more files with the same key that is not empty }
      Streams := False;
      J := I;
      while J <= FolderEnd do
      begin
        PartEnd := PartFrom(J);
        if (AFiles[J].Key <> '') and (PartEnd > J) then Streams := True;
        J := PartEnd + 1;
      end;
      if not Streams then AddPart(I, FolderEnd - I + 1, False, True)
      else
      begin
        J := I;
        while J <= FolderEnd do
        begin
          PartEnd := PartFrom(J);
          if AFiles[J].Key = '' then PartEnd := J;
          AddPart(J, PartEnd - J + 1, AFiles[J].Key <> '', True);
          J := PartEnd + 1;
        end;
      end;
    end;
    I := FolderEnd + 1;
  end;
  SetLength(Rows, N);
  Result := Rows;
end;

function StreamRunsOf(const ARows: TAlbumRows): TStreamRuns;
var
  I, N: Integer;
begin
  Result := nil;
  SetLength(Result, Length(ARows));
  N := 0;
  for I := 0 to High(ARows) do
    if ARows[I].IsAlbum and ARows[I].OneStream then
    begin
      Result[N].First := ARows[I].First;
      Result[N].Count := ARows[I].Count;
      Inc(N);
    end;
  SetLength(Result, N);
end;

function RowOfFile(const ARows: TAlbumRows; AFile: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(ARows) do
    if (not ARows[I].IsAlbum) and (ARows[I].First = AFile) then Exit(I);
end;

end.
