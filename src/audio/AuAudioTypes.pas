unit AuAudioTypes;

{ ==============================================================================
  AulumicNS - AuAudioTypes
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Types shared by the decoders, the DSP stages, the outputs and the engine.
  =============================================================================}

{$mode objfpc}{$H+}
{$modeswitch advancedrecords}

interface

uses
  SysUtils, Classes;

const
  // The value a decoder keeps between its buffers and looks at after every
  // frame: a buffer written past its end changes it
  AU_GUARD = QWord($A5C3F00D5A3C0FF2);

type
  TAuSampleKind = (
    skPcmInt,     // integer PCM, BitsPerSample valid bits (8 .. 32)
    skPcmFloat,   // IEEE float PCM (32 or 64 bit)
    skDsd         // 1-bit DSD; one "frame" = one byte (8 DSD samples) per channel
  );

  { Describes a decoded stream. For DSD SampleRate is the bit rate
    (2822400 = DSD64) and TotalFrames counts bytes per channel. }
  TAuStreamInfo = record
    Kind: TAuSampleKind;
    Codec: string;              // 'FLAC', 'WAV', 'DSF', 'DFF'
    SampleRate: Cardinal;
    Channels: Integer;
    BitsPerSample: Integer;
    TotalFrames: Int64;         // -1 = unknown
  end;

  { ReplayGain values read from the tags }
  TAuReplayGain = record
    HasTrack, HasAlbum: Boolean;
    TrackGain, TrackPeak: Double;   // dB, linear peak (0 = unknown)
    AlbumGain, AlbumPeak: Double;
  end;

  TAuErrorKind = (aekNone, aekFile, aekFormat, aekUnsupported, aekDevice, aekDeviceBusy,
    aekDeviceFormat, aekDeviceLost);

  // A decoder found that it wrote outside one of its buffers: a fault of
  // the program, never of the file
  EAuGuard = class(Exception);

  EAuAudio = class(Exception)
  public
    Kind: TAuErrorKind;
    constructor CreateKind(AKind: TAuErrorKind; const Msg: string);
  end;

  TAuOutputApi = (oaWasapi, oaAsio);

  { How a DSD stream reaches the DAC }
  TAuDsdMode = (dmDoP, dmNative, dmPcm);

  { Format the output device was opened with. For native DSD SampleRate is
    the DSD bit rate and Bits = 1. }
  TAuOutFormat = record
    SampleRate: Cardinal;
    Channels: Integer;
    Bits: Integer;          // container bits per sample (16, 24, 32; 1 = native DSD)
    ValidBits: Integer;     // valid bits (24 in a 32-bit container)
    DoP: Boolean;           // DSD over PCM frames
    NativeDsd: Boolean;
  end;

  TAuDevice = record
    Api: TAuOutputApi;
    Id: string;             // WASAPI endpoint id / ASIO driver CLSID
    Name: string;
  end;
  TAuDeviceArray = array of TAuDevice;

const
  StandardRates: array[0..11] of Cardinal = (44100, 48000, 88200, 96000, 176400, 192000,
    352800, 384000, 705600, 768000, 1411200, 1536000);
  DsdSilence = $69;         // idle pattern of a DSD stream

function DsdName(Rate: Cardinal): string;
function RateText(Rate: Cardinal): string;
{ the \\?\ form of long paths (260 characters and more) for the file APIs;
  the path of a cue track becomes that of its music file }
function LongPath(const Path: string): string;

{ A track of a cue sheet is known by the path of its music file with the
  track's number in front of the extension, behind a character no file name
  can hold: "X:\Music\Album\Album|03.flac" is track 3 of Album.flac. So the
  folder, the extension and what kind of file it is read as for any path,
  and every file call that goes through LongPath or AuOpenFile reaches the
  music file. }
const
  CUE_PATH_MARK = '|';

function IsCuePath(const APath: string): Boolean;
// The music file of a cue track (APath itself when it is none)
function CueRealFile(const APath: string): string;
// The track's number in its cue sheet (0: no cue track)
function CueTrackNumber(const APath: string): Integer;
function CueTrackPath(const AMusicFile: string; ATrack: Integer): string;

type
  // A file that is not on a disk. The readers of music files and of their
  // tags open every file through AuOpenFile, so a test can hand them one
  // that lives in memory: damaged files are then read without ever being
  // written to a disk. Both hooks answer False for a name that is not theirs.
  TAuOpenFileHook   = function(const AFileName: string; AMode: Word; out AStream: TStream): Boolean;
  TAuFileExistsHook = function(const AFileName: string; out AExists: Boolean): Boolean;
  TAuDeleteFileHook = function(const AFileName: string): Boolean;

var
  AuOpenFileHook: TAuOpenFileHook = nil;
  AuFileExistsHook: TAuFileExistsHook = nil;
  AuDeleteFileHook: TAuDeleteFileHook = nil;

type
  // Told how many bytes a file being created has just taken
  TAuWriteCounter = procedure(ABytes: Int64) of object;

threadvar
  // Set by a thread that wants to know how far its saves got: every file
  // this thread then creates through AuOpenFile tells it each write. Other
  // threads are not counted.
  AuWriteCounter: TAuWriteCounter;

// TFileStream.Create(LongPath(AFileName), AMode), unless a hook takes the name
function AuOpenFile(const AFileName: string; AMode: Word): TStream;
// FileExists(LongPath(AFileName)), unless a hook knows the name
function AuFileExists(const AFileName: string): Boolean;
// DeleteFile(LongPath(AFileName)), unless a hook has the file
function AuDeleteFile(const AFileName: string): Boolean;

implementation

constructor EAuAudio.CreateKind(AKind: TAuErrorKind; const Msg: string);
begin
  inherited Create(Msg);
  Kind := AKind;
end;

function DsdName(Rate: Cardinal): string;
begin
  if Rate mod 44100 = 0 then Result := 'DSD' + IntToStr(Rate div 44100)
  else Result := 'DSD' + IntToStr(Rate div 48000) + 'x48';
end;

function RateText(Rate: Cardinal): string;
begin
  if Rate mod 1000 = 0 then Result := IntToStr(Rate div 1000)
  else Result := FormatFloat('0.###', Rate / 1000, DefaultFormatSettings);
end;

{ Used at every file call that takes the path of a music file
  or of a file next to it (the tag readers and writers, the readers, the
  scanner, the helpers of uOSUtils / uMetaUtils). Only full paths get the
  prefix (X:\... or \\server\share\...): Windows takes a \\?\ path as it is,
  so one with '/', '\.\' or '\..\' in it, or a relative one, is left alone.
  From 240 bytes on, so the temporary file next to a file (a longer name) and
  a folder (limit 248) are covered too. }
type
  { a new file that tells AuWriteCounter what it takes }
  TAuCountedFileStream = class(TFileStream)
  private
    FCounter: TAuWriteCounter;
  public
    function Write(const Buffer; Count: Longint): Longint; override;
  end;

function TAuCountedFileStream.Write(const Buffer; Count: Longint): Longint;
begin
  Result := inherited Write(Buffer, Count);
  if (Result > 0) and Assigned(FCounter) then FCounter(Result);
end;

function AuOpenFile(const AFileName: string; AMode: Word): TStream;
begin
  if Assigned(AuOpenFileHook) and AuOpenFileHook(CueRealFile(AFileName), AMode, Result) then
    Exit;
  if ((AMode and fmCreate) = fmCreate) and Assigned(AuWriteCounter) then
  begin
    Result := TAuCountedFileStream.Create(LongPath(AFileName), AMode);
    TAuCountedFileStream(Result).FCounter := AuWriteCounter;
    Exit;
  end;
  Result := TFileStream.Create(LongPath(AFileName), AMode);
end;

function AuFileExists(const AFileName: string): Boolean;
begin
  if Assigned(AuFileExistsHook) and AuFileExistsHook(CueRealFile(AFileName), Result) then
    Exit;
  Result := FileExists(LongPath(AFileName));
end;

// Where the mark of a cue track stands in APath (0: none): behind the last
// path delimiter, followed by one to three digits and the extension
function CueMarkPos(const APath: string): Integer;
var
  I, D: Integer;
begin
  Result := 0;
  I := Length(APath);
  while (I > 0) and not (APath[I] in ['\', '/', CUE_PATH_MARK]) do
    Dec(I);
  if (I = 0) or (APath[I] <> CUE_PATH_MARK) then
    Exit;
  D := I + 1;
  while (D <= Length(APath)) and (APath[D] in ['0'..'9']) do
    Inc(D);
  if (D = I + 1) or (D > I + 4) or (D > Length(APath)) or (APath[D] <> '.') then
    Exit;
  Result := I;
end;

function IsCuePath(const APath: string): Boolean;
begin
  Result := (Pos(CUE_PATH_MARK, APath) > 0) and (CueMarkPos(APath) > 0);
end;

function CueRealFile(const APath: string): string;
var
  I, D: Integer;
begin
  Result := APath;
  if Pos(CUE_PATH_MARK, APath) = 0 then
    Exit;
  I := CueMarkPos(APath);
  if I = 0 then
    Exit;
  D := I + 1;
  while APath[D] in ['0'..'9'] do
    Inc(D);
  Result := Copy(APath, 1, I - 1) + Copy(APath, D, MaxInt);
end;

function CueTrackNumber(const APath: string): Integer;
var
  I, D: Integer;
begin
  Result := 0;
  if Pos(CUE_PATH_MARK, APath) = 0 then
    Exit;
  I := CueMarkPos(APath);
  if I = 0 then
    Exit;
  D := I + 1;
  while APath[D] in ['0'..'9'] do
    Inc(D);
  Result := StrToIntDef(Copy(APath, I + 1, D - I - 1), 0);
end;

function CueTrackPath(const AMusicFile: string; ATrack: Integer): string;
var
  Ext: string;
begin
  Ext := ExtractFileExt(AMusicFile);
  Result := Copy(AMusicFile, 1, Length(AMusicFile) - Length(Ext)) + CUE_PATH_MARK +
            Format('%.2d', [ATrack]) + Ext;
end;

function AuDeleteFile(const AFileName: string): Boolean;
begin
  if Assigned(AuDeleteFileHook) and AuDeleteFileHook(AFileName) then
    Exit(True);
  Result := SysUtils.DeleteFile(LongPath(AFileName));
end;

function LongPath(const Path: string): string;
var
  L: Integer;
begin
  if Pos(CUE_PATH_MARK, Path) > 0 then
  begin
    Result := CueRealFile(Path);
    if Result <> Path then
      Exit(LongPath(Result));
  end;
  Result := Path;
  L := Length(Path);
  if (L < 240) or (Path[1] = '\') and (Path[2] = '\') and (Path[3] in ['?', '.']) then Exit;
  if (Pos('/', Path) > 0) or (Pos('\.\', Path) > 0) or (Pos('\..\', Path) > 0) then Exit;
  if (Path[1] = '\') and (Path[2] = '\') then
    Result := '\\?\UNC\' + Copy(Path, 3, MaxInt)
  else if (Path[1] in ['A'..'Z', 'a'..'z']) and (Path[2] = ':') and (Path[3] = '\') then
    Result := '\\?\' + Path;
end;

end.
