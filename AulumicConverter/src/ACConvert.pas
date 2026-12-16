unit ACConvert;

{ ==============================================================================
  Aulumic Converter - ACConvert
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Converts music files into new files. No window: ConvertFile is given the
  source, the target and the options, and says what it did; ConvertAlbum does
  the same for the tracks of an album.

  The samples come from the decoders, the resampler, the bit depth stage and
  the DSD converters of Aulumic:
    file  ->  [track of a cue sheet]  ->  [mix to stereo]  ->  [resampler]
          ->  [bit depth]  ->  writer
  A stage is only there when it has something to do: a file that keeps its
  rate, its bit depth and its channels is copied sample for sample.

  What never happens:
  - The source is never written to, and a target that is the source is
    refused.
  - Nothing is written under the target's name. The sound goes into a file
    beside it with ".~." in its name; that file is decoded again and compared
    with what was written, and only then given the target's name.
  - The tags and pictures of the source go into the new file (ACTags), which
    is then read as Aulumic reads a file and compared with the source.
  - A target that is there is left alone (or, when that was asked for,
    replaced by the finished file in one step); one that is in use is
    reported and left.
  Whatever goes wrong, the temporary file is deleted.

  Channels: one or two stay as they are. More than two are mixed to stereo
  when that is asked for or when the rate changes; else they are copied -
  when the file's channels are the usual ones for their number, which is the
  only layout the new file can name. The mix is scaled down so that it cannot
  clip.

  Fewer bits than the stage in front hands out are rounded with dither.

  An album: tracks that follow each other, lie in one folder and have one
  format are read as one stream when their sound goes through the resampler
  or a DSD stage, and the stream is cut where each track ends (ACStream). The
  filters then never start anew between two tracks. Behind the last track the
  stream gets silence, which brings out what the resampler keeps back, and is
  cut at the length of the music. The resampler hands out its sound a little
  late (ResamplerDelay); that much is left out at the start of the stream,
  so the music begins and ends in the new files where it did in the old.

  Levels: where the sound is resampled or was DSD, the highest level is
  noted and the samples that do not fit are counted. When that is to be
  prevented, a stream that clipped is converted a second time, lowered by
  what its highest level was above full scale - one value for all its tracks.

  DSD:
  - A DSD file into a PCM file: converted by the DSD to PCM stage (more than
    two channels are mixed to stereo, one channel becomes two equal ones).
    The gain is DsdGainDB: at 6 dB the full level of a DSD recording is the
    full scale of the PCM file, and what lies above it is handled as above.
  - A PCM file into a DSF file: resampled to 352.8 kHz and made into a
    stereo (or mono) bit stream by the PCM to DSD converter. The full scale
    of the PCM file becomes the full level of a DSD recording.
  - A DSD file into a DSF file at the same DSD rate: its bits are copied as
    they are, every channel. At another DSD rate it goes through PCM.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, ALAudioTypes;

type
  TConvertTarget = (ctWav, ctAiff, ctFlac, ctDsf, ctApe);
  { a target file that is there already }
  TIfExists = (ieLeave, ieReplace, ieNumber);

  TConvertStatus = (
    csDone,
    csCancelled,
    csRefused,        // the request itself cannot be carried out
    csSourceFailed,   // the source cannot be opened or decoded
    csTargetExists,
    csTargetInUse,
    csWriteFailed,
    csCheckFailed);   // the new file does not decode to what was written

  TConvertOptions = record
    Target: TConvertTarget;
    SampleRate: Integer;     // PCM targets. 0: the source's (a DSD file: its rate / 32, at most 352.8 kHz)
    Bits: Integer;           // PCM targets. 0: the source's (a DSD file: 24); else 16, 24 or 32 (FLAC, APE: 16 or 24)
    FlacLevel: Integer;      // how much the FLAC writer tries: 0 .. 8
    ApeLevel: Integer;       // the level of a Monkey's Audio file: 1000 (Fast), 2000, 3000, 4000 (Extra High)
    DsdRate: Integer;        // DSF target, as a multiple of 44.1 kHz: 64, 128, 256, 512. 0: a DSD file's own, else 64
    DsdGainDB: Integer;      // a DSD file into PCM: the gain of the conversion (6: full level = full scale)
    DsdLowPass: Boolean;     // a DSD file into PCM: the filter above 30 kHz
    Stereo: Boolean;         // more than two channels: always mixed to stereo
    CopyTags: Boolean;       // the tags and pictures of the source go into the new file
    PreventClipping: Boolean; // a stream that clipped is made again, lowered by what it needs
    IfExists: TIfExists;
    Resampler: TResamplerConfig;
  end;

  TConvertResult = record
    Status: TConvertStatus;
    Message: string;         // why, when Status is not csDone
    TargetFile: string;      // the file that was made
    InRate, OutRate: Integer;         // a DSD file: its bits a second
    InChannels, OutChannels: Integer;
    InBits, OutBits: Integer;         // 1: DSD
    Frames: Int64;           // frames in the new file (DSD: bits of a channel)
    Resampled: Boolean;
    Mixed: Boolean;          // more than two channels became stereo
    Dithered: Boolean;       // rounded to fewer bits
    Clipped: Boolean;        // a sample reached full scale on the way
    DsdCopied: Boolean;      // the bits of a DSD file, as they were
    Joined: Boolean;         // converted as one stream with the tracks beside it
    PeakKnown: Boolean;
    PeakDB: Double;          // the highest level, 0 = full scale: of the stream where the level is watched, else of the file
    ClippedSamples: Int64;   // samples of the stream that did not fit
    LoweredDB: Double;       // what the stream was lowered by to prevent clipping (0 or negative)
    TagsCopied: Boolean;     // the new file has the tags of the source
    TagNote: string;         // what of the tags did not get there ('': nothing)
  end;

  TConvertResults = array of TConvertResult;

  TConvertStage = (cgConvert, cgCheck, cgTrack, cgAgain);
  { AFraction: 0 .. 1 of the stage, over all files of the call. cgTrack comes
    beside cgConvert while the sound is written: AFraction is then the number
    of the file of the call being written (0 = the first) plus how much of it
    is written (0 .. below 1) - the files of an album as one stream are
    written one after the other. cgAgain comes once, when a stream that clipped
    is converted a second time to prevent it: AFraction is then the level in dB
    it is lowered by (below 0), and cgConvert and cgTrack begin again from the
    start. False stops the conversion. }
  TConvertProgress = function(AStage: TConvertStage; AFraction: Double): Boolean of object;

function DefaultConvertOptions: TConvertOptions;
{ '.wav', '.aiff', '.flac', '.dsf', '.ape' }
function TargetExtension(ATarget: TConvertTarget): string;
{ The channel mask a file with this many channels has when nothing says what
  they are (0 for a number without a usual layout, and for one or two) }
function UsualChannelMask(AChannels: Integer): Cardinal;

{ True when the new file is there (Status csDone). ATarget is the full name
  of the new file with the extension of the target format. }
function ConvertFile(const ASource, ATarget: string; const AOptions: TConvertOptions;
  AProgress: TConvertProgress; out AResult: TConvertResult): Boolean;

{ The same for several files in the order of an album: ATargets[I] is the new
  file of ASources[I]. Tracks of one stream succeed or fail together; a track
  whose target is there already is left out and the others are still made.
  Returns the number of new files. }
function ConvertAlbum(const ASources, ATargets: array of string; const AOptions: TConvertOptions;
  AProgress: TConvertProgress; out AResults: TConvertResults): Integer;

type
  { True: stop looking }
  TStopTest = function: Boolean of object;

{ How many of ASources, from AFirst on, ConvertAlbum converts as one stream
  (1: that file on its own). The files are opened to see their formats;
  AStop is asked before each. }
function AlbumRunLength(const ASources: array of string; AFirst: Integer; const AOptions: TConvertOptions;
  AStop: TStopTest = nil): Integer;

type
  { What a source is for the question whether it joins a stream. Read once,
    by opening the file as a conversion opens it; no option changes it. }
  TStreamFacts = record
    Opens: Boolean;          // a conversion can open it
    Dsd: Boolean;
    DsdRate: Integer;        // a DSD file: its bits a second (0: not read)
    Rate: Integer;           // what its source hands out (a DSD file: the rate of its DSD stage as it is made)
    Channels: Integer;       // of the file
    OutChannels: Integer;    // a DSD file: what its DSD stage hands out
    Bits: Integer;           // what its source hands out
    CopyMask: Cardinal;      // more than two PCM channels in the usual layout of their number: that layout's mask
    Decim: array[Boolean] of Byte;   // a DSD file, without and with the 30 kHz filter: bit 0, 1, 2 set when
                                     // the DSD stage itself hands out its rate / 2, / 4, / 8
  end;

function ReadStreamFacts(const ASource: string): TStreamFacts;
{ What a source with these facts is in a stream, as a text: sources that
  follow each other in one folder (SameFolder) and have the same text are
  converted as one stream; '' for a source that is converted on its own or
  cannot be opened. AlbumRunLength decides by these functions, so whoever
  shows the albums of a list asks them and shows what the conversion does. }
function StreamKeyOf(const AFacts: TStreamFacts; const AOptions: TConvertOptions): string;
{ StreamKeyOf of the file's facts, read now }
function StreamKey(const ASource: string; const AOptions: TConvertOptions): string;
{ The same text from the chain a conversion really builds for the file }
function OpenedStreamKey(const ASource: string; const AOptions: TConvertOptions): string;
function SameFolder(const A, B: string): Boolean;

{ Files that no conversion of this program replaces, whatever the options
  say: a new file that would take the name of one gets a number. A job names
  all its sources for as long as it lives; ConvertAlbum names its own. Every
  ProtectSources needs its UnprotectSources with the same paths. }
procedure ProtectSources(const APaths: array of string);
procedure UnprotectSources(const APaths: array of string);
{ A name a conversion of this program is writing or about to write. False
  when it is held already. }
function HoldName(const AName: string): Boolean;
procedure LetGoName(const AName: string);

implementation

uses
  Windows, Math, LazUTF8, AuAudioTypes, uAudioUtils, ALReaders, ALSourceFactory, ALCueSheet, ALPcmToDsdSource,
  ALDecApe, ACWriters, ACFlacWriter, ACApeWriter, ACDsd, ACTags, ACStream;

const
  BUFFER_FRAMES = 32768;
  BUFFER_STEPS = 65536;
  TEMP_MARK = '.~.';
  MAX_NUMBERED = 9999;
  DSD_BASE_RATE = 44100;
  DSD_PCM_BITS = 24;
  DSD_PCM_MAX_RATE = 352800;
  DSD_DEFAULT_MULTIPLE = 64;
  DSD_USUAL_GAIN_DB = 6;
  { a stream lowered to prevent clipping ends this far below full scale }
  LOWER_MARGIN = 0.999;
  FOLDER_TRIES = 5;
  MSG_NO_TEMP = 'The new file could not be made.';

  MSG_SAME_FILE = 'The target is the source file.';
  MSG_WRONG_EXT = 'The name of the target does not end with %s.';
  MSG_BAD_BITS = 'A bit depth of %d is not possible.';
  MSG_BAD_RATE = 'A sample rate of %d Hz is not possible.';
  MSG_BAD_DSD_RATE = 'DSD%d is not a rate a DSF file is made in.';
  MSG_FLAC_BITS = 'A FLAC file is written with 16 or 24 bits.';
  MSG_FLAC_FORMAT = 'This rate or number of channels cannot be written as FLAC.';
  MSG_APE_BITS = 'A Monkey''s Audio file is written with 16 or 24 bits.';
  MSG_APE_LEVEL = 'A Monkey''s Audio file is written at the level Fast, Normal, High or Extra High.';
  MSG_APE_FORMAT = 'This number of channels cannot be written as Monkey''s Audio.';
  MSG_NO_MUSIC = 'Not a music file this program can read.';
  MSG_BAD_FORMAT = 'The file has a format that cannot be converted.';
  MSG_CUE_GONE = 'The cue sheet of this track was not found.';
  MSG_EXISTS = 'The target file is there already.';
  MSG_IN_USE = 'The target file is in use or cannot be replaced.';
  MSG_NO_FOLDER = 'The folder of the target cannot be made.';
  MSG_NO_NAME = 'No free name was found for the target.';
  MSG_CHECK_OPEN = 'The new file cannot be read back.';
  MSG_CHECK_FORMAT = 'The new file has another format than was written.';
  MSG_CHECK_SOUND = 'The new file does not hold the sound that was written.';
  MSG_EMPTY = 'The source gave no sound.';
  MSG_TWICE = 'Two files of this conversion would get this name.';
  MSG_CHECK_TAGS = 'The new file does not read with the tags of the source (%s).';
  NOTE_NO_TAGS = 'The tags of the source could not be read: ';

type
  EConvert = class(Exception)
    Status: TConvertStatus;
    constructor Make(AStatus: TConvertStatus; const AMsg: string);
  end;

constructor EConvert.Make(AStatus: TConvertStatus; const AMsg: string);
begin
  inherited Create(AMsg);
  Status := AStatus;
end;

function DefaultConvertOptions: TConvertOptions;
begin
  Result := Default(TConvertOptions);
  Result.Target := ctWav;
  Result.IfExists := ieLeave;
  Result.FlacLevel := FLAC_LEVEL_DEFAULT;
  Result.ApeLevel := APE_LEVEL_NORMAL;
  Result.DsdLowPass := True;
  Result.CopyTags := True;
  Result.PreventClipping := True;
  Result.DsdGainDB := DSD_USUAL_GAIN_DB;
  Result.Resampler := DefaultResamplerConfig;
end;

function TargetExtension(ATarget: TConvertTarget): string;
begin
  case ATarget of
    ctAiff: Result := '.aiff';
    ctFlac: Result := '.flac';
    ctDsf: Result := '.dsf';
    ctApe: Result := '.ape';
  else
    Result := '.wav';
  end;
end;

function UsualChannelMask(AChannels: Integer): Cardinal;
begin
  case AChannels of
    3: Result := $007;   // left, right, centre
    4: Result := $033;   // left, right, back left, back right
    5: Result := $037;   // with the centre
    6: Result := $03F;   // 5.1
    7: Result := $70F;   // 6.1: back centre, side left, side right
    8: Result := $63F;   // 7.1
  else
    Result := 0;
  end;
end;

function W(const S: string): UnicodeString;
begin
  Result := UTF8Decode(LongPath(S));
end;

function FileThere(const AName: string): Boolean;
var
  A: DWORD;
begin
  A := GetFileAttributesW(PWideChar(W(AName)));
  Result := (A <> INVALID_FILE_ATTRIBUTES) and ((A and FILE_ATTRIBUTE_DIRECTORY) = 0);
end;

procedure RemoveFile(const AName: string);
begin
  if AName <> '' then DeleteFileW(PWideChar(W(AName)));
end;

function SamePath(const A, B: string): Boolean;
begin
  Result := UTF8CompareText(ExpandFileName(A), ExpandFileName(B)) = 0;
end;

{ True when nobody else has the file open and it can be written }
function FileIsFree(const AName: string): Boolean;
var
  H: THandle;
begin
  H := CreateFileW(PWideChar(W(AName)), GENERIC_READ or GENERIC_WRITE, 0, nil, OPEN_EXISTING,
    FILE_ATTRIBUTE_NORMAL, 0);
  Result := H <> INVALID_HANDLE_VALUE;
  if Result then CloseHandle(H);
end;

{ ---- names in use, and sources that stay ---- }

type
  TKept = record
    Key: string;              // the path, expanded, in small letters
    Path: string;
    Count: Integer;
    Looked, There: Boolean;   // its identity was asked for / the file answered
    Volume, IndexHigh, IndexLow: DWORD;
  end;

var
  NameLock: TRTLCriticalSection;
  NamesHeld: TStringList = nil;
  Kept: array of TKept;

function NameKey(const AName: string): string;
begin
  Result := UTF8LowerCase(ExpandFileName(CueRealFile(AName)));
end;

function HoldName(const AName: string): Boolean;
var
  K: string;
begin
  K := NameKey(AName);
  EnterCriticalSection(NameLock);
  try
    Result := NamesHeld.IndexOf(K) < 0;
    if Result then NamesHeld.Add(K);
  finally
    LeaveCriticalSection(NameLock);
  end;
end;

procedure LetGoName(const AName: string);
var
  K: string;
  I: Integer;
begin
  if AName = '' then Exit;
  K := NameKey(AName);
  EnterCriticalSection(NameLock);
  try
    I := NamesHeld.IndexOf(K);
    if I >= 0 then NamesHeld.Delete(I);
  finally
    LeaveCriticalSection(NameLock);
  end;
end;

procedure ProtectSources(const APaths: array of string);
var
  I, J: Integer;
  K: string;
  Found: Boolean;
begin
  EnterCriticalSection(NameLock);
  try
    for I := 0 to High(APaths) do
    begin
      K := NameKey(APaths[I]);
      Found := False;
      for J := 0 to High(Kept) do
        if Kept[J].Key = K then
        begin
          Inc(Kept[J].Count);
          Found := True;
          Break;
        end;
      if not Found then
      begin
        SetLength(Kept, Length(Kept) + 1);
        Kept[High(Kept)] := Default(TKept);
        Kept[High(Kept)].Key := K;
        Kept[High(Kept)].Path := ExpandFileName(CueRealFile(APaths[I]));
        Kept[High(Kept)].Count := 1;
      end;
    end;
  finally
    LeaveCriticalSection(NameLock);
  end;
end;

procedure UnprotectSources(const APaths: array of string);
var
  I, J: Integer;
  K: string;
begin
  EnterCriticalSection(NameLock);
  try
    for I := 0 to High(APaths) do
    begin
      K := NameKey(APaths[I]);
      for J := 0 to High(Kept) do
        if Kept[J].Key = K then
        begin
          Dec(Kept[J].Count);
          if Kept[J].Count <= 0 then
          begin
            Kept[J] := Kept[High(Kept)];
            SetLength(Kept, Length(Kept) - 1);
          end;
          Break;
        end;
    end;
  finally
    LeaveCriticalSection(NameLock);
  end;
end;

{ which file a name leads to, whatever the path: the volume and the file's
  number on it. False when the file cannot be asked. }
function FileIdentity(const AName: string; out AVolume, AHigh, ALow: DWORD): Boolean;
var
  H: THandle;
  Info: TByHandleFileInformation;
begin
  AVolume := 0;
  AHigh := 0;
  ALow := 0;
  H := CreateFileW(PWideChar(W(AName)), 0, FILE_SHARE_READ or FILE_SHARE_WRITE or FILE_SHARE_DELETE, nil,
    OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, 0);
  if H = INVALID_HANDLE_VALUE then Exit(False);
  try
    Info := Default(TByHandleFileInformation);
    Result := GetFileInformationByHandle(H, Info);
    if Result then
    begin
      AVolume := Info.dwVolumeSerialNumber;
      AHigh := Info.nFileIndexHigh;
      ALow := Info.nFileIndexLow;
    end;
  finally
    CloseHandle(H);
  end;
end;

{ True when AName is one of the protected sources: by its path, or - a
  subst drive, a share against a mapped drive, a link - as the same file.
  The sources are asked for their identity once, here, and not when they are
  named: naming them must not wake a drive. }
function IsProtectedSource(const AName: string): Boolean;
var
  K, Path: string;
  I: Integer;
  V, Hi, Lo, SV, SHi, SLo: DWORD;
  Mine, Looked, There: Boolean;
begin
  Result := False;
  K := NameKey(AName);
  EnterCriticalSection(NameLock);
  try
    for I := 0 to High(Kept) do
      if Kept[I].Key = K then Exit(True);
  finally
    LeaveCriticalSection(NameLock);
  end;
  Mine := FileIdentity(AName, V, Hi, Lo);
  if not Mine then Exit;
  I := 0;
  repeat
    EnterCriticalSection(NameLock);
    try
      if I > High(Kept) then Exit;
      Path := Kept[I].Path;
      Looked := Kept[I].Looked;
      There := Kept[I].There;
      SV := Kept[I].Volume;
      SHi := Kept[I].IndexHigh;
      SLo := Kept[I].IndexLow;
    finally
      LeaveCriticalSection(NameLock);
    end;
    if not Looked then
    begin
      There := FileIdentity(Path, SV, SHi, SLo);
      EnterCriticalSection(NameLock);
      try
        if (I <= High(Kept)) and (Kept[I].Path = Path) then
        begin
          Kept[I].Looked := True;
          Kept[I].There := There;
          Kept[I].Volume := SV;
          Kept[I].IndexHigh := SHi;
          Kept[I].IndexLow := SLo;
        end;
      finally
        LeaveCriticalSection(NameLock);
      end;
    end;
    if There and (SV = V) and (SHi = Hi) and (SLo = Lo) then Exit(True);
    Inc(I);
  until False;
end;

{ "Name.wav" -> "Name (2).wav", "Name (3).wav" ... : the first that no file
  has and no conversion holds. The name is held on return. }
function NumberedName(const AName: string): string;
var
  Base, Ext: string;
  N: Integer;
begin
  Ext := ExtractFileExt(AName);
  Base := Copy(AName, 1, Length(AName) - Length(Ext));
  for N := 2 to MAX_NUMBERED do
  begin
    Result := Format('%s (%d)%s', [Base, N, Ext]);
    if (not FileThere(Result)) and HoldName(Result) then Exit;
  end;
  raise EConvert.Make(csWriteFailed, MSG_NO_NAME);
end;

{ A name beside the target that no file has and no conversion holds:
  "Name.~.tmp.wav". The name is held on return. }
function TempNameFor(const ATarget: string): string;
var
  Base, Ext: string;
  N: Integer;
begin
  Ext := ExtractFileExt(ATarget);
  Base := Copy(ATarget, 1, Length(ATarget) - Length(Ext));
  Result := Base + TEMP_MARK + 'tmp' + Ext;
  N := 1;
  while FileThere(Result) or not HoldName(Result) do
  begin
    Inc(N);
    if N > MAX_NUMBERED then raise EConvert.Make(csWriteFailed, MSG_NO_NAME);
    Result := Format('%s%stmp%d%s', [Base, TEMP_MARK, N, Ext]);
  end;
end;

{ The new file under its temporary name. The folder is made only now, when
  the source is open. }
function CreateTempFile(const ATemp: string): TFileStream;
var
  Dir: string;
  Tries: Integer;
  H: THandle;
begin
  Dir := ExtractFilePath(ATemp);
  { another thread may be making a folder of the same path at this moment:
    its folder then is there, and the next try goes on below it }
  Tries := 0;
  while not ForceDirectories(Dir) and not DirectoryExists(Dir) do
  begin
    Inc(Tries);
    if Tries >= FOLDER_TRIES then raise EConvert.Make(csWriteFailed, MSG_NO_FOLDER);
    Sleep(10);
  end;
  { made new: a file of that name which another program put there in the
    meantime is not written over }
  H := CreateFileW(PWideChar(W(ATemp)), GENERIC_WRITE, 0, nil, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, 0);
  if H = INVALID_HANDLE_VALUE then
    raise EConvert.Make(csWriteFailed, MSG_NO_TEMP + ' ' + SysErrorMessage(GetLastError));
  CloseHandle(H);
  Result := TFileStream.Create(LongPath(ATemp), fmOpenReadWrite or fmShareDenyWrite);
end;

function SameRoles(const A, B: TChannelRoles): Boolean;
var
  I: Integer;
begin
  Result := Length(A) = Length(B);
  if Result then
    for I := 0 to High(A) do
      if A[I] <> B[I] then Exit(False);
end;

type
  { where the progress of a part of the work lies in the whole }
  TTell = record
    Proc: TConvertProgress;
    Base, Span: Double;
  end;

function Told(const ATell: TTell; AStage: TConvertStage; AFraction: Double): Boolean;
begin
  Result := True;
  if Assigned(ATell.Proc) then
    Result := ATell.Proc(AStage, ATell.Base + EnsureRange(AFraction, 0.0, 1.0) * ATell.Span);
end;

{ The file of the call being written (ATrack) and how much of it is }
function ToldTrack(const ATell: TTell; ATrack: Integer; AFraction: Double): Boolean;
begin
  Result := True;
  if Assigned(ATell.Proc) then
    Result := ATell.Proc(cgTrack, ATrack + EnsureRange(AFraction, 0.0, 0.999));
end;

type
  { what the stages of one track hand out, before the tracks are joined }
  TTrackFormat = record
    Rate, Channels, Bits: Integer;
    FromDsd: Boolean;
    WantRate: Integer;       // the PCM rate the chain ends at
    Mask: Cardinal;          // the channel mask of the new file
    Level: Boolean;          // the chain has a place where the level is watched
  end;

function SameFormat(const A, B: TTrackFormat): Boolean;
begin
  Result := (A.Rate = B.Rate) and (A.Channels = B.Channels) and (A.Bits = B.Bits) and
    (A.FromDsd = B.FromDsd) and (A.WantRate = B.WantRate) and (A.Mask = B.Mask) and (A.Level = B.Level);
end;

{ The stages of one track: the file, its part of a cue sheet, DSD made into
  PCM, the mix to stereo. Fills the fields of ARes that are about the source.
  AToDsd > 0: the chain will end in the PCM to DSD converter at that multiple
  of 44.1 kHz. }
function OpenTrack(const ASource: string; const AOpt: TConvertOptions; AToDsd: Integer;
  var ARes: TConvertResult; out AFormat: TTrackFormat): TAudioSource;
var
  Src: TAudioSource;
  Sheet: TCueSheet;
  CueFile, CueTrack: Integer;
  Roles: TChannelRoles;
  Usual: Cardinal;
begin
  AFormat := Default(TTrackFormat);
  CueFile := -1;
  CueTrack := -1;
  Roles := nil;
  AFormat.FromDsd := IsDSDFile(ASource);
  if IsCuePath(ASource) and not CueTrackOf(ASource, Sheet, CueFile, CueTrack) then
    raise EConvert.Make(csSourceFailed, MSG_CUE_GONE);

  Src := nil;
  try
    if AFormat.FromDsd then
    begin
      ARes.InChannels := DsdFileChannels(ASource);
      if ARes.InChannels < 1 then raise EConvert.Make(csSourceFailed, MSG_NO_MUSIC);
      { bit streams cannot be added: more than two channels are converted
        one by one and mixed }
      if ARes.InChannels > 2 then Src := TDsdMixSource.Create(ASource, AOpt.DsdLowPass)
      else Src := TDsdToPcmSource.Create(ASource, 0, AOpt.DsdLowPass);
      { at 0 dB nothing is cut off here; the gain comes behind, where the
        level is watched }
      Src.SetDSDGain(0);
      ARes.Mixed := ARes.InChannels > 2;
      ARes.InRate := Integer(Src.GetSampleRate) * 32;
      ARes.InBits := 1;
    end
    else
    begin
      Src := CreatePcmFileSource(ASource);
      if Src = nil then raise EConvert.Make(csSourceFailed, MSG_NO_MUSIC);
      ARes.InRate := Src.GetSampleRate;
      ARes.InChannels := Src.GetChannels;
      ARes.InBits := Src.GetBitsPerSample;
      Roles := Src.ChannelRoles;
    end;
    if (Src.GetSampleRate = 0) or (Src.GetSampleRate > MAX_SOURCE_RATE) or
       (not (Src.GetBitsPerSample in [16, 24, 32])) or (Src.GetChannels < 1) then
      raise EConvert.Make(csSourceFailed, MSG_BAD_FORMAT);

    if CueTrack >= 0 then
      Src := TCueWindowSource.Create(Src, Sheet.Files[CueFile].Tracks[CueTrack].StartFrames,
        Sheet.Files[CueFile].Tracks[CueTrack].EndFrames);

    { the rate the chain ends at }
    if AToDsd > 0 then AFormat.WantRate := PCM_TO_DSD_INPUT_RATE
    else if AOpt.SampleRate > 0 then AFormat.WantRate := AOpt.SampleRate
    else if AFormat.FromDsd and (Src.GetSampleRate > DSD_PCM_MAX_RATE) then AFormat.WantRate := DSD_PCM_MAX_RATE
    else AFormat.WantRate := Src.GetSampleRate;
    { a lower rate comes straight from the DSD filter where that alone keeps
      it free of aliasing }
    if AFormat.FromDsd and (AFormat.WantRate < Integer(Src.GetSampleRate)) then
      TDsdToPcmSource(Src).SetOutputRate(Cardinal(AFormat.WantRate));
    ARes.Resampled := AFormat.WantRate <> Integer(Src.GetSampleRate);

    if (not AFormat.FromDsd) and (ARes.InChannels > 2) then
    begin
      Usual := UsualChannelMask(ARes.InChannels);
      { copied only when the new file can say what the channels are }
      { (a Monkey's Audio file of this program has one or two channels) }
      ARes.Mixed := (AToDsd > 0) or AOpt.Stereo or (AOpt.Target = ctApe) or ARes.Resampled or (Usual = 0) or
        ((Roles <> nil) and not SameRoles(Roles, RolesOfChannelMask(Usual, ARes.InChannels)));
      if ARes.Mixed then Src := TDownmixSource.Create(Src)
      else AFormat.Mask := Usual;
    end;
    ARes.OutChannels := Src.GetChannels;
    AFormat.Rate := Src.GetSampleRate;
    AFormat.Channels := Src.GetChannels;
    AFormat.Bits := Src.GetBitsPerSample;
    AFormat.Level := ARes.Resampled or AFormat.FromDsd or (AToDsd > 0);
  except
    Src.Free;
    raise;
  end;
  Result := Src;
end;

{ The stages behind the tracks: resampler, level, bit depth, and the PCM to
  DSD converter when AToDsd > 0. Takes ASrc over. ARes: the result of a track
  of the stream; its fields about the new file are filled. ALevel (nil when
  the format has no place for it) must live as long as the chain. }
function FinishChain(ASrc: TAudioSource; const AFormat: TTrackFormat; const AOpt: TConvertOptions;
  AToDsd: Integer; ALevel: TLevel; var ARes: TConvertResult): TAudioSource;
var
  Src: TAudioSource;
  Res: TResamplerSource;
  Hook: TResamplerFloatDSPProc;
  Narrow: Boolean;
begin
  Src := ASrc;
  Hook := nil;
  if ALevel <> nil then Hook := @ALevel.Hook;
  try
    if AToDsd > 0 then
    begin
      { a stream of one channel is doubled between the resampler and the
        converter, which then gets rounded samples: nothing above full scale }
      Narrow := ARes.Resampled and (Src.GetChannels = 1);
      if ALevel <> nil then
      begin
        if Narrow then ALevel.SetTarget(False, 1.0)
        else ALevel.SetTarget(True, PCM_TO_DSD_ROOM);
      end;
      if ARes.Resampled then
      begin
        Res := TResamplerSource.Create(Src, AFormat.WantRate, AOpt.Resampler);
        Src := Res;
        Res.OnFloatDSP := Hook;
      end;
      { the converter is a stereo one; of a file with one channel, one of
        its two equal streams is written }
      if Src.GetChannels = 1 then Src := TMonoToStereoSource.Create(Src);
      Src := TPcmToDsdSource.Create(Src, AToDsd, Hook);
      if ARes.InChannels = 1 then ARes.OutChannels := 1 else ARes.OutChannels := 2;
      ARes.OutRate := DSD_BASE_RATE * AToDsd;
      ARes.OutBits := 1;
    end
    else
    begin
      ARes.OutRate := AFormat.WantRate;
      ARes.OutBits := AOpt.Bits;
      if ARes.OutBits = 0 then
      begin
        if AFormat.FromDsd then ARes.OutBits := DSD_PCM_BITS else ARes.OutBits := ARes.InBits;
      end;
      { a FLAC or Monkey's Audio file of this program has 16 or 24 bits }
      if (AOpt.Target in [ctFlac, ctApe]) and (ARes.OutBits = 32) then ARes.OutBits := 24;

      if ARes.Resampled then
      begin
        Res := TResamplerSource.Create(Src, ARes.OutRate, AOpt.Resampler);
        Src := Res;
        Res.SetTargetBitDepth(ARes.OutBits);
        Res.OnFloatDSP := Hook;
        ARes.Dithered := ARes.OutBits < 32;
      end
      else
      begin
        if ALevel <> nil then Src := TLevelSource.Create(Src, ALevel);
        if Src.GetBitsPerSample <> ARes.OutBits then
        begin
          ARes.Dithered := ARes.OutBits < Src.GetBitsPerSample;
          Src := TBitDepthConverterSource.Create(Src, ARes.OutBits);
        end;
      end;

      if (Integer(Src.GetSampleRate) <> ARes.OutRate) or (Src.GetBitsPerSample <> ARes.OutBits) then
        raise EConvert.Make(csSourceFailed, MSG_BAD_FORMAT);
      if (AOpt.Target = ctFlac) and ((ARes.OutChannels > FLAC_MAX_CHANNELS) or (ARes.OutRate > 1048575)) then
        raise EConvert.Make(csRefused, MSG_FLAC_FORMAT);
      if (AOpt.Target = ctApe) and (ARes.OutChannels > 2) then
        raise EConvert.Make(csRefused, MSG_APE_FORMAT);
    end;
  except
    Src.Free;
    raise;
  end;
  Result := Src;
end;

{ The tags of the source for the new file. Whatever goes wrong here costs the
  tags, not the conversion: ARes says so. }
procedure ReadTags(const ASource: string; const AOpt: TConvertOptions; ALevelKept: Boolean;
  var ARes: TConvertResult; out ATags: TNewTags);
var
  Kind: TTagTarget;
begin
  ATags := Default(TNewTags);
  if not AOpt.CopyTags then Exit;
  case AOpt.Target of
    ctFlac: Kind := ttVorbis;
    ctApe: Kind := ttApe;
  else
    Kind := ttId3;
  end;
  try
    BuildTags(ASource, Kind, ALevelKept, FLAC_VENDOR, ATags);
    ARes.TagNote := ATags.Note;
  except
    on E: Exception do
    begin
      ATags := Default(TNewTags);
      ARes.TagNote := NOTE_NO_TAGS + E.Message;
    end;
  end;
end;

{ The new file must read with the tags it was given }
procedure CheckNewTags(const AFile: string; const ATags: TNewTags; var ARes: TConvertResult);
var
  What: string;
begin
  if not ATags.Present then Exit;
  if not TagsAsExpected(AFile, ATags, What) then
    raise EConvert.Make(csCheckFailed, Format(MSG_CHECK_TAGS, [What]));
  ARes.TagsCopied := True;
end;

{ Decodes AFile again: it must have the format and hold the bytes of sound
  that were written. }
procedure CheckNewFile(const AFile: string; const ARes: TConvertResult; ABytes: Int64; AHash: QWord;
  const ATell: TTell);
var
  Src: TAudioSource;
  Buf: array of Byte;
  Got, FrameBytes: Integer;
  Total: Int64;
  Hash: QWord;
begin
  Src := nil;
  try
    try
      Src := CreatePcmFileSource(AFile);
    except
      on E: Exception do raise EConvert.Make(csCheckFailed, MSG_CHECK_OPEN + ' ' + E.Message);
    end;
    if Src = nil then raise EConvert.Make(csCheckFailed, MSG_CHECK_OPEN);
    if (Integer(Src.GetSampleRate) <> ARes.OutRate) or (Src.GetChannels <> ARes.OutChannels) or
       (Src.GetBitsPerSample <> ARes.OutBits) then
      raise EConvert.Make(csCheckFailed, MSG_CHECK_FORMAT);
    FrameBytes := ARes.OutChannels * (ARes.OutBits div 8);
    Buf := nil;
    SetLength(Buf, BUFFER_FRAMES * FrameBytes);
    Total := 0;
    Hash := FNV_START;
    repeat
      try
        Got := Src.ReadData(@Buf[0], Length(Buf));
      except
        on E: Exception do raise EConvert.Make(csCheckFailed, MSG_CHECK_OPEN + ' ' + E.Message);
      end;
      if Got <= 0 then Break;
      Hash := HashBytes(Hash, @Buf[0], Got);
      Inc(Total, Got);
      { more than was written cannot become right again }
      if Total > ABytes then Break;
      if (ABytes > 0) and not Told(ATell, cgCheck, Total / ABytes) then
        raise EConvert.Make(csCancelled, '');
    until False;
    if (Total <> ABytes) or (Hash <> AHash) then
      raise EConvert.Make(csCheckFailed, MSG_CHECK_SOUND);
  finally
    Src.Free;
  end;
end;

{ The same for a DSF file: its bits must be the ones that were written. }
procedure CheckNewDsf(const AFile: string; const ARes: TConvertResult; ABytes: Int64; AHash: QWord;
  const ATell: TTell);
var
  Steps: TDsdFileSteps;
  Buf: array of Byte;
  Got: Integer;
  Total: Int64;
  Hash: QWord;
begin
  Steps := nil;
  try
    try
      Steps := TDsdFileSteps.Create(AFile);
    except
      on E: Exception do raise EConvert.Make(csCheckFailed, MSG_CHECK_OPEN + ' ' + E.Message);
    end;
    if (Steps.DsdRate <> ARes.OutRate) or (Steps.Channels <> ARes.OutChannels) then
      raise EConvert.Make(csCheckFailed, MSG_CHECK_FORMAT);
    Buf := nil;
    SetLength(Buf, BUFFER_STEPS * Steps.Channels);
    Total := 0;
    Hash := FNV_START;
    repeat
      try
        Got := Steps.Read(@Buf[0], BUFFER_STEPS) * Steps.Channels;
      except
        on E: Exception do raise EConvert.Make(csCheckFailed, MSG_CHECK_OPEN + ' ' + E.Message);
      end;
      if Got <= 0 then Break;
      Hash := HashBytes(Hash, @Buf[0], Got);
      Inc(Total, Got);
      if Total > ABytes then Break;
      if (ABytes > 0) and not Told(ATell, cgCheck, Total / ABytes) then
        raise EConvert.Make(csCancelled, '');
    until False;
    if (Total <> ABytes) or (Hash <> AHash) then
      raise EConvert.Make(csCheckFailed, MSG_CHECK_SOUND);
  finally
    Steps.Free;
  end;
end;

type
  TTrack = record
    Source, Target, Temp: string;
    Write: Boolean;          // a new file is made for it
    Res: TConvertResult;
    Tags: TNewTags;
    Bytes: Int64;            // what its writer was given
    Hash: QWord;
    Peak: Double;            // the highest sample written, 1 = full scale
  end;
  PTrack = ^TTrack;
  TTracks = array of TTrack;

function LevelDB(ALevel: Double): Double;
begin
  if ALevel <= 1e-10 then Result := -200.0
  else Result := 20.0 * Log10(ALevel);
end;

{ the highest of ASamples samples of ABits bits, 1 = full scale }
function PeakOfInts(P: PByte; ASamples, ABits: Integer): Double;
var
  I, V, Top: Integer;
begin
  Top := 0;
  case ABits of
    16:
      for I := 0 to ASamples - 1 do
      begin
        V := Abs(Integer(PSmallInt(P)[I]));
        if V > Top then Top := V;
      end;
    24:
      for I := 0 to ASamples - 1 do
      begin
        V := P[0] or (P[1] shl 8) or (ShortInt(P[2]) * 65536);
        if V < 0 then V := -(V + 1);
        if V > Top then Top := V;
        Inc(P, 3);
      end;
  else
    for I := 0 to ASamples - 1 do
    begin
      V := PInteger(P)[I];
      if V < 0 then V := -(V + 1);
      if V > Top then Top := V;
    end;
  end;
  case ABits of
    16: Result := Top / 32768.0;
    24: Result := Top / 8388608.0;
  else
    Result := Top / 2147483648.0;
  end;
end;

{ True when the bits of a DSD file go into the DSF file as they are }
function IsDsdCopy(const ASource: string; const AOpt: TConvertOptions): Boolean;
var
  S: TDsdFileSteps;
begin
  Result := False;
  if (AOpt.Target <> ctDsf) or not IsDSDFile(ASource) then Exit;
  if AOpt.DsdRate = 0 then Exit(True);
  try
    S := TDsdFileSteps.Create(ASource);
    try
      Result := Int64(AOpt.DsdRate) * DSD_BASE_RATE = S.DsdRate;
    finally
      S.Free;
    end;
  except
    Result := False;
  end;
end;

function DsdMultiple(const AOpt: TConvertOptions): Integer;
begin
  Result := 0;
  if AOpt.Target <> ctDsf then Exit;
  Result := AOpt.DsdRate;
  if Result = 0 then Result := DSD_DEFAULT_MULTIPLE;
end;

{ The tracks AFirst .. AFirst + ACount - 1 as one stream, each track that is
  to be written into its temporary file. ALower: a gain on top of what the
  options ask for. APeak, AClipped, ALimit: the highest level of the stream
  (1 = full scale), the samples that did not fit, and the level from which
  they do not. Raises EConvert; the caller removes the temporary files. }
procedure ExecRun(var T: TTracks; AFirst, ACount: Integer; const AOpt: TConvertOptions; ALower: Double;
  const ATell: TTell; out APeak: Double; out AClipped: Int64; out ALimit: Double);
var
  Join, JoinRef: TJoinedSource;
  Chain, Taken: TAudioSource;
  Steps: TDsdSteps;
  Level: TLevel;
  Writer: TPcmWriter;
  Stream: TFileStream;
  Buf: array of Byte;
  Format, Other: TTrackFormat;
  Common: TConvertResult;
  Durations: array of Double;
  ToDsd, K, I, Got, P, UnitBytes, PerFrame: Integer;
  EndRate, UnitsOut, Room, Edge, Skip, TrackStart, TrackUnits: Int64;
  Done, Known, Copied, IsDsf, Clip: Boolean;
  Gain, Fraction: Double;
  Status: TConvertStatus;
  Msg: string;

  { the unit of the stream at which track AIndex ends }
  function Bound(AIndex: Integer): Int64;
  begin
    Result := ((JoinRef.EndOf(AIndex) * EndRate + Format.Rate - 1) div Format.Rate) * PerFrame;
  end;

  procedure StartTrack(AIndex: Integer);
  var
    Tr: PTrack;
    Expected, ExpectedFrames: Int64;
    LevelKept: Boolean;
  begin
    Tr := @T[AFirst + AIndex];
    Tr^.Peak := 0;
    { where the track begins in what is written, and about how long it is:
      for how much of it is written }
    TrackStart := UnitsOut;
    TrackUnits := Round(Durations[AIndex] * EndRate) * PerFrame;
    if not Tr^.Write then Exit;
    { the level is another one after a mix, for sound that was or becomes
      DSD, and when it was lowered }
    LevelKept := Copied or ((not IsDsf) and (not Tr^.Res.Mixed) and (not Format.FromDsd) and (ALower = 1.0));
    ReadTags(Tr^.Source, AOpt, LevelKept, Tr^.Res, Tr^.Tags);
    try
      Stream := CreateTempFile(Tr^.Temp);
      if IsDsf then
        Writer := TDsfWriter.Create(Stream, Steps.DsdRate, Steps.Channels, Steps.ChannelType)
      else
      begin
        Expected := Round(Durations[AIndex] * Common.OutRate) * UnitBytes;
        if Expected <= 0 then Expected := -1;
        { in frames, for the writers that lay out a table; -1 stays -1 }
        if Expected > 0 then ExpectedFrames := Expected div UnitBytes else ExpectedFrames := -1;
        case AOpt.Target of
          ctAiff: Writer := TAiffWriter.Create(Stream, Common.OutRate, Common.OutChannels, Common.OutBits, Format.Mask);
          ctFlac: Writer := TFlacWriter.CreateTagged(Stream, Common.OutRate, Common.OutChannels, Common.OutBits,
            AOpt.FlacLevel, ExpectedFrames, Tr^.Tags.Comment, Tr^.Tags.Pictures);
          ctApe: Writer := TApeWriter.Create(Stream, Common.OutRate, Common.OutChannels, Common.OutBits,
            AOpt.ApeLevel, ExpectedFrames);
        else
          Writer := TWavWriter.Create(Stream, Common.OutRate, Common.OutChannels, Common.OutBits, Format.Mask,
            Expected);
        end;
      end;
      if Tr^.Tags.Present and (AOpt.Target = ctApe) then TApeWriter(Writer).SetApeTag(Tr^.Tags.Comment)
      else if Tr^.Tags.Present and (AOpt.Target <> ctFlac) then Writer.SetId3Tag(Tr^.Tags.Comment);
    except
      on E: EConvert do raise;
      on E: Exception do raise EConvert.Make(csWriteFailed, E.Message);
    end;
  end;

  procedure EndTrack(AIndex: Integer);
  var
    Tr: PTrack;
  begin
    if Writer = nil then Exit;
    Tr := @T[AFirst + AIndex];
    if Writer.SoundBytes = 0 then raise EConvert.Make(csSourceFailed, MSG_EMPTY);
    try
      Writer.Finish;
    except
      on E: Exception do raise EConvert.Make(csWriteFailed, E.Message);
    end;
    Tr^.Bytes := Writer.SoundBytes;
    Tr^.Hash := Writer.Hash;
    if IsDsf then Tr^.Res.Frames := (Tr^.Bytes div UnitBytes) * 8
    else Tr^.Res.Frames := Tr^.Bytes div UnitBytes;
    FreeAndNil(Writer);
    FreeAndNil(Stream);
  end;

  procedure PutUnits(AIndex: Integer; AData: PByte; AUnits: Integer);
  var
    Tr: PTrack;
    Top: Double;
  begin
    if Writer = nil then Exit;
    try
      Writer.Write(AData, AUnits * UnitBytes);
    except
      on E: Exception do raise EConvert.Make(csWriteFailed, E.Message);
    end;
    if (Level = nil) and not IsDsf then
    begin
      Tr := @T[AFirst + AIndex];
      Top := PeakOfInts(AData, AUnits * Common.OutChannels, Common.OutBits);
      if Top > Tr^.Peak then Tr^.Peak := Top;
    end;
  end;

begin
  APeak := 0;
  AClipped := 0;
  ALimit := 1.0;
  Join := nil;
  JoinRef := nil;
  Chain := nil;
  Steps := nil;
  Level := nil;
  Writer := nil;
  Stream := nil;
  Durations := nil;
  SetLength(Durations, ACount);
  IsDsf := AOpt.Target = ctDsf;
  ToDsd := DsdMultiple(AOpt);
  for I := AFirst to AFirst + ACount - 1 do
  begin
    Status := T[I].Res.Status;
    Msg := T[I].Res.Message;
    T[I].Res := Default(TConvertResult);
    if not T[I].Write then
    begin
      T[I].Res.Status := Status;
      T[I].Res.Message := Msg;
    end;
  end;
  Copied := (ACount = 1) and IsDsdCopy(T[AFirst].Source, AOpt);
  try
    { the stream }
    try
      if Copied then
      begin
        Steps := TDsdFileSteps.Create(T[AFirst].Source);
        T[AFirst].Res.InRate := Steps.DsdRate;
        T[AFirst].Res.OutRate := Steps.DsdRate;
        T[AFirst].Res.InChannels := Steps.Channels;
        T[AFirst].Res.OutChannels := Steps.Channels;
        T[AFirst].Res.InBits := 1;
        T[AFirst].Res.OutBits := 1;
        T[AFirst].Res.DsdCopied := True;
        Common := T[AFirst].Res;
        Format := Default(TTrackFormat);
      end
      else
      begin
        Join := TJoinedSource.Create;
        for I := 0 to ACount - 1 do
        begin
          Taken := OpenTrack(T[AFirst + I].Source, AOpt, ToDsd, T[AFirst + I].Res, Other);
          if I = 0 then Format := Other
          else if not SameFormat(Format, Other) then
          begin
            Taken.Free;
            raise EConvert.Make(csSourceFailed, MSG_BAD_FORMAT);
          end;
          Durations[I] := Taken.GetDuration;
          Join.Add(Taken);
        end;
        Common := T[AFirst].Res;
        if Format.Level then
        begin
          Gain := ALower;
          if Format.FromDsd then Gain := Gain * Power(10.0, AOpt.DsdGainDB / 20.0);
          Level := TLevel.Create(Gain);
        end;
        { the resampler keeps its last outputs back for a track that may
          follow: silence brings them out, and the stream is cut where the
          music ends }
        if Common.Resampled then Join.TailFrames := Format.Rate;
        JoinRef := Join;
        Taken := Join;
        Join := nil;
        Chain := FinishChain(Taken, Format, AOpt, ToDsd, Level, Common);
        if IsDsf then
        begin
          Taken := Chain;
          Chain := nil;
          Steps := TDopSteps.Create(Taken, Common.InChannels = 1);
        end;
        for I := AFirst to AFirst + ACount - 1 do
        begin
          T[I].Res.OutRate := Common.OutRate;
          T[I].Res.OutBits := Common.OutBits;
          T[I].Res.OutChannels := Common.OutChannels;
          T[I].Res.Dithered := Common.Dithered;
        end;
      end;
    except
      on E: EConvert do raise;
      on E: EDsdLayout do raise EConvert.Make(csRefused, E.Message);
      on E: Exception do raise EConvert.Make(csSourceFailed, E.Message);
    end;

    if IsDsf then
    begin
      UnitBytes := Steps.Channels;
      PerFrame := ToDsd div 64;
      EndRate := PCM_TO_DSD_INPUT_RATE;
      Got := BUFFER_STEPS * UnitBytes;
    end
    else
    begin
      UnitBytes := Common.OutChannels * (Common.OutBits div 8);
      PerFrame := 1;
      EndRate := Common.OutRate;
      Got := BUFFER_FRAMES * UnitBytes;
    end;
    Buf := nil;
    SetLength(Buf, Got);

    { read as one stream, cut where each track ends }
    Skip := 0;
    if (JoinRef <> nil) and Common.Resampled then
      Skip := Int64(ResamplerDelay(Format.Rate, Format.WantRate, AOpt.Resampler)) * PerFrame;
    K := 0;
    UnitsOut := 0;
    Edge := 0;
    Done := False;
    StartTrack(K);
    repeat
      try
        if Steps <> nil then Got := Steps.Read(@Buf[0], BUFFER_STEPS)
        else Got := Chain.ReadData(@Buf[0], BUFFER_FRAMES * UnitBytes) div UnitBytes;
      except
        on E: Exception do raise EConvert.Make(csSourceFailed, E.Message);
      end;
      if Got <= 0 then Break;
      P := 0;
      if Skip > 0 then
      begin
        if Skip < Got then P := Integer(Skip) else P := Got;
        Dec(Skip, P);
      end;
      while P < Got do
      begin
        Room := Got - P;
        Known := (JoinRef <> nil) and (JoinRef.EndOf(K) >= 0);
        if Known then
        begin
          Edge := Bound(K);
          if Edge - UnitsOut < Room then Room := Edge - UnitsOut;
        end;
        if Room > 0 then
        begin
          PutUnits(K, @Buf[P * UnitBytes], Integer(Room));
          Inc(P, Room);
          Inc(UnitsOut, Room);
        end;
        if Known and (UnitsOut >= Edge) then
        begin
          EndTrack(K);
          if K = ACount - 1 then
          begin
            Done := True;
            Break;
          end;
          Inc(K);
          StartTrack(K);
        end;
      end;
      if Steps <> nil then Fraction := Steps.Progress else Fraction := Chain.GetProgress;
      if not Told(ATell, cgConvert, Fraction) then raise EConvert.Make(csCancelled, '');
      if TrackUnits > 0 then Fraction := (UnitsOut - TrackStart) / TrackUnits else Fraction := 0;
      if not ToldTrack(ATell, AFirst + K, Fraction) then raise EConvert.Make(csCancelled, '');
    until Done;
    if not Done then
    begin
      EndTrack(K);
      { the stream ended before the last track began }
      if K < ACount - 1 then raise EConvert.Make(csSourceFailed, MSG_EMPTY);
    end;

    if Steps <> nil then Clip := Steps.Clipped else Clip := Chain.CheckClipping;
    if Level <> nil then
    begin
      APeak := Level.Peak;
      AClipped := Level.ClippedSamples;
      ALimit := Level.Limit;
    end;
    for I := AFirst to AFirst + ACount - 1 do
    begin
      T[I].Res.Clipped := Clip or (AClipped > 0);
      T[I].Res.ClippedSamples := AClipped;
      T[I].Res.Joined := ACount > 1;
      if Level <> nil then
      begin
        T[I].Res.PeakKnown := True;
        T[I].Res.PeakDB := LevelDB(APeak);
      end
      else if not IsDsf then
      begin
        T[I].Res.PeakKnown := True;
        T[I].Res.PeakDB := LevelDB(T[I].Peak);
      end;
    end;
  finally
    Writer.Free;
    Stream.Free;
    Steps.Free;
    Chain.Free;
    Join.Free;
    Level.Free;
  end;
end;

{ One run: converted (a second time at a lower level when it clipped and that
  is to be prevented), each new file read back, then given its name. False
  when it was cancelled. }
function DoRun(var T: TTracks; AFirst, ACount: Integer; const AOpt: TConvertOptions; const ATell: TTell): Boolean;
var
  I, Pass, Written, Nr: Integer;
  Lower, Peak, Limit: Double;
  Clipped: Int64;
  Flags: DWORD;
  Tell: TTell;

  procedure RemoveTemps;
  var
    J: Integer;
  begin
    for J := AFirst to AFirst + ACount - 1 do
      if T[J].Write and (T[J].Res.TargetFile = '') then RemoveFile(T[J].Temp);
  end;

  procedure FailAll(AStatus: TConvertStatus; const AMsg: string);
  var
    J: Integer;
  begin
    for J := AFirst to AFirst + ACount - 1 do
      if T[J].Write then
      begin
        T[J].Res.Status := AStatus;
        T[J].Res.Message := AMsg;
      end;
  end;

begin
  Result := True;
  Lower := 1.0;
  Written := 0;
  for I := AFirst to AFirst + ACount - 1 do
    if T[I].Write then Inc(Written);
  try
    try
      for Pass := 1 to 2 do
      begin
        ExecRun(T, AFirst, ACount, AOpt, Lower, ATell, Peak, Clipped, Limit);
        if (Pass = 2) or (not AOpt.PreventClipping) or (Clipped = 0) or (Peak <= Limit) then Break;
        RemoveTemps;
        Lower := (Limit / Peak) * LOWER_MARGIN;
        { told as it is, not as a share of the work }
        if Assigned(ATell.Proc) then ATell.Proc(cgAgain, LevelDB(Lower));
      end;
      if Lower <> 1.0 then
        for I := AFirst to AFirst + ACount - 1 do T[I].Res.LoweredDB := LevelDB(Lower);

      { read back }
      Nr := 0;
      for I := AFirst to AFirst + ACount - 1 do
        if T[I].Write then
        begin
          Tell := ATell;
          Tell.Base := ATell.Base + ATell.Span * Nr / Written;
          Tell.Span := ATell.Span / Written;
          Inc(Nr);
          if AOpt.Target = ctDsf then CheckNewDsf(T[I].Temp, T[I].Res, T[I].Bytes, T[I].Hash, Tell)
          else CheckNewFile(T[I].Temp, T[I].Res, T[I].Bytes, T[I].Hash, Tell);
          CheckNewTags(T[I].Temp, T[I].Tags, T[I].Res);
        end;

      { given their names }
      Flags := 0;
      if AOpt.IfExists = ieReplace then Flags := MOVEFILE_REPLACE_EXISTING;
      for I := AFirst to AFirst + ACount - 1 do
        if T[I].Write then
        begin
          if MoveFileExW(PWideChar(W(T[I].Temp)), PWideChar(W(T[I].Target)), Flags) then
          begin
            T[I].Res.TargetFile := T[I].Target;
            T[I].Res.Status := csDone;
          end
          else if (AOpt.IfExists = ieReplace) or not FileThere(T[I].Target) then
          begin
            T[I].Res.Status := csTargetInUse;
            T[I].Res.Message := MSG_IN_USE + ' ' + SysErrorMessage(GetLastError);
          end
          else
          begin
            T[I].Res.Status := csTargetExists;
            T[I].Res.Message := MSG_EXISTS;
          end;
        end;
    except
      on E: EConvert do
      begin
        FailAll(E.Status, E.Message);
        Result := E.Status <> csCancelled;
      end;
      on E: Exception do FailAll(csWriteFailed, E.Message);
    end;
  finally
    RemoveTemps;
  end;
end;

{ What is wrong with the options ('': nothing) }
function OptionsProblem(const AOpt: TConvertOptions): string;
begin
  Result := '';
  if not (AOpt.Bits in [0, 16, 24, 32]) then Result := Format(MSG_BAD_BITS, [AOpt.Bits])
  else if (AOpt.Target = ctFlac) and (AOpt.Bits = 32) then Result := MSG_FLAC_BITS
  else if (AOpt.Target = ctApe) and (AOpt.Bits = 32) then Result := MSG_APE_BITS
  else if (AOpt.Target = ctApe) and (AOpt.ApeLevel <> APE_LEVEL_FAST) and (AOpt.ApeLevel <> APE_LEVEL_NORMAL) and
          (AOpt.ApeLevel <> APE_LEVEL_HIGH) and (AOpt.ApeLevel <> APE_LEVEL_EXTRA_HIGH) then Result := MSG_APE_LEVEL
  else if (AOpt.SampleRate < 0) or ((AOpt.SampleRate > 0) and (AOpt.SampleRate < 8000)) or
          (AOpt.SampleRate > 768000) then
    Result := Format(MSG_BAD_RATE, [AOpt.SampleRate])
  else if (AOpt.Target = ctDsf) and (AOpt.DsdRate <> 0) and not IsPcmToDsdMultiple(AOpt.DsdRate) then
    Result := Format(MSG_BAD_DSD_RATE, [AOpt.DsdRate]);
end;

{ The name the new file of track AIndex gets, and its temporary name }
procedure PrepareTarget(var T: TTracks; AIndex: Integer; const AOpt: TConvertOptions);
var
  Ext: string;
  J: Integer;
  Numbered: Boolean;
begin
  Ext := TargetExtension(AOpt.Target);
  if UTF8CompareText(ExtractFileExt(T[AIndex].Target), Ext) <> 0 then
    raise EConvert.Make(csRefused, Format(MSG_WRONG_EXT, [Ext]));
  if SamePath(CueRealFile(T[AIndex].Source), T[AIndex].Target) then raise EConvert.Make(csRefused, MSG_SAME_FILE);
  Numbered := False;
  if FileThere(T[AIndex].Target) then
  begin
    { a source is never replaced: the new file gets a number }
    if (AOpt.IfExists = ieReplace) and IsProtectedSource(T[AIndex].Target) then
    begin
      T[AIndex].Target := NumberedName(T[AIndex].Target);
      Numbered := True;
    end
    else
      case AOpt.IfExists of
        ieLeave: raise EConvert.Make(csTargetExists, MSG_EXISTS);
        ieNumber:
          begin
            T[AIndex].Target := NumberedName(T[AIndex].Target);
            Numbered := True;
          end;
        ieReplace: if not FileIsFree(T[AIndex].Target) then raise EConvert.Make(csTargetInUse, MSG_IN_USE);
      end;
  end;
  for J := 0 to AIndex - 1 do
    if T[J].Write and SamePath(T[J].Target, T[AIndex].Target) then
    begin
      if Numbered then LetGoName(T[AIndex].Target);
      raise EConvert.Make(csRefused, MSG_TWICE);
    end;
  { the name is this conversion's until ConvertAlbum ends }
  if (not Numbered) and not HoldName(T[AIndex].Target) then raise EConvert.Make(csRefused, MSG_TWICE);
  try
    T[AIndex].Temp := TempNameFor(T[AIndex].Target);
  except
    LetGoName(T[AIndex].Target);
    raise;
  end;
  T[AIndex].Write := True;
end;

{ The format a track would have in a stream; False when it is converted on
  its own or cannot be opened }
function JoinFormat(const ASource: string; const AOpt: TConvertOptions; out AFormat: TTrackFormat): Boolean;
var
  Src: TAudioSource;
  Res: TConvertResult;
begin
  Result := False;
  AFormat := Default(TTrackFormat);
  if IsDsdCopy(ASource, AOpt) then Exit;
  try
    Res := Default(TConvertResult);
    Src := OpenTrack(ASource, AOpt, DsdMultiple(AOpt), Res, AFormat);
    Src.Free;
    Result := AFormat.Level;
  except
    Result := False;
  end;
end;

function SameFolder(const A, B: string): Boolean;
begin
  Result := UTF8CompareText(ExtractFilePath(ExpandFileName(CueRealFile(A))),
    ExtractFilePath(ExpandFileName(CueRealFile(B)))) = 0;
end;

{ Every field of the format a track has in a stream: two tracks with the same
  text have the same format }
function FormatKey(const F: TTrackFormat): string;
begin
  Result := Format('%d/%d/%d/%d/%d/%x/%d', [F.Rate, F.Channels, F.Bits, Ord(F.FromDsd), F.WantRate, F.Mask,
    Ord(F.Level)]);
end;

function OpenedStreamKey(const ASource: string; const AOptions: TConvertOptions): string;
var
  F: TTrackFormat;
begin
  Result := '';
  if (OptionsProblem(AOptions) = '') and JoinFormat(ASource, AOptions, F) then Result := FormatKey(F);
end;

function ReadStreamFacts(const ASource: string): TStreamFacts;
var
  Src: TAudioSource;
  Steps: TDsdFileSteps;
  Sheet: TCueSheet;
  CueFile, CueTrack, K: Integer;
  Roles: TChannelRoles;
  Usual: Cardinal;
  Natural: Cardinal;
  LowPass: Boolean;
begin
  Result := Default(TStreamFacts);
  Result.Dsd := IsDSDFile(ASource);
  CueFile := -1;
  CueTrack := -1;
  Src := nil;
  try
    if IsCuePath(ASource) and not CueTrackOf(ASource, Sheet, CueFile, CueTrack) then Exit;
    if Result.Dsd then
    begin
      try
        Steps := TDsdFileSteps.Create(ASource);
        try
          Result.DsdRate := Steps.DsdRate;
        finally
          Steps.Free;
        end;
      except
        Result.DsdRate := 0;
      end;
      Result.Channels := DsdFileChannels(ASource);
      if Result.Channels < 1 then Exit;
      { the DSD stage is asked itself which rates it hands out: the stage a
        conversion makes, once for each setting of its filter }
      for LowPass := False to True do
      begin
        if Result.Channels > 2 then Src := TDsdMixSource.Create(ASource, LowPass)
        else Src := TDsdToPcmSource.Create(ASource, 0, LowPass);
        Natural := Src.GetSampleRate;
        Result.Rate := Integer(Natural);
        Result.OutChannels := Src.GetChannels;
        Result.Bits := Src.GetBitsPerSample;
        for K := 0 to 2 do
          if ((Natural shr (K + 1)) shl (K + 1) = Natural) and
             TDsdToPcmSource(Src).SetOutputRate(Natural shr (K + 1)) then
            Result.Decim[LowPass] := Result.Decim[LowPass] or Byte(1 shl K);
        FreeAndNil(Src);
      end;
      if (Result.Rate <= 0) or (Result.Rate > MAX_SOURCE_RATE) or (not (Result.Bits in [16, 24, 32])) or
         (Result.OutChannels < 1) then Exit;
    end
    else
    begin
      Src := CreatePcmFileSource(ASource);
      if Src = nil then Exit;
      Result.Rate := Src.GetSampleRate;
      Result.Channels := Src.GetChannels;
      Result.OutChannels := Result.Channels;
      Result.Bits := Src.GetBitsPerSample;
      Roles := Src.ChannelRoles;
      if (Src.GetSampleRate = 0) or (Src.GetSampleRate > MAX_SOURCE_RATE) or
         (not (Src.GetBitsPerSample in [16, 24, 32])) or (Src.GetChannels < 1) then Exit;
      if Result.Channels > 2 then
      begin
        Usual := UsualChannelMask(Result.Channels);
        if (Usual <> 0) and ((Roles = nil) or SameRoles(Roles, RolesOfChannelMask(Usual, Result.Channels))) then
          Result.CopyMask := Usual;
      end;
      if CueTrack >= 0 then
        Src := TCueWindowSource.Create(Src, Sheet.Files[CueFile].Tracks[CueTrack].StartFrames,
          Sheet.Files[CueFile].Tracks[CueTrack].EndFrames);
    end;
    Result.Opens := True;
  except
    Result.Opens := False;
  end;
  Src.Free;
end;

function StreamKeyOf(const AFacts: TStreamFacts; const AOptions: TConvertOptions): string;
var
  F: TTrackFormat;
  ToDsd, Factor: Integer;
  Resampled, Mixed: Boolean;
begin
  Result := '';
  if (not AFacts.Opens) or (OptionsProblem(AOptions) <> '') then Exit;
  { a DSD file whose bits are copied }
  if AFacts.Dsd and (AOptions.Target = ctDsf) and
     ((AOptions.DsdRate = 0) or (Int64(AOptions.DsdRate) * DSD_BASE_RATE = AFacts.DsdRate)) then Exit;
  ToDsd := DsdMultiple(AOptions);
  F := Default(TTrackFormat);
  F.FromDsd := AFacts.Dsd;
  F.Rate := AFacts.Rate;
  if ToDsd > 0 then F.WantRate := PCM_TO_DSD_INPUT_RATE
  else if AOptions.SampleRate > 0 then F.WantRate := AOptions.SampleRate
  else if AFacts.Dsd and (AFacts.Rate > DSD_PCM_MAX_RATE) then F.WantRate := DSD_PCM_MAX_RATE
  else F.WantRate := AFacts.Rate;
  if AFacts.Dsd then
  begin
    if (F.WantRate > 0) and (F.WantRate < AFacts.Rate) and (AFacts.Rate mod F.WantRate = 0) then
    begin
      Factor := AFacts.Rate div F.WantRate;
      if ((Factor = 2) and (AFacts.Decim[AOptions.DsdLowPass] and 1 <> 0)) or
         ((Factor = 4) and (AFacts.Decim[AOptions.DsdLowPass] and 2 <> 0)) or
         ((Factor = 8) and (AFacts.Decim[AOptions.DsdLowPass] and 4 <> 0)) then F.Rate := F.WantRate;
    end;
    F.Channels := AFacts.OutChannels;
    F.Bits := AFacts.Bits;
    F.Level := True;
  end
  else
  begin
    Resampled := F.WantRate <> AFacts.Rate;
    Mixed := (AFacts.Channels > 2) and ((ToDsd > 0) or AOptions.Stereo or (AOptions.Target = ctApe) or Resampled or
      (AFacts.CopyMask = 0));
    if Mixed then
    begin
      { what the mix to stereo hands out }
      F.Channels := 2;
      F.Bits := 32;
    end
    else
    begin
      F.Channels := AFacts.Channels;
      F.Bits := AFacts.Bits;
      if AFacts.Channels > 2 then F.Mask := AFacts.CopyMask;
    end;
    F.Level := Resampled or (ToDsd > 0);
  end;
  if F.Level then Result := FormatKey(F);
end;

function StreamKey(const ASource: string; const AOptions: TConvertOptions): string;
begin
  Result := StreamKeyOf(ReadStreamFacts(ASource), AOptions);
end;

{ tracks that follow each other in one folder and have one format are one
  stream, when their sound goes through a resampler or a DSD stage }
function AlbumRunLength(const ASources: array of string; AFirst: Integer; const AOptions: TConvertOptions;
  AStop: TStopTest): Integer;
var
  First: string;
begin
  Result := 1;
  if Assigned(AStop) and AStop() then Exit;
  First := StreamKey(ASources[AFirst], AOptions);
  if First = '' then Exit;
  while (AFirst + Result <= High(ASources)) and SameFolder(ASources[AFirst], ASources[AFirst + Result]) and
        not (Assigned(AStop) and AStop()) and (StreamKey(ASources[AFirst + Result], AOptions) = First) do
    Inc(Result);
end;

function ConvertAlbum(const ASources, ATargets: array of string; const AOptions: TConvertOptions;
  AProgress: TConvertProgress; out AResults: TConvertResults): Integer;
var
  T: TTracks;
  N, I, J, Count: Integer;
  Problem: string;
  Tell: TTell;
  Any, Stopped: Boolean;
begin
  Result := 0;
  N := Length(ASources);
  AResults := nil;
  SetLength(AResults, N);
  if Length(ATargets) <> N then raise EArgumentException.Create('ConvertAlbum: a target for every source');
  T := nil;
  SetLength(T, N);
  { the sources of this call are never replaced by its new files }
  ProtectSources(ASources);
  try
    Problem := OptionsProblem(AOptions);
    for I := 0 to N - 1 do
    begin
      T[I].Source := ASources[I];
      T[I].Target := ATargets[I];
      T[I].Res := Default(TConvertResult);
      try
        if Problem <> '' then raise EConvert.Make(csRefused, Problem);
        PrepareTarget(T, I, AOptions);
      except
        on E: EConvert do
        begin
          T[I].Res.Status := E.Status;
          T[I].Res.Message := E.Message;
        end;
        on E: Exception do
        begin
          T[I].Res.Status := csWriteFailed;
          T[I].Res.Message := E.Message;
        end;
      end;
    end;

    Stopped := False;
    I := 0;
    while I < N do
    begin
      Count := 1;
      if (Problem = '') and (not Stopped) then Count := AlbumRunLength(ASources, I, AOptions);
      Any := False;
      for J := I to I + Count - 1 do
        if T[J].Write then Any := True;
      if Any then
      begin
        if Stopped then
        begin
          for J := I to I + Count - 1 do
            if T[J].Write then T[J].Res.Status := csCancelled;
        end
        else
        begin
          Tell.Proc := AProgress;
          Tell.Base := I / N;
          Tell.Span := Count / N;
          if not DoRun(T, I, Count, AOptions, Tell) then Stopped := True;
        end;
      end;
      Inc(I, Count);
    end;

    for I := 0 to N - 1 do
    begin
      AResults[I] := T[I].Res;
      if AResults[I].Status = csDone then Inc(Result);
    end;
  finally
    { the names this call held }
    for I := 0 to N - 1 do
      if T[I].Temp <> '' then
      begin
        LetGoName(T[I].Target);
        LetGoName(T[I].Temp);
      end;
    UnprotectSources(ASources);
  end;
end;

function ConvertFile(const ASource, ATarget: string; const AOptions: TConvertOptions;
  AProgress: TConvertProgress; out AResult: TConvertResult): Boolean;
var
  Results: TConvertResults;
begin
  ConvertAlbum([ASource], [ATarget], AOptions, AProgress, Results);
  AResult := Results[0];
  Result := AResult.Status = csDone;
end;

initialization
  InitCriticalSection(NameLock);
  NamesHeld := TStringList.Create;
  NamesHeld.Sorted := True;
  NamesHeld.Duplicates := dupIgnore;

finalization
  FreeAndNil(NamesHeld);
  Kept := nil;
  DoneCriticalSection(NameLock);

end.
