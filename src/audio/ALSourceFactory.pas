unit ALSourceFactory;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALSourceFactory
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Building the audio source of a track from a snapshot of the play settings
  (TPlayThreadConfig), without a TPlayThread: the source of the file's format
  (CreatePcmFileSource for PCM; DSD as DoP or converted to PCM, mixed when it
  has more than two channels), one track of a cue sheet, the downmix, the
  resampler, mono to stereo, PCM to DSD, the ReplayGain values and factor,
  the negotiated bit depth, and the key of the chain for the
  automatic headroom (HeadroomChainKey). Used by the play thread (the current
  track) and the playback I/O worker (PrepareNextSource: the next track).
  The rules without file
  access (CalcTargetRate, CalcRGFactor) and the tag reading are covered by
  Tests\TestAudioRules.pas.
  File names and tag names are UTF-8 and go to the metadata helpers unconverted.
  ============================================================================}

interface

uses
  ALReaders, ALReaderOpus, ALAudioTypes, AuParamEq;

const
  // Above every rate a source can have (DSD1024 as DoP is 2.8 MHz)
  MAX_SOURCE_RATE = 16000000;

  // Sane clamping bounds for ReplayGain tags (dB)
  RG_MIN_GAIN_DB = -60.0;
  RG_MAX_GAIN_DB = 24.0;

type
  // The Parameter Configuration Record
  TPlayThreadConfig = record
    FileName          : string;
    DeviceId          : string;
    // 0 = WASAPI exclusive (DeviceId = endpoint id), 1 = ASIO
    // (DeviceId = driver CLSID); AsioNativeDsd: DSD as DSD over ASIO
    OutputApi         : integer;
    AsioNativeDsd     : boolean;
    UseDoP            : boolean;
    ResamplePCM       : boolean;
    // PCM to DSD: the DSD rate (64, 128, 256 or 512 times 44.1 kHz; 0 = PCM
    // stays PCM) for files of the 44.1 kHz family and of the 48 kHz family.
    // A DSD file sent as DSD is not touched by it; one that is converted to
    // PCM and resampled (ResamplePCM) is PCM of the 44.1 kHz family.
    PcmToDsd44        : integer;
    PcmToDsd48        : integer;
    // > 0: files of this rate and above stay PCM (the rates the resampler
    // leaves alone)
    PcmToDsdBelow     : integer;
    TargetSampleRate  : integer;
    ResampleQuality   : integer;
    BufferMs          : integer;
    RateMaps          : TRateMapArray;
    ReplayGainMode    : integer;
    RGTrackTags       : string;
    RGAlbumTags       : string;
    RGTrackPeakTags   : string;
    RGAlbumPeakTags   : string;
    DisableVolume     : boolean;
    PreampDB          : Double;  // e.g., 0.0, -2.0, -3.0
    EnableSoftClipping: Boolean;
    // Automatic headroom (ALHeadroom, TPlayThread.RunGain):
    // the gain never goes above what the album's highest peak allows
    AutoHeadroom      : Boolean;

    UpsamplePhase     : integer;
    DownsamplePhase   : integer;

    // Advanced resampler properties
    ResampleBandWidth : double;
    ResampleAntiAlias : double;

    DsdGainDB         : Integer;
    DsdLowPassFilter  : boolean;
    UseHighResTimer   : boolean;
    OptimizeAffinity  : boolean;
    EnableMMCSS       : boolean;
    NotifyHandle      : THandle;
    StartVolume       : integer;
    // > 0 = a stream on the engine closed just before (a
    // switch of the output or a setting during a track): the first open may
    // wait this long for the device (the WASAPI endpoint of some DACs is gone
    // for about 0.7 s after native DSD over ASIO) and for a refused format.
    // 0 = a missing device or a refused format is reported at once.
    SettleMs          : integer;
    // > 0 = so much silence before the music whenever the device was opened
    // at another rate or mode than it played last: a DAC that needs a moment
    // to lock onto a new rate would not play the first note. The silence is
    // sent in whole device buffers, in the stream's own format.
    LeadSilenceMs     : integer;
    // What the device played last on this engine (OutputKey; 0 = nothing
    // yet, or another device)
    LastOutKey        : Int64;

    FToneState        : TToneState;

    ToneDirect        : boolean;
    ToneBassDB        : integer;
    ToneLowMidDB         : integer;
    ToneMidDB         : integer;
    ToneHighMidDB         : integer;
    ToneTrebleDB      : integer;
    ToneBassHz        : integer;
    ToneLowMidHz         : integer;
    ToneMidHz         : integer;
    ToneHighMidHz         : integer;
    ToneTrebleHz      : integer;
    ToneLowMidWidth   : integer;   // TONE_WIDTH_*
    ToneMidWidth      : integer;
    ToneHighMidWidth  : integer;
    // The parametric equalizer: on or not, and its profile
    EqOn              : Boolean;
    EqProfile         : TEqProfile;
  end;

  // Everything needed to build the next track's source away from
  // the play thread (on the playback I/O worker), so the UI thread does no disk
  // access at a gapless change. A snapshot: TPlayThread.GetPrepareParams.
  TNextPrepareParams = record
    Config         : TPlayThreadConfig;
    DsdGainDB      : Integer;                 // current DSD -> PCM gain
    NegotiatedBits : Integer;                 // 0 = not known yet
    FloatDSP       : TResamplerFloatDSPProc;  // the play thread's resampler DSP
    StreamId       : Integer;                 // set by TAudioEngine
  end;

  // A next source built by PrepareNextSource. Whoever holds the
  // record owns Source: hand it to TAudioEngine.SetPreparedNext or free it
  // with FreePreparedNext.
  TPreparedNext = record
    Source    : TAudioSource;
    FileName  : string;    // the file it plays
    StreamId  : Integer;
    InRate    : Integer;
    OutRate   : Integer;
    GainDB    : Double;
    Peak      : Double;
    HasGain   : Boolean;   // the file has a ReplayGain gain value
    RGFactor  : Double;
    DsdGainDB : Integer;
    IsDSD     : Boolean;
    HeadKey   : string;    // CalcHeadroomKey ('' = headroom off)
  end;

// The output sample rate of a track: its entry in RateMaps, else
// TargetSampleRate (0 = the input rate)
// The rate and mode a device runs at as one number (never 0): what
// TPlayThreadConfig.LastOutKey holds. ARate: the rate of the stream that is
// opened; ADsd: it carries DSD.
function  OutputKey(ARate: Cardinal; ADsd: Boolean): Int64;
function  CalcTargetRate(const ACfg: TPlayThreadConfig; AInputRate: integer): integer;
// The DSD rate a PCM file of AInputRate is converted to (a multiple of
// 44.1 kHz; 0 = it stays PCM): PcmToDsd48 for the multiples of 48 kHz,
// PcmToDsd44 for every other rate
function  PcmToDsdFor(const ACfg: TPlayThreadConfig; AInputRate: integer): integer;
// The volume factor of a ReplayGain value: PreampDB plus GainDB (when
// ReplayGainMode > 0), limited to RG_MIN_GAIN_DB..RG_MAX_GAIN_DB; with a
// peak, the loudest sample never above the preamp's level (a negative
// PreampDB; else full scale). 1.0 when DisableVolume.
function  CalcRGFactor(const ACfg: TPlayThreadConfig; GainDB, Peak: double): double;
// The ReplayGain gain / peak of a file from its tags (track or album mode,
// album falls back to track), limited; a DSD file converted to PCM with a
// DSD gain gets that gain taken off when it has a ReplayGain value (it is
// not applied twice). 0 / 0 when ReplayGainMode = 0. OutHasGain: the file
// has a ReplayGain gain value.
procedure CalcReplayGainForFile(const ACfg: TPlayThreadConfig; ADsdGainDB: Integer;
  const AFileName: string; out OutGain, OutPeak: double); overload;
procedure CalcReplayGainForFile(const ACfg: TPlayThreadConfig; ADsdGainDB: Integer;
  const AFileName: string; out OutGain, OutPeak: double; out OutHasGain: Boolean); overload;
// The key of a file's peak in the headroom book (ALHeadroom):
// its album (folder, album artist and album from its tags) and the chain
// that makes the peak - HeadroomChainKey. '' when ACfg.AutoHeadroom is off.
// Reads the tags of the file.
function  CalcHeadroomKey(const ACfg: TPlayThreadConfig; const AFileName: string;
  AInRate, AOutRate: Integer): string;
// The chain of a file in a few characters: PCM or DSD converted to PCM (with
// its filter), the rate it comes at and, when resampled, the output rate and
// the resampler's settings. Two chains with the same text give the same
// samples before the gain. No file access.
function  HeadroomChainKey(const ACfg: TPlayThreadConfig; const AFileName: string;
  AInRate, AOutRate: Integer): string;
// The source of a file: decoder, resampler when needed (its float DSP is
// AFloatDSP), mono wrapped as stereo. DSD converted to PCM
// comes at 0 dB; ADsdGainDB is not applied here (the play thread's
// DSP does, after the resampler). nil for an unsupported file type;
// raises EAudioEngineError for an invalid or multi-channel file.
// A DSD file goes to the DAC as DSD (DoP, native) when that is switched on
// (AUseDoP) and it has at most two channels: more channels can only be mixed
// to stereo as PCM. False for every other file.
function  DsdGoesOutAsDsd(AUseDoP: Boolean; const AFileName: string): Boolean;
// The file source of a PCM file by its kind (WAV, FLAC, AIFF, Apple Lossless,
// AAC, Monkey's Audio, MP3): the decoder alone, with the channels, rate and
// bit depth of the file. nil for any other kind of file; raises what the
// decoder raises for a file it cannot read.
function  CreatePcmFileSource(const Filename: string): TAudioSource;
function  CreateSourceFor(const ACfg: TPlayThreadConfig; ADsdGainDB: Integer;
  AFloatDSP: TResamplerFloatDSPProc; const Filename: string;
  out InRate, OutRate: integer): TAudioSource;

// Builds the source of the next track from AParams: opens the file
// and its decoder (and resampler), reads its ReplayGain tags and matches the
// negotiated bit depth. Any thread; touches no TPlayThread. Never raises.
// False = an error occurred (the caller logs it); True with Source = nil = a
// file type that cannot be played (nothing to queue).
function  PrepareNextSource(const AParams: TNextPrepareParams; const AFileName: string;
  out APrep: TPreparedNext): Boolean;
// Frees a prepared source that was not handed over (nil is fine)
procedure FreePreparedNext(var APrep: TPreparedNext);

implementation

uses
  SysUtils, Math, ALMetadata, ALHeadroom, ALReaderAAC, ALCueSheet, AuAudioTypes, uAppStrings, uAudioUtils, uMetaUtils,
  ALPcmToDsdSource;

// =============================================================================
// Source building as plain functions of a config snapshot (not
// TPlayThread methods), so the next track can also be built on the
// playback I/O worker (PrepareNextSource). The TPlayThread methods
// CalculateRGFactor, CalculateReplayGainForFile and CreateSource call these.
// =============================================================================

function OutputKey(ARate: Cardinal; ADsd: Boolean): Int64;
begin
  Result := Int64(ARate) or (Int64(1) shl 40);
  if ADsd then Result := Result or (Int64(1) shl 41);
end;

function CalcTargetRate(const ACfg: TPlayThreadConfig; AInputRate: integer): integer;
var
  I: integer;
begin
  Result := AInputRate;

  if Length(ACfg.RateMaps) > 0 then
  begin
    for I := 0 to High(ACfg.RateMaps) do
    begin
      if ACfg.RateMaps[I].InRate = AInputRate then
      begin
        Result := ACfg.RateMaps[I].OutRate;
        Exit;
      end;
    end;
  end;

  if (Result = AInputRate) and (ACfg.TargetSampleRate > 0) then
    Result := ACfg.TargetSampleRate;
end;

function CalcRGFactor(const ACfg: TPlayThreadConfig; GainDB, Peak: double): double;
var
  CombinedGainDB, Ceiling: double;
begin
  Result := 1.0;
  if ACfg.DisableVolume then
    Exit;

  // Guard against NaN or Infinite inputs
  if IsNan(GainDB) or IsInfinite(GainDB) then
    GainDB := 0.0
  else
    GainDB := EnsureRange(GainDB, RG_MIN_GAIN_DB, RG_MAX_GAIN_DB);

  if IsNan(Peak) or IsInfinite(Peak) or (Peak < 0.0) then
    Peak := 0.0;

  CombinedGainDB := ACfg.PreampDB;

  if (ACfg.ReplayGainMode > 0) and (GainDB <> 0.0) then
    CombinedGainDB := CombinedGainDB + GainDB;

  CombinedGainDB := EnsureRange(CombinedGainDB, RG_MIN_GAIN_DB, RG_MAX_GAIN_DB);

  if CombinedGainDB <> 0.0 then
  begin
    Result := Power(10.0, CombinedGainDB / 20.0);

    // The peak protection keeps the preamp's
    // headroom. Allowing the loudest sample up to full scale (1 / Peak)
    // would use up the preamp: a quiet track with a high ReplayGain gain
    // and a high peak would reach 0 dBFS, and its inter-sample peaks after
    // resampling would clip although -3 dB were set. So the peak may come up
    // to the preamp's level at most (-3 dBFS with -3 dB).
    if (ACfg.ReplayGainMode > 0) and (Peak > 0.0) then
    begin
      Ceiling := 1.0;
      if ACfg.PreampDB < 0.0 then
        Ceiling := Power(10.0, ACfg.PreampDB / 20.0);
      if (Result * Peak) > Ceiling then
        Result := Ceiling / Peak;
    end;
  end;
end;

procedure CalcReplayGainForFile(const ACfg: TPlayThreadConfig; ADsdGainDB: Integer;
  const AFileName: string; out OutGain, OutPeak: double);
var
  HasGain: Boolean;
begin
  CalcReplayGainForFile(ACfg, ADsdGainDB, AFileName, OutGain, OutPeak, HasGain);
end;

procedure CalcReplayGainForFile(const ACfg: TPlayThreadConfig; ADsdGainDB: Integer;
  const AFileName: string; out OutGain, OutPeak: double; out OutHasGain: Boolean);
var
  CachedTags     : string;
  IsDSD          : Boolean;
  HasGain        : Boolean;
begin
  OutGain := 0.0;
  OutPeak := 0.0;
  HasGain := False;
  OutHasGain := False;

  IsDSD := IsDSDFile(AFileName);

  if ACfg.ReplayGainMode > 0 then
  begin
    // Text only: the embedded cover is not loaded for this
    CachedTags := ReadTrackTextTags(AFileName).AllTags;

    if ACfg.ReplayGainMode = 2 then // Album Mode
    begin
      HasGain := FindReplayGain(CachedTags, ACfg.RGAlbumTags, OutGain);
      OutPeak := ExtractReplayGain(CachedTags, ACfg.RGAlbumPeakTags);

      if (OutGain = 0.0) and (OutPeak = 0.0) then
      begin
        HasGain := FindReplayGain(CachedTags, ACfg.RGTrackTags, OutGain);
        OutPeak := ExtractReplayGain(CachedTags, ACfg.RGTrackPeakTags);
      end;
    end
    else // Track Mode
    begin
      HasGain := FindReplayGain(CachedTags, ACfg.RGTrackTags, OutGain);
      OutPeak := ExtractReplayGain(CachedTags, ACfg.RGTrackPeakTags);
    end;

    // Sanitize and clamp parsed ReplayGain values
    if IsNan(OutGain) or IsInfinite(OutGain) then
      OutGain := 0.0
    else
      OutGain := EnsureRange(OutGain, RG_MIN_GAIN_DB, RG_MAX_GAIN_DB);

    if IsNan(OutPeak) or IsInfinite(OutPeak) or (OutPeak < 0.0) then
      OutPeak := 0.0;

    // =========================================================================
    // DSD Double-Amplification Shield. A DSD file's ReplayGain value is
    // measured at the converter's own level (0 dB), so it already lifts the
    // music; the DSD gain on top would lift it twice. Only for a file that has
    // a value: without one, the DSD gain stays, as the level of a PCM file
    // without tags stays.
    // =========================================================================
    if IsDSD and HasGain and (ADsdGainDB <> 0) and (not DsdGoesOutAsDsd(ACfg.UseDoP, AFileName)) then
    begin
      // 1. Subtract the DSD->PCM pre-amp gain so we don't double-boost
      OutGain := EnsureRange(OutGain - ADsdGainDB, RG_MIN_GAIN_DB, RG_MAX_GAIN_DB);

      // 2. Scale up the expected peak so ApplyDSP's safety clipper clamps correctly
      if OutPeak > 0.0 then
        OutPeak := OutPeak * Power(10.0, ADsdGainDB / 20.0);
    end;
    OutHasGain := HasGain;
  end;
end;

function DsdGoesOutAsDsd(AUseDoP: Boolean; const AFileName: string): Boolean;
begin
  Result := AUseDoP and IsDSDFile(AFileName) and (DsdFileChannels(AFileName) <= 2);
end;

function HeadroomChainKey(const ACfg: TPlayThreadConfig; const AFileName: string;
  AInRate, AOutRate: Integer): string;
var
  Phase: Integer;
begin
  if IsDSDFile(AFileName) then
  begin
    if DsdGoesOutAsDsd(ACfg.UseDoP, AFileName) then
      Exit('dop');        // DSD as DSD: no gain, no peak
    Result := 'dsd';
    if ACfg.DsdLowPassFilter then
      Result := Result + 'f';
  end
  else
    Result := 'pcm';
  Result := Result + IntToStr(AInRate);

  if (AOutRate > 0) and (AOutRate <> AInRate) then
  begin
    if AOutRate > AInRate then
      Phase := ACfg.UpsamplePhase
    else
      Phase := ACfg.DownsamplePhase;
    Result := Result + '>' + IntToStr(AOutRate) +
              'q' + IntToStr(ACfg.ResampleQuality) +
              'p' + IntToStr(Phase) +
              'b' + IntToStr(Round(ACfg.ResampleBandWidth * 10000)) +
              'a' + IntToStr(Round(ACfg.ResampleAntiAlias * 10000));
  end;
end;

function CalcHeadroomKey(const ACfg: TPlayThreadConfig; const AFileName: string;
  AInRate, AOutRate: Integer): string;
var
  Meta: TAudioMetadata;
begin
  Result := '';
  if not ACfg.AutoHeadroom then
    Exit;
  Meta   := ReadTrackTextTags(AFileName);
  Result := HeadroomAlbumKey(AFileName, Meta.AlbumArtist, Meta.Album) + '|' +
            HeadroomChainKey(ACfg, AFileName, AInRate, AOutRate);
end;

function PcmToDsdFor(const ACfg: TPlayThreadConfig; AInputRate: integer): integer;
begin
  if (AInputRate > 0) and (AInputRate mod 48000 = 0) then Result := ACfg.PcmToDsd48
  else Result := ACfg.PcmToDsd44;
  if (ACfg.PcmToDsdBelow > 0) and (AInputRate >= ACfg.PcmToDsdBelow) then Result := 0;
  if not IsPcmToDsdMultiple(Result) then Result := 0;
end;

function CreatePcmFileSource(const Filename: string): TAudioSource;
begin
  if IsWavFile(Filename) then
    Result := TWavSource.Create(Filename)
  else if IsFlacFile(Filename) then
    Result := TFlacSource.Create(Filename)
  else if IsAiffFile(Filename) then
    Result := TAiffSource.Create(Filename)
  else if IsM4aFile(Filename) then
  begin
    // an .m4a file holds Apple Lossless or AAC
    if M4aHoldsAac(Filename) then
      Result := TAacSource.Create(Filename)
    else
      Result := TAlacSource.Create(Filename);
  end
  else if IsAacFile(Filename) then
    Result := TAacSource.Create(Filename)
  else if IsApeFile(Filename) then
    Result := TApeSource.Create(Filename)
  else if IsWmaFile(Filename) then
    // only WMA Lossless; the reader refuses anything else by name
    Result := TWmaSource.Create(Filename)
  else if IsMp3File(Filename) then
    Result := TMp3Source.Create(Filename)
  else if IsOggFile(Filename) then
  begin
    // an Ogg file holds Vorbis or Opus, whatever its name ends with
    if OggHoldsOpus(Filename) then
      Result := TOpusSource.Create(Filename)
    else
      Result := TVorbisSource.Create(Filename);
  end
  else
    Result := nil;
end;

function CreateSourceFor(const ACfg: TPlayThreadConfig; ADsdGainDB: Integer;
  AFloatDSP: TResamplerFloatDSPProc; const Filename: string;
  out InRate, OutRate: integer): TAudioSource;
var
  Res, TempResampler: TAudioSource;
  FinalRate, DsdChannels, ToDsd: integer;
  ResamplerCfg: TResamplerConfig;
  CueSheet: TCueSheet;
  CueFile, CueTrack: Integer;
begin
  Result  := nil;
  InRate  := 0;
  OutRate := 0;
  Res     := nil;
  // a track of a cue sheet: where it begins and ends is in its sheet
  CueFile  := -1;
  CueTrack := -1;
  if IsCuePath(Filename) and not CueTrackOf(Filename, CueSheet, CueFile, CueTrack) then
    raise Exception.Create(ERR_CUE_TRACK_GONE);

  // 1. Create the base audio source
  if IsDSDFile(Filename) then
  begin
    DsdChannels := DsdFileChannels(Filename);
    if ACfg.UseDoP and (DsdChannels <= 2) then
      Res := TDsfSource.Create(Filename)
    else if DsdChannels > 2 then
    begin
      { More than two channels: converted and mixed to stereo, whatever the
        setting for DSD says (bit streams cannot be added) }
      Res := TDsdMixSource.Create(Filename, ACfg.DsdLowPassFilter);
      if ACfg.ResamplePCM then
      begin
        FinalRate := CalcTargetRate(ACfg, Res.GetSampleRate);
        if (FinalRate > 0) and (FinalRate < Integer(Res.GetSampleRate)) then
          TDsdToPcmSource(Res).SetOutputRate(Cardinal(FinalRate));
      end;
    end
    else
    begin
      { Converted at 0 dB, always. The DSD gain
        (ADsdGainDB) is applied by the play thread's DSP together with the
        volume and the preamp (TPlayThread.FDsdGainLin), after the resampler:
        the converter clamps to 32 bits, and SACDs peak up to ~3 dB above
        their 0 dB reference - at +6 dB here that would clip, and the preamp
        would come too late to help. }
      Res := TDsdToPcmSource.Create(Filename, 0, ACfg.DsdLowPassFilter);
      // A target that is the DSD rate / 64 .. / 256 comes
      // straight from the DSD filter when that alone keeps it alias-free
      // (SetOutputRate): the resampler below then sees nothing to do
      if ACfg.ResamplePCM then
      begin
        FinalRate := CalcTargetRate(ACfg, Res.GetSampleRate);
        if (FinalRate > 0) and (FinalRate < Integer(Res.GetSampleRate)) then
          TDsdToPcmSource(Res).SetOutputRate(Cardinal(FinalRate));
      end;
    end;
  end
  else
  begin
    Res := CreatePcmFileSource(Filename);
    if Res = nil then
      Exit; // Unsupported file type
  end;

  // A rate no file has (a damaged header) is refused before it is used as a
  // number: the source that was opened must not be left behind
  if Res.GetSampleRate > MAX_SOURCE_RATE then
  begin
    Res.Free;
    raise EAudioEngineError.CreateTyped(aeAudioFail, ERR_AUDIO_INVALID);
  end;
  InRate := Res.GetSampleRate;

  // =========================================================================
  // THE 0 HZ, BIT-DEPTH & CHANNEL SANITY GATES
  // Validate sample rate, bit depth, and
  // channel count (and wrap mono PCM) upfront in CreateSourceFor!
  // =========================================================================
  if (InRate <= 0) or (not (Res.GetBitsPerSample in [16, 24, 32])) or (Res.GetChannels < 1) then
  begin
    Res.Free;
    raise EAudioEngineError.CreateTyped(aeAudioFail, ERR_AUDIO_INVALID);
  end;

  if IsDSDFile(Filename) and (Res.GetChannels <> 2) then
  begin
    Res.Free;
    raise EAudioEngineError.CreateTyped(aeMultiChannel, ERR_AUDIO_MULTI_CHANNEL);
  end;

  // A track of a cue sheet is its part of the file, cut out right behind the
  // file source. TCueWindowSource owns Res from its first statement on.
  if CueTrack >= 0 then
    Res := TCueWindowSource.Create(Res, CueSheet.Files[CueFile].Tracks[CueTrack].StartFrames,
      CueSheet.Files[CueFile].Tracks[CueTrack].EndFrames);

  // PCM with more than two channels becomes stereo right here, so everything
  // behind it (resampler, gain, outputs) sees an ordinary stereo stream.
  // TDownmixSource owns Res from its first statement on.
  if Res.GetChannels > 2 then
    Res := TDownmixSource.Create(Res);

  // PCM that is to go out as DSD: the chain ends at 352.8 kHz, whatever the
  // resampler's own settings say, and the converter follows below. A DSD file
  // that is converted to PCM is PCM here, and goes the same way when it is
  // resampled at all (ResamplePCM: the caller leaves it off for DSD that is
  // excluded from resampling); sent as DSD it stays what it is.
  ToDsd := 0;
  if (not IsDSDFile(Filename)) or ((not (Res is TDsfSource)) and ACfg.ResamplePCM) then
    ToDsd := PcmToDsdFor(ACfg, InRate);

  // 2. Apply the Resampler if required
  if (not (Res is TDsfSource)) and (ACfg.ResamplePCM or (ToDsd > 0)) then
  begin
    if ToDsd > 0 then FinalRate := PCM_TO_DSD_INPUT_RATE
    else FinalRate := CalcTargetRate(ACfg, InRate);

    // Mono becomes stereo in front of a resampler: the gain stage behind it
    // (tone control, equalizer) then works on two channels, so an equalizer
    // with its own filters for each speaker reaches both
    if (FinalRate > 0) and (FinalRate <> InRate) and (Res.GetChannels = 1) then
      Res := TMonoToStereoSource.Create(Res);

    // =========================================================================
    // THE BIT-PERFECT GATEKEEPER
    // =========================================================================
    if (FinalRate > 0) and (FinalRate <> InRate) then
    begin
      // The resampler is built in (AuResample): always there
      ResamplerCfg := DefaultResamplerConfig;

      ResamplerCfg.Quality         := ACfg.ResampleQuality;
      ResamplerCfg.UpsamplePhase   := ACfg.UpsamplePhase;
      ResamplerCfg.DownsamplePhase := ACfg.DownsamplePhase;
      ResamplerCfg.Bandwidth       := ACfg.ResampleBandWidth;
      ResamplerCfg.AntiAlias       := ACfg.ResampleAntiAlias;

      // TResamplerSource.Create takes ownership of Res
      // immediately on entry (and frees Res via TResamplerSource.Destroy if
      // an exception occurs inside the constructor). Do not double-free Res!
      TempResampler := TResamplerSource.Create(Res, FinalRate, ResamplerCfg);
      TResamplerSource(TempResampler).OnFloatDSP := AFloatDSP;
      Res := TempResampler;
    end;
  end;

  // Wrap mono PCM in TMonoToStereoSource here so
  // mono-to-stereo allocation never happens inside FLock on the render thread.
  if Res.GetChannels = 1 then
    Res := TMonoToStereoSource.Create(Res);

  // PCM to DSD: the last stage (it owns Res from its first statement on)
  if ToDsd > 0 then
    Res := TPcmToDsdSource.Create(Res, ToDsd, AFloatDSP);

  // 3. Finalize and return
  OutRate := Res.GetSampleRate;
  Result  := Res;
end;

function PrepareNextSource(const AParams: TNextPrepareParams; const AFileName: string;
  out APrep: TPreparedNext): Boolean;
var
  NewSource : TAudioSource;
  Wrapped   : TAudioSource;
  TempIn    : integer;
  TempOut   : integer;
  TempGain  : double;
  TempPeak  : double;
begin
  APrep           := Default(TPreparedNext);
  APrep.FileName  := AFileName;
  APrep.StreamId  := AParams.StreamId;
  APrep.DsdGainDB := AParams.DsdGainDB;
  Result          := False;

  try
    NewSource := CreateSourceFor(AParams.Config, AParams.DsdGainDB, AParams.FloatDSP,
                   AFileName, TempIn, TempOut);
  except
    Exit;
  end;

  // Unsupported file type: nothing to queue
  if NewSource = nil then
    Exit(True);

  // Protect NewSource against exceptions during ReplayGain parsing
  try
    CalcReplayGainForFile(AParams.Config, AParams.DsdGainDB, AFileName, TempGain, TempPeak, APrep.HasGain);
    APrep.RGFactor := CalcRGFactor(AParams.Config, TempGain, TempPeak);
    APrep.HeadKey  := CalcHeadroomKey(AParams.Config, AFileName, TempIn, TempOut);

    // Match the negotiated WASAPI bit depth here, outside
    // FLock, exactly as CommitSeamlessSwap would (it keeps its own check as a
    // fallback, e.g. if the depth changes after a rate switch)
    if AParams.NegotiatedBits > 0 then
      NewSource.SetTargetBitDepth(AParams.NegotiatedBits);
  except
    NewSource.Free;
    Exit;
  end;

  if (AParams.NegotiatedBits > 0) and (NewSource.GetBitsPerSample <> AParams.NegotiatedBits) then
  begin
    try
      Wrapped := TBitDepthConverterSource.Create(NewSource, AParams.NegotiatedBits);
    except
      // The converter takes ownership on entry; if its constructor raises,
      // its destructor has already freed NewSource. Do not free it again.
      Exit;
    end;
    NewSource := Wrapped;
  end;

  APrep.Source  := NewSource;
  APrep.InRate  := TempIn;
  APrep.OutRate := TempOut;
  APrep.GainDB  := TempGain;
  APrep.Peak    := TempPeak;
  APrep.IsDSD   := IsDSDFile(AFileName);
  Result        := True;
end;

procedure FreePreparedNext(var APrep: TPreparedNext);
begin
  FreeAndNil(APrep.Source);
end;

end.