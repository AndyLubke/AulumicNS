unit uAudioUtils;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - uAudioUtils
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Various helper routines for audio files.
==============================================================================}

interface

uses
  Classes, SysUtils, StrUtils, uAppConsts, uAppStrings;

const
  EXT_WAV     = '.wav';
  EXT_AIFF    = '.aiff';
  EXT_AIF     = '.aif';
  EXT_AIFC    = '.aifc';
  EXT_M4A     = '.m4a';   // Apple Lossless
  EXT_APE     = '.ape';   // Monkey's Audio
  EXT_MP3     = '.mp3';
  EXT_AAC     = '.aac';   // raw AAC; AAC also comes in .m4a files
  EXT_OGG     = '.ogg';   // Ogg Vorbis, or Ogg Opus under this name
  EXT_OGA     = '.oga';
  EXT_OPUS    = '.opus';  // Ogg Opus
  EXT_WMA     = '.wma';   // Windows Media Audio; only WMA Lossless is played
  EXT_FLAC    = '.flac';
  EXT_DSF     = '.dsf';
  EXT_DFF     = '.dff';   // DSDIFF
  EXT_AULLINK = '.aullink';

type
  TAudioStats = record
    IsPlaying         : Boolean;
    BitDepth          : Integer;
    Channels          : Integer;
    InputRate         : Integer;
    OutputRate        : Integer;
    BufferSizeMs      : Integer;
    AppliedReplayGain : Double;
    IsBitPerfect      : Boolean;  // nothing touches the signal
  end;

  // The stages of the signal path (the badge's popup), read
  // from the play thread by TPlaybackManager.GetSignalInfo. Valid = a stream
  // is open.
  TSignalInfo = record
    Valid          : Boolean;
    IsDsd          : Boolean;   // the source is DSD
    DoP            : Boolean;   // DSD packed into PCM frames (DoP)
    NativeDsd      : Boolean;   // DSD sent as DSD (ASIO)
    DsdToPcm       : Boolean;   // DSD converted to PCM
    Resampled      : Boolean;
    InRate         : Integer;
    OutRate        : Integer;
    SourceBits     : Integer;   // before a bit depth conversion
    OutBits        : Integer;   // the device format: container bits
    OutValidBits   : Integer;   //   and valid bits (24 in 32)
    Channels       : Integer;
    MonoSource     : Boolean;   // a file of one channel, made stereo in the chain
    ToneActive     : Boolean;
    // The parametric equalizer: EqActive = it changes the samples now (the
    // engine's answer); EqWanted = it is switched on, with its profile's
    // name, the filters in use and its preamp (the playback manager's)
    EqActive       : Boolean;
    EqWanted       : Boolean;
    EqName         : string;
    EqFilters      : Integer;
    EqPreampDB     : Double;
    EqCrossfeed    : Integer;   // the profile's crossfeed where it works at this rate (0 = none)
    VolumeDisabled : Boolean;   // Preferences: volume fixed at 100 %
    Volume         : Integer;   // 0 .. 1000 (1000 = 100 %)
    RGFactor       : Double;    // the linear ReplayGain factor applied (1 = none)
    PreampDB       : Double;    // the preamp in RGFactor (also without ReplayGain)
    // The ReplayGain value the tags ask for (dB) before the peak limit of
    // CalcRGFactor; RGTagFound False = no value in the tags
    RGTagFound     : Boolean;
    RGTagDB        : Double;
    SoftClip       : Boolean;
    OutputApi      : Integer;   // 0 WASAPI exclusive, 1 ASIO
    ResampleQuality: Integer;
    Phase          : Integer;   // of the resampler in use (up or down)
    BitPerfect     : Boolean;
    Clipped        : Boolean;
    // Automatic headroom (TPlayThread.RunGain): switched on,
    // and what it takes off at the moment (0 or negative, dB)
    HeadroomOn     : Boolean;
    HeadroomDB     : Double;
    // How often the device ran out of audio since it was opened for this
    // stream (each one is an audible gap)
    Dropouts       : Integer;
    // A source with more than two channels mixed to stereo: its channel
    // count (0 = none) and the level of the mix before volume and headroom
    // (0 or negative, dB)
    DownmixFrom    : Integer;
    DownmixBits    : Integer;   // the bit depth of that source
    DownmixDB      : Double;
    // PCM converted to DSD: DoP (or NativeDsd) is set as for a DSD file - the
    // device gets DSD -, but the source is PCM and volume, tone control and
    // headroom act on it before the conversion
    PcmToDsd       : Boolean;
    // > 0: the device refused a DSD rate PCM was to be converted to; the
    // highest one it was then given, as a multiple of 44.1 kHz, plus 1
    // (1 = it plays as PCM)
    PcmToDsdCap    : Integer;
  end;

  TRateArray = array of Integer;  // sample rates (TargetRateChoices)

const
  // The sample rates below 44.1 kHz that a file can have (MPEG-2 and
  // MPEG-2.5 audio, 32 kHz of MPEG-1)
  LOW_SOURCE_RATES: array[0..6] of Integer = (8000, 11025, 12000, 16000, 22050, 24000, 32000);

// Check for valid music file (wav, flac, dsf, dff)
function IsValidMusicFile(const FileName: string): boolean; inline;

// Check for dsd file
function IsDSDFile(const FileName: string): boolean; inline;

// The DSD multiple of a DSD bit rate in Hz: 64 for DSD64 of
// both families (2.8224 MHz = 64 x 44.1 kHz, 3.072 MHz = 64 x 48 kHz; a
// plain div 44100 would make DSD69 of the second); 0 for no rate. DsdRateName:
// 'DSD64'. A DoP carrier rate is the DSD rate / 16.
function DsdMultiple(ADsdRate: Integer): Integer;
function DsdRateName(ADsdRate: Integer): string;

{ Names the calling thread for the hang report (Windows'
  SetThreadDescription, Windows 10 1607 and later; nothing on older ones) }
procedure NameThisThread(const AName: string);

// Check for flac file
function IsFlacFile(const FileName: string): boolean; inline;

// Check for wav file
function IsWavFile(const FileName: string): boolean; inline;
function IsAiffFile(const FileName: string): boolean; inline;
function IsM4aFile(const FileName: string): boolean; inline;
function IsApeFile(const FileName: string): boolean; inline;
function IsMp3File(const FileName: string): boolean; inline;
// A raw AAC file (.aac). An .m4a file can hold AAC too: the name does not say
function IsAacFile(const FileName: string): boolean; inline;
// An Ogg file with Vorbis or Opus (.ogg, .oga, .opus)
function IsOggFile(const FileName: string): boolean; inline;
// A format that leaves out part of the sound to make the file smaller
function IsWmaFile(const FileName: string): boolean; inline;
function IsLossyFile(const FileName: string): boolean; inline;
// The format of a file as it is shown and asked for (%codec%): its
// extension in capitals, AIFF for every AIFF extension
function FormatNameOf(const FileName: string): string;

// Centralized check for virtual folder links
function IsAulLinkFile(const FileName: string): boolean; inline;

// Make a friendly shortened name of the Windows WASAPI Audio Device Name
function CleanDeviceName(const OriginalString: string): string;

// The lines of a .aullink file as they are (UTF-8), also below a long
// folder. False when the file is not there or cannot be read.
function ReadAulLinkLines(const AulLinkPath: string; ALines: TStrings): Boolean;

// Parse paths in a Aullink file. ACheckExists = False also keeps targets that
// cannot be reached right now (the library scanner stores all of them).
// False when the file could not be read.
function ParseAulLinkFile(const AulLinkPath: string; OutPaths: TStringList;
  ACheckExists: Boolean = True): Boolean;

// Sample rate as text for the log, always with a dot:
// 44100 -> '44.1 kHz', 48000 -> '48 kHz', 11025 -> '11.025 kHz'
function FormatRateKHz(ARate: Cardinal): string;

// The family of a sample rate, as the resampler's rate map
// (TPlaybackManager.PrepareEngineForTrack) groups them: RATE_FAMILY_48K for a
// multiple of 48 kHz (48, 96, ... 3072 kHz), otherwise RATE_FAMILY_44K (also
// for 0 and rates of neither family). It decides which target rate setting
// (TargetSampleRate44 / 48) a rate belongs to.
function SampleRateFamily(ARate: Integer): Integer;

// The target rates a family can be resampled to, ascending: the
// same list the preferences offer (TARGET_RATE_44_OPTIONS / _48_OPTIONS), so
// the rate menu of the main window and the "choose another rate" dialog never
// offer a rate the settings do not take. AFamily: any rate of the family
// (SampleRateFamily decides).
function TargetRateChoices(AFamily: Integer): TRateArray;
// The same without the DSD rates (for a place that offers PCM only)
function PcmTargetChoices(AFamily: Integer): TRateArray;

type
  // What to do about a sample rate the device refused
  TRateRefusal = (
    rrAskResample,    // offer the rates of AOffer to resample to
    rrNothingTaken,   // the device takes no rate at all this way
    rrOtherRatesOnly  // it takes rates, but none this track can be resampled to
  );

// Every PCM rate a device is asked about: the PCM targets of both families,
// ascending
function DeviceRateCandidates: TRateArray;
// Decides what follows a refused rate. ATaken: the rates the device said it
// takes; AKnown False: the device could not be asked, and the answer is the
// rates of the refused rate's family (AOffer) to try. AOffer never holds the
// refused rate, and only rates of its family: resampling stays inside one.
function JudgeRefusedRate(ARefused: Integer; const ATaken: TRateArray; AKnown: Boolean;
  out AOffer: TRateArray): TRateRefusal;
// Rates as a text: "44.1 kHz, 48 kHz" (ASkip is left out)
function RateListText(const ARates: TRateArray; ASkip: Integer = 0): string;
// A target rate that means "convert to DSD": DSD64 (2822400) or a multiple
function IsDsdTargetRate(ARate: Integer): Boolean;
// Its multiple of 44.1 kHz (64, 128, ...; 0 for a PCM rate)
function DsdTargetMultiple(ARate: Integer): Integer;
// A target rate as it is shown: "176.4 kHz", "DSD256"
function TargetRateName(ARate: Integer): string;

// The rate a file below 44.1 kHz is raised to when the device does not take
// its rate: 48 kHz or 44.1 kHz, the one it goes into a whole number of times
// (32 kHz: 48 kHz, two thirds of it)
function LowRateTarget(ARate: Integer): Integer;

implementation

uses
  AuAudioTypes, Windows;

// =========================================================================
// Inlined case-insensitive extension checks for fast UI/Tree loops
// =========================================================================
function IsValidMusicFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_FLAC, FileName) or
            EndsText(EXT_DSF, FileName) or
            EndsText(EXT_DFF, FileName) or
            EndsText(EXT_WAV, FileName) or
            EndsText(EXT_AIFF, FileName) or
            EndsText(EXT_AIF, FileName) or
            EndsText(EXT_AIFC, FileName) or
            EndsText(EXT_M4A, FileName) or
            EndsText(EXT_APE, FileName) or
            EndsText(EXT_MP3, FileName) or
            EndsText(EXT_OGG, FileName) or
            EndsText(EXT_OGA, FileName) or
            EndsText(EXT_OPUS, FileName) or
            EndsText(EXT_WMA, FileName) or
            EndsText(EXT_AAC, FileName);
end;

function DsdMultiple(ADsdRate: Integer): Integer;
begin
  if ADsdRate <= 0 then
    Exit(0);
  if ((ADsdRate mod 44100) <> 0) and ((ADsdRate mod 48000) = 0) then
    Result := ADsdRate div 48000
  else
    Result := (ADsdRate + 22050) div 44100;
end;

function DsdRateName(ADsdRate: Integer): string;
begin
  Result := 'DSD' + IntToStr(DsdMultiple(ADsdRate));
end;

type
  TSetThreadDescription = function(hThread: Windows.HANDLE; lpThreadDescription: PWideChar): HRESULT; stdcall;

procedure NameThisThread(const AName: string);
var
  P: TSetThreadDescription;
  W: UnicodeString;
begin
  P := TSetThreadDescription(Windows.GetProcAddress(Windows.GetModuleHandle('kernel32.dll'),
    'SetThreadDescription'));
  if not Assigned(P) then Exit;
  W := UTF8Decode(AName);
  P(Windows.GetCurrentThread, PWideChar(W));
end;

function IsDSDFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_DSF, FileName) or EndsText(EXT_DFF, FileName);
end;

function IsFlacFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_FLAC, FileName);
end;

function IsWavFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_WAV, FileName);
end;

function IsAiffFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_AIFF, FileName) or EndsText(EXT_AIF, FileName) or
            EndsText(EXT_AIFC, FileName);
end;

function IsM4aFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_M4A, FileName);
end;

function IsApeFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_APE, FileName);
end;

function IsMp3File(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_MP3, FileName);
end;

function IsAacFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_AAC, FileName);
end;

function IsOggFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_OGG, FileName) or EndsText(EXT_OGA, FileName) or EndsText(EXT_OPUS, FileName);
end;

function IsWmaFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_WMA, FileName);
end;

function IsLossyFile(const FileName: string): boolean; inline;
begin
  Result := IsMp3File(FileName) or IsAacFile(FileName) or IsOggFile(FileName);
end;

function IsAulLinkFile(const FileName: string): boolean; inline;
begin
  Result := EndsText(EXT_AULLINK, FileName);
end;

function FormatNameOf(const FileName: string): string;
begin
  if IsAiffFile(FileName) then
    Result := 'AIFF'
  else if EndsText(EXT_OPUS, FileName) then
    Result := 'OPUS'
  else if IsOggFile(FileName) then
    Result := 'OGG'
  else
    Result := UpperCase(Copy(ExtractFileExt(FileName), 2, 10));
end;

// =========================================================================

// Shortens the audio device name as presented by Windows.
function CleanDeviceName(const OriginalString: string): string;
var
  TrimmedStr: string;
  PosL, PosR, I: Integer;
begin
  // Start with a clean baseline
  TrimmedStr := Trim(OriginalString);
  Result     := TrimmedStr;

  // 1. Find the first '(' from the left
  PosL := Pos('(', TrimmedStr);

  // 2. Find the first ')' from the right
  PosR := 0;
  for I := Length(TrimmedStr) downto 1 do
  begin
    if TrimmedStr[I] = ')' then
    begin
      PosR := I;
      Break;
    end;
  end;

  // 3. Extract everything between them if valid bounds are found
  // Slice from TrimmedStr (not OriginalString) so leading
  // whitespace never shifts PosL/PosR!
  if (PosL > 0) and (PosR > PosL) then
  begin
    Result := Trim(Copy(TrimmedStr, PosL + 1, PosR - PosL - 1));

    // 4. Fallback if the extracted string was empty (e.g., "Device ()")
    if Result = '' then
      Result := TrimmedStr;
  end;
end;

function ReadAulLinkLines(const AulLinkPath: string; ALines: TStrings): Boolean;
var
  S: TStream;
begin
  Result := False;
  ALines.Clear;
  if not AuFileExists(AulLinkPath) then Exit;
  try
    S := AuOpenFile(AulLinkPath, fmOpenRead or fmShareDenyWrite);
    try
      ALines.LoadFromStream(S, TEncoding.UTF8);
    finally
      S.Free;
    end;
    Result := True;
  except
    ALines.Clear;
  end;
end;

function ParseAulLinkFile(const AulLinkPath: string; OutPaths: TStringList;
  ACheckExists: Boolean): Boolean;
var
  LinkLines: TStringList;
  I: Integer;
  TargetPath: string;
begin
  Result := False;
  if not Assigned(OutPaths) then
    Exit;

  LinkLines := TStringList.Create;
  try
    try
      if not ReadAulLinkLines(AulLinkPath, LinkLines) then
        Exit;
      Result := True;
      for I := 0 to LinkLines.Count - 1 do
      begin
        TargetPath := Trim(LinkLines[I]);
        if (TargetPath = '') or StartsText('#', TargetPath) or StartsText('//', TargetPath) then
          Continue;

        // Resolve relative paths
        if (ExtractFileDrive(TargetPath) <> '') or StartsText('\', TargetPath) or StartsText('/', TargetPath) then
          TargetPath := ExpandFileName(TargetPath)
        else
          TargetPath := ExpandFileName(IncludeTrailingPathDelimiter(ExtractFilePath(AulLinkPath)) + TargetPath);

        // Clean up the path so ExtractFileName gets the actual folder name
        TargetPath := ExcludeTrailingPathDelimiter(TargetPath);

        // Avoid adding duplicate directories from the same .aullink file
        if ((not ACheckExists) or DirectoryExists(LongPath(TargetPath))) and
           (OutPaths.IndexOf(TargetPath) < 0) then
          OutPaths.Add(TargetPath);
      end;
    except
      // Silently swallow locked text files
    end;
  finally
    LinkLines.Free;
  end;
end;

function FormatRateKHz(ARate: Cardinal): string;
var
  Frac: string;
begin
  Result := IntToStr(ARate div 1000);
  if ARate mod 1000 <> 0 then
  begin
    Frac := IntToStr(ARate mod 1000);
    while Length(Frac) < 3 do
      Frac := '0' + Frac;
    while (Frac <> '') and (Frac[Length(Frac)] = '0') do
      Delete(Frac, Length(Frac), 1);
    Result := Result + '.' + Frac;
  end;
  Result := Result + ' kHz';
end;

function SampleRateFamily(ARate: Integer): Integer;
begin
  if (ARate > 0) and (ARate mod RATE_FAMILY_48K = 0) and (ARate mod RATE_FAMILY_44K <> 0) then
    Result := RATE_FAMILY_48K
  else
    Result := RATE_FAMILY_44K;
end;

function LowRateTarget(ARate: Integer): Integer;
begin
  if (ARate > 0) and ((48000 mod ARate = 0) or (ARate = 32000)) then
    Result := 48000
  else
    Result := 44100;
end;

function TargetRateChoices(AFamily: Integer): TRateArray;
var
  I: Integer;
begin
  Result := nil;
  if SampleRateFamily(AFamily) = RATE_FAMILY_48K then
  begin
    SetLength(Result, Length(TARGET_RATE_48_OPTIONS));
    for I := Low(TARGET_RATE_48_OPTIONS) to High(TARGET_RATE_48_OPTIONS) do
      Result[I - Low(TARGET_RATE_48_OPTIONS)] := StrToInt(TARGET_RATE_48_OPTIONS[I].DataStr);
  end
  else
  begin
    SetLength(Result, Length(TARGET_RATE_44_OPTIONS));
    for I := Low(TARGET_RATE_44_OPTIONS) to High(TARGET_RATE_44_OPTIONS) do
      Result[I - Low(TARGET_RATE_44_OPTIONS)] := StrToInt(TARGET_RATE_44_OPTIONS[I].DataStr);
  end;
end;

function PcmTargetChoices(AFamily: Integer): TRateArray;
var
  All: TRateArray;
  I: Integer;
begin
  Result := nil;
  All := TargetRateChoices(AFamily);
  for I := 0 to High(All) do
    if not IsDsdTargetRate(All[I]) then
    begin
      SetLength(Result, Length(Result) + 1);
      Result[High(Result)] := All[I];
    end;
end;

function DeviceRateCandidates: TRateArray;
var
  A, B: TRateArray;
  IA, IB, N: Integer;
begin
  A := PcmTargetChoices(44100);
  B := PcmTargetChoices(48000);
  Result := nil;
  SetLength(Result, Length(A) + Length(B));
  IA := 0; IB := 0; N := 0;
  while (IA < Length(A)) or (IB < Length(B)) do
  begin
    if (IB >= Length(B)) or ((IA < Length(A)) and (A[IA] < B[IB])) then
    begin
      Result[N] := A[IA]; Inc(IA);
    end
    else
    begin
      Result[N] := B[IB]; Inc(IB);
    end;
    Inc(N);
  end;
end;

function JudgeRefusedRate(ARefused: Integer; const ATaken: TRateArray; AKnown: Boolean;
  out AOffer: TRateArray): TRateRefusal;
var
  Family: TRateArray;
  I, J: Integer;
  Take: Boolean;
begin
  AOffer := nil;
  Family := PcmTargetChoices(ARefused);
  for I := 0 to High(Family) do
  begin
    if Family[I] = ARefused then Continue;
    Take := not AKnown;
    if AKnown then
      for J := 0 to High(ATaken) do
        if ATaken[J] = Family[I] then Take := True;
    if Take then
    begin
      SetLength(AOffer, Length(AOffer) + 1);
      AOffer[High(AOffer)] := Family[I];
    end;
  end;
  if AKnown and (Length(ATaken) = 0) then
    Result := rrNothingTaken
  else if Length(AOffer) = 0 then
    Result := rrOtherRatesOnly
  else
    Result := rrAskResample;
end;

function RateListText(const ARates: TRateArray; ASkip: Integer): string;
var
  I: Integer;
begin
  Result := '';
  for I := 0 to High(ARates) do
    if ARates[I] <> ASkip then
    begin
      if Result <> '' then Result := Result + ', ';
      Result := Result + FormatRateKHz(ARates[I]);
    end;
end;

function IsDsdTargetRate(ARate: Integer): Boolean;
begin
  Result := (ARate >= 2822400) and (ARate mod 2822400 = 0);
end;

function DsdTargetMultiple(ARate: Integer): Integer;
begin
  if IsDsdTargetRate(ARate) then Result := ARate div 44100 else Result := 0;
end;

function TargetRateName(ARate: Integer): string;
begin
  if IsDsdTargetRate(ARate) then Result := 'DSD' + IntToStr(ARate div 44100)
  else Result := FormatRateKHz(Cardinal(ARate));
end;

end.
