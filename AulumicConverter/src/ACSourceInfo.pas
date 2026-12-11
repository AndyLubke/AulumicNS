unit ACSourceInfo;

{ ==============================================================================
  Aulumic Converter - ACSourceInfo
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What the files of the list are: bit depth, sample rate, channels, length,
  size and the names from their tags. Each file is opened once, on a thread
  of its own, so a long list or a drive that has to wake up never holds the
  window; the window asks the store what is known so far (Get) and sees by
  Version when more has come in.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, SyncObjs;

type
  TSourceInfo = record
    Readable: Boolean;        // the file could be read
    Bits: Integer;            // 0: a format without a bit depth (MP3, AAC); 1: DSD
    Rate: Integer;            // DSD: its bits a second
    Channels: Integer;
    Kbps: Integer;            // MP3 and AAC
    Length: string;           // '4:32'
    Size: Int64;              // of the music file, in bytes
    Title, Artist, Album: string;
  end;

  { TSourceInfoStore }

  TSourceInfoStore = class
  private
    FLock: TCriticalSection;
    FKnown: TStringList;              // the paths that were read, in small letters
    FInfos: array of TSourceInfo;
    FQueue: TStringList;
    FAsked: TStringList;              // every path that was asked for, in small letters
    FThread: TThread;
    FWake: TEvent;
    FVersion: Integer;
    FStopping: Boolean;
    function NextPath(out APath: string): Boolean;
    procedure Store(const APath: string; const AInfo: TSourceInfo);
  public
    constructor Create;
    destructor Destroy; override;
    { asks for the file to be read, unless it was read or waits already }
    procedure Want(const APath: string);
    { True when the file was read (AInfo.Readable says whether it could be) }
    function Get(const APath: string; out AInfo: TSourceInfo): Boolean;
    { files that still wait to be read }
    function Pending: Integer;
    { rises with every file read }
    property Version: Integer read FVersion;
  end;

{ what a file is, read now (the thread's work; also for tests) }
function ReadSourceInfo(const APath: string): TSourceInfo;
{ '24 bit', '1 bit'; for a format without a bit depth its bit rate or '' }
function BitsText(const AInfo: TSourceInfo): string;
{ '44.1 kHz', '96 kHz', 'DSD64' }
function RateText(const AInfo: TSourceInfo): string;
{ 'Mono', 'Stereo', '5.1', '6 channels' }
function ChannelsText(AChannels: Integer): string;
{ '28.4 MB' }
function SizeText(ASize: Int64): string;
{ everything on one line, for the file a click chose }
function DetailsText(const AFormat: string; const AInfo: TSourceInfo): string;

implementation

uses
  LazUTF8, AuAudioTypes, ALMetadata;

const
  DSD_BASE = 44100;
  DSD_LOWEST = 2822400;

function IsDsd(const AInfo: TSourceInfo): Boolean;
begin
  Result := (AInfo.Bits = 1) or (AInfo.Rate >= DSD_LOWEST);
end;

function ReadSourceInfo(const APath: string): TSourceInfo;
var
  M: TAudioMetadata;
  F: TFileStream;
begin
  Result := Default(TSourceInfo);
  try
    M := ReadTrackMetadata(APath, False);
    Result.Readable := M.IsValid;
    Result.Bits := M.BitDepth;
    Result.Rate := M.SampleRate;
    Result.Channels := M.Channels;
    Result.Kbps := M.BitrateKbps;
    Result.Length := M.DurationStr;
    Result.Title := M.Title;
    Result.Artist := M.Artist;
    Result.Album := M.Album;
    if (Result.Rate >= DSD_LOWEST) and (Result.Bits = 0) then Result.Bits := 1;
  except
    Result := Default(TSourceInfo);
  end;
  try
    F := TFileStream.Create(LongPath(CueRealFile(APath)), fmOpenRead or fmShareDenyNone);
    try
      Result.Size := F.Size;
    finally
      F.Free;
    end;
  except
    Result.Size := 0;
  end;
end;

function BitsText(const AInfo: TSourceInfo): string;
begin
  if not AInfo.Readable then Exit('');
  if AInfo.Bits > 0 then Result := Format('%d bit', [AInfo.Bits])
  else if AInfo.Kbps > 0 then Result := Format('%d kbps', [AInfo.Kbps])
  else Result := '';
end;

function RateText(const AInfo: TSourceInfo): string;
begin
  if (not AInfo.Readable) or (AInfo.Rate <= 0) then Exit('');
  if IsDsd(AInfo) then Result := Format('DSD%d', [AInfo.Rate div DSD_BASE])
  else if AInfo.Rate mod 1000 = 0 then Result := Format('%d kHz', [AInfo.Rate div 1000])
  else Result := FormatFloat('0.0##', AInfo.Rate / 1000, DefaultFormatSettings) + ' kHz';
end;

function ChannelsText(AChannels: Integer): string;
begin
  case AChannels of
    0: Result := '';
    1: Result := 'Mono';
    2: Result := 'Stereo';
    6: Result := '5.1';
    8: Result := '7.1';
  else
    Result := Format('%d channels', [AChannels]);
  end;
end;

function SizeText(ASize: Int64): string;
begin
  if ASize <= 0 then Result := ''
  else if ASize >= Int64(1024) * 1024 * 1024 then
    Result := FormatFloat('0.00', ASize / (1024 * 1024 * 1024), DefaultFormatSettings) + ' GB'
  else if ASize >= 1024 * 1024 then
    Result := FormatFloat('0.0', ASize / (1024 * 1024), DefaultFormatSettings) + ' MB'
  else
    Result := Format('%d KB', [(ASize + 1023) div 1024]);
end;

function DetailsText(const AFormat: string; const AInfo: TSourceInfo): string;
var
  Names: string;

  procedure Add(const S: string);
  begin
    if S = '' then Exit;
    if Result <> '' then Result := Result + ', ';
    Result := Result + S;
  end;

begin
  Result := '';
  if not AInfo.Readable then Exit(AFormat + ': the file could not be read');
  Add(AFormat);
  Add(BitsText(AInfo));
  Add(RateText(AInfo));
  Add(ChannelsText(AInfo.Channels));
  Add(AInfo.Length);
  Add(SizeText(AInfo.Size));
  Names := AInfo.Artist;
  if AInfo.Title <> '' then
  begin
    if Names <> '' then Names := Names + ' - ';
    Names := Names + AInfo.Title;
  end;
  if AInfo.Album <> '' then
  begin
    if Names <> '' then Names := Names + ' ';
    Names := Names + '(' + AInfo.Album + ')';
  end;
  if Names <> '' then Result := Result + '   ' + Names;
end;

type
  { TInfoReader }

  TInfoReader = class(TThread)
  private
    FStore: TSourceInfoStore;
  protected
    procedure Execute; override;
  public
    constructor Create(AStore: TSourceInfoStore);
  end;

constructor TInfoReader.Create(AStore: TSourceInfoStore);
begin
  FStore := AStore;
  inherited Create(False);
  FreeOnTerminate := False;
  Priority := tpLower;
end;

procedure TInfoReader.Execute;
var
  Path: string;
begin
  while not Terminated do
  begin
    if FStore.NextPath(Path) then FStore.Store(Path, ReadSourceInfo(Path))
    else FStore.FWake.WaitFor(500);
  end;
end;

{ TSourceInfoStore }

constructor TSourceInfoStore.Create;
begin
  inherited Create;
  FLock := TCriticalSection.Create;
  FKnown := TStringList.Create;
  FKnown.Sorted := True;
  FKnown.Duplicates := dupIgnore;
  FQueue := TStringList.Create;
  FAsked := TStringList.Create;
  FAsked.Sorted := True;
  FAsked.Duplicates := dupIgnore;
  FWake := TEvent.Create(nil, False, False, '');
end;

destructor TSourceInfoStore.Destroy;
begin
  FStopping := True;
  if FThread <> nil then
  begin
    FThread.Terminate;
    FWake.SetEvent;
    FThread.WaitFor;
    FThread.Free;
  end;
  FWake.Free;
  FQueue.Free;
  FAsked.Free;
  FKnown.Free;
  FLock.Free;
  inherited Destroy;
end;

procedure TSourceInfoStore.Want(const APath: string);
var
  K: string;
begin
  if (APath = '') or FStopping then Exit;
  K := UTF8LowerCase(APath);
  FLock.Enter;
  try
    if FAsked.IndexOf(K) >= 0 then Exit;
    FAsked.Add(K);
    FQueue.Add(APath);
  finally
    FLock.Leave;
  end;
  { the thread is made with the first file that is asked for }
  if FThread = nil then FThread := TInfoReader.Create(Self);
  FWake.SetEvent;
end;

function TSourceInfoStore.NextPath(out APath: string): Boolean;
begin
  APath := '';
  FLock.Enter;
  try
    Result := FQueue.Count > 0;
    if Result then APath := FQueue[0];
  finally
    FLock.Leave;
  end;
end;

procedure TSourceInfoStore.Store(const APath: string; const AInfo: TSourceInfo);
var
  I: Integer;
begin
  FLock.Enter;
  try
    { the thread takes them in turn: it is the first }
    if (FQueue.Count > 0) and (FQueue[0] = APath) then FQueue.Delete(0)
    else
    begin
      I := FQueue.IndexOf(APath);
      if I >= 0 then FQueue.Delete(I);
    end;
    SetLength(FInfos, Length(FInfos) + 1);
    FInfos[High(FInfos)] := AInfo;
    FKnown.AddObject(UTF8LowerCase(APath), TObject(PtrInt(High(FInfos))));
    Inc(FVersion);
  finally
    FLock.Leave;
  end;
end;

function TSourceInfoStore.Get(const APath: string; out AInfo: TSourceInfo): Boolean;
var
  I: Integer;
begin
  AInfo := Default(TSourceInfo);
  FLock.Enter;
  try
    I := FKnown.IndexOf(UTF8LowerCase(APath));
    Result := I >= 0;
    if Result then AInfo := FInfos[PtrInt(FKnown.Objects[I])];
  finally
    FLock.Leave;
  end;
end;

function TSourceInfoStore.Pending: Integer;
begin
  FLock.Enter;
  try
    Result := FQueue.Count;
  finally
    FLock.Leave;
  end;
end;

end.
