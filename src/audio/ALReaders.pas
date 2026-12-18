unit ALReaders;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALReaders
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The audio sources of the play thread, the ReplayGain scan and the
  converter: one per file format (WAV, AIFF, FLAC, Apple Lossless, Monkey's
  Audio, WMA Lossless, MP3, AAC, Ogg Vorbis, Opus; DSF and DFF as DoP in
  TDsfSource), DSD converted to PCM (TDsdToPcmSource, TDsdMixSource for more
  than two channels), and the stages a chain is built of: the downmix of PCM
  with more than two channels, one track of a cue sheet, the resampler, the
  bit depth and mono to stereo.
  File names are UTF-8.
==============================================================================}

interface

uses
  Classes, SysUtils, Math, ALReaderWAV, ALReaderAIFF, ALReaderALAC, ALReaderAPE, ALReaderMP3, ALReaderAAC, ALReaderVorbis, ALReaderOpus, ALReaderWma, ALReaderFLAC, ALReaderDSF,
  AuResample,      // the built-in resampler
  ALAudioTypes;

const
  DOWNMIX_MAX_CHANNELS = 8;

type
  // One weight per input channel
  TDownmixWeights = array[0..DOWNMIX_MAX_CHANNELS - 1] of double;

  TRateMap = record
    InRate: integer;
    OutRate: integer;
  end;
  TRateMapArray = array of TRateMap;

  { TAudioSource }

  TAudioSource = class
  protected
    FClipped: boolean;
    FTargetBits: word; // the bit depth the device was opened with (WASAPI or ASIO)
  public
    function GetSampleRate: cardinal; virtual; abstract;
    function GetChannels: word; virtual; abstract;
    function GetBitsPerSample: word; virtual; abstract;
    function IsDoP: boolean; virtual;
    function GetDoPMarker: byte; virtual;
    procedure SetDoPMarker(Value: byte); virtual;
    function GetProgress: double; virtual; abstract;
    function GetDuration: double; virtual; abstract;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; virtual; abstract;
    procedure Seek(Percent: double); virtual; abstract;
    function CheckClipping: boolean; virtual;
    procedure PrepareGapless(Previous: TAudioSource); virtual;

    procedure SetDSDGain(GainDB: double); virtual;
    procedure SetTargetBitDepth(Bits: word); virtual;
    // Tunnels through the stages that wrap a source (bit depth, mono to
    // stereo, resampler, downmix, cue window), so PrepareGapless always finds
    // its matching layer
    function FindLayer(AClass: TClass): TAudioSource; virtual;
    // What each channel of a source with more than two is, when the format
    // does not store them in the usual order (nil: the usual order)
    function ChannelRoles: TChannelRoles; virtual;
  end;

  TWavSource = class(TAudioSource)
  private
    FReader: TWavReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function ChannelRoles: TChannelRoles; override;
  end;

  TAiffSource = class(TAudioSource)
  private
    FReader: TAiffReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function ChannelRoles: TChannelRoles; override;
  end;

  TAlacSource = class(TAudioSource)
  private
    FReader: TAlacReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function ChannelRoles: TChannelRoles; override;
    function DamagedFrames: Integer;
  end;

  // WMA Lossless (.wma)
  TWmaSource = class(TAudioSource)
  private
    FReader: TWmaReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function ChannelRoles: TChannelRoles; override;
    function DamagedFrames: Integer;
  end;

  // Monkey's Audio (.ape)
  TApeSource = class(TAudioSource)
  private
    FReader: TApeReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function DamagedFrames: Integer;
  end;

  TAacSource = class(TAudioSource)
  private
    FReader: TAacReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
  end;

  TMp3Source = class(TAudioSource)
  private
    FReader: TMp3Reader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
  end;

  // Ogg Opus (.opus, and .ogg / .oga that hold Opus); always 48 kHz
  TOpusSource = class(TAudioSource)
  private
    FReader: TOpusReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function ChannelRoles: TChannelRoles; override;
    function DamagedFrames: Integer;
  end;

  // Ogg Vorbis (.ogg, .oga)
  TVorbisSource = class(TAudioSource)
  private
    FReader: TVorbisReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function ChannelRoles: TChannelRoles; override;
    function DamagedFrames: Integer;
  end;

  TFlacSource = class(TAudioSource)
  private
    FReader: TFlacReader;
    FDuration: Double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    function DamagedFrames: Integer;
  end;

  { TDsfSource }

  TDsfSource = class(TAudioSource)
  private
    FReader: TDsfReader;
    FDuration: double;
  public
    constructor Create(const f: string);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function IsDoP: boolean; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    function GetDoPMarker: byte; override;
    procedure SetDoPMarker(Value: byte); override;
    property Reader: TDsfReader read FReader;
  end;

  { TDsdToPcmSource }

  TDsdToPcmSource = class(TAudioSource)
  private
    FSource: TAudioSource;
    FInputBuffer: array of byte;
    FGainLinear: double;
    FFadeInSamples: integer;
    FApplyLPF: Boolean;
    // From the output rate (constructor): the DC blocker's pole
    // and the fade-in length, so both act the same at every DSD rate
    FDcPole: double;
    FFadeLength: integer;
    FInvFadeLength: double;

    // 256 bytes (2048 bits/taps) for DSD64/128/256/512 support
    // As a ring written twice (at P and P + 256), so the
    // window - FHistL[FHistPos] .. FHistL[FHistPos + 255], oldest first - is
    // always in one piece (nothing is moved per sample)
    FHistL: array[0..511] of byte;
    FHistR: array[0..511] of byte;
    FHistPos: integer;
    FLookupFIR: array[0..255, 0..255] of double;

    FLastInL, FLastInR: double;
    FDcOutL, FDcOutR: double;

    // The output is the DSD rate / (32 x FDecim) (1, 2, 4, 8;
    // SetOutputRate)
    FDecim: integer;

    procedure InitLookupTable;
    procedure InitRateDependent;
  protected
    // The channel counts of the file this converter is for
    function AcceptsChannels(ACount: integer): Boolean; virtual;
  public
    constructor Create(const FileName: string; GaindB: Integer; ApplyLPF: Boolean);
    destructor Destroy; override;
    { Decimates straight to ARate (the DSD rate / 64, / 128
      or / 256) when the DSD filter alone keeps it free of aliasing; then no
      resampler is needed after it (DSD512 -> 352.8 kHz: one filter instead
      of two, about three times less work). False: unchanged (DSD rate / 32).
      Before the first ReadData only. }
    function SetOutputRate(ARate: cardinal): Boolean;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function IsDoP: boolean; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    procedure SetDSDGain(GainDB: double); override;
  end;

  { TDsdMixSource }

  // A DSD file of more than two channels as stereo PCM. Bit streams cannot
  // be added, so every channel is converted with the filter of
  // TDsdToPcmSource and the sums are made from the unrounded values, with the
  // weights of TDownmixSource, scaled down by MakeupGain. Such a file is PCM
  // whatever the setting for DSD says.
  TDsdMixSource = class(TDsdToPcmSource)
  private
    FMixCh: integer;
    FRaw: array of byte;
    FHist: array[0..DOWNMIX_MAX_CHANNELS - 1] of array[0..511] of byte;
    FLastIn, FDcOut: array[0..DOWNMIX_MAX_CHANNELS - 1] of double;
    FCoefL, FCoefR: TDownmixWeights;
    FMakeup: double;
    procedure ClearMixState;
  protected
    function AcceptsChannels(ACount: integer): Boolean; override;
  public
    constructor Create(const FileName: string; ApplyLPF: Boolean);
    function GetChannels: word; override;
    function ReadData(Buffer: Pointer; BytesToRead: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    property SourceChannels: integer read FMixCh;
    property MakeupGain: double read FMakeup;
  end;

  // Hook to run 64-bit float DSP, headroom, and single-pass
  // dithering before FOutputBufferFloat is quantized to integer PCM
  TResamplerFloatDSPProc = procedure(Buffer: PDouble; FrameCount, Channels, OutBits: Integer;
                                     out OutClipped: Boolean) of object;

  { TResamplerSource }

  TResamplerSource = class(TAudioSource)
  private
    FBaseSource: TAudioSource;
    // The built-in converter (AuResample)
    FResamplerState: TAuStreamResampler;
    FInputBufferFloat: array of double;
    FOutputBufferFloat: array of double;
    FInternalBufferInt: array of byte;
    FLeftoverBuffer: array of double;
    FLeftoverCount: integer;
    // The converter got its Flush at the end of the file
    // (its FFT stages compute their last block then)
    FEndFlushed: Boolean;
    FRatio: double;
    FTargetRate: cardinal;
    FConfig: TResamplerConfig;
    FDitherSeed: cardinal;
    FOnFloatDSP: TResamplerFloatDSPProc;
    FFloatOut: Boolean;
    procedure CreateResamplerState;
  public
    constructor Create(Base: TAudioSource; TargetRate: Cardinal;
                       const Config: TResamplerConfig);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    procedure SetDSDGain(GainDB: double); override;
    procedure SetTargetBitDepth(Bits: word); override;
    function CheckClipping: boolean; override;
    function FindLayer(AClass: TClass): TAudioSource; override;
    // Bit depth of the wrapped source (what the file holds; the resampler
    // itself hands out the device's depth)
    function GetSourceBitsPerSample: word;

    property OnFloatDSP: TResamplerFloatDSPProc read FOnFloatDSP write FOnFloatDSP;
    { ReadData hands out doubles (8 bytes a sample) on the scale of 32-bit
      PCM, not rounded and not limited to full scale: for a reader that can
      take what lies above it (the PCM to DSD converter) }
    property FloatOut: Boolean read FFloatOut write FFloatOut;
  end;

  { TBitDepthConverterSource }

  TBitDepthConverterSource = class(TAudioSource)
  private
    FBaseSource: TAudioSource;
    FTempBuffer: array of byte;
    FDitherSeed: cardinal;
  public
    constructor Create(Base: TAudioSource; TargetBits: word);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    procedure SetDSDGain(GainDB: double); override;
    function IsDoP: boolean; override;
    function CheckClipping: boolean; override;
    function GetDoPMarker: byte; override;
    procedure SetDoPMarker(Value: byte); override;
    function FindLayer(AClass: TClass): TAudioSource; override;
    // Bit depth of the wrapped source (before the conversion)
    function GetSourceBitsPerSample: word;
  end;

  { TMonoToStereoSource }

  TMonoToStereoSource = class(TAudioSource)
  private
    FBaseSource: TAudioSource;
    FTempBuffer: array of byte;
  public
    constructor Create(Base: TAudioSource);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    procedure SetDSDGain(GainDB: double); override;
    function IsDoP: boolean; override;
    function CheckClipping: boolean; override;
    function GetDoPMarker: byte; override;
    procedure SetDoPMarker(Value: byte); override;
    procedure SetTargetBitDepth(Bits: word); override;
    function FindLayer(AClass: TClass): TAudioSource; override;
  end;

  { TDownmixSource }

  // PCM with more than two channels, mixed to stereo: the front channels at
  // full level, the centre and each surround channel at -3 dB into its side
  // (a single rear channel at -6 dB into both), the LFE channel left out
  // (ITU-R BS.775). The sum is scaled down by MakeupGain, the largest it can
  // become, so it never clips here; the play thread gives that gain back
  // together with the volume, where the headroom watches the peaks. The
  // output is 32 bit, so the weighted sums keep their fractions.
  TDownmixSource = class(TAudioSource)
  private
    FBaseSource: TAudioSource;
    FTempBuffer: array of byte;
    FInChannels: integer;
    FCoefL, FCoefR: TDownmixWeights;
    FMakeup: double;
  public
    constructor Create(Base: TAudioSource);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    function FindLayer(AClass: TClass): TAudioSource; override;
    // Channels and bit depth of the wrapped source
    property SourceChannels: integer read FInChannels;
    function SourceBits: integer;
    // What the mix was scaled down by (1 or more)
    property MakeupGain: double read FMakeup;
  end;

  { TCueWindowSource }

  // One track of a cue sheet: the part of a PCM source from one sample to
  // another. It begins and ends at exactly those samples, so the tracks of
  // a sheet played one after the other are the file itself. Progress,
  // length and seeking are the track's.
  TCueWindowSource = class(TAudioSource)
  private
    FBaseSource: TAudioSource;
    FFrameBytes: integer;
    FTotal: int64;            // frames of the whole source
    FFirst, FLast: int64;     // the track: from FFirst up to (not including) FLast
    FPos: int64;              // the frame read next
    FDrop: array of byte;
    procedure GoToFrame(AFrame: int64);
  public
    // AStart, AEnd: in CD frames (75 to the second) from the start of the
    // source; AEnd < 0: the end of the source. Owns Base from its first
    // statement on.
    constructor Create(Base: TAudioSource; AStart, AEnd: int64);
    destructor Destroy; override;
    function GetSampleRate: cardinal; override;
    function GetChannels: word; override;
    function GetBitsPerSample: word; override;
    function GetProgress: double; override;
    function GetDuration: double; override;
    function ReadData(B: Pointer; len: integer): integer; override;
    procedure Seek(Percent: double); override;
    procedure PrepareGapless(Previous: TAudioSource); override;
    function CheckClipping: boolean; override;
    function FindLayer(AClass: TClass): TAudioSource; override;
    function ChannelRoles: TChannelRoles; override;
  end;

// The weights of AChannels input channels (3 .. DOWNMIX_MAX_CHANNELS, in the
// usual order of WAV: L R C LFE ...) for the left and the right output, and
// ANorm, the largest sum of weights of one side; for a source that does not
// say what its channels are. More channels than that: only the first two
// are used.
procedure DownmixMatrix(AChannels: integer;
  out ACoefL, ACoefR: TDownmixWeights; out ANorm: double);
// The same from what each channel is (a source's ChannelRoles, a DSD file's
// channel names). False when ARoles does not hold a left and a right
// channel: the caller then takes DownmixMatrix by the count.
function DownmixWeights(const ARoles: TChannelRoles;
  out ACoefL, ACoefR: TDownmixWeights; out ANorm: double): Boolean;
// "5.1", "quadraphonic", "7.1" ... for a channel count above two
function ChannelLayoutName(AChannels: integer): string;
// The channels a DSF or DFF file holds (only its header is read); 0 when it
// cannot be read
function DsdFileChannels(const AFileName: string): integer;
// The frames or packets of ASource's file that were damaged and given as
// silence so far (FLAC, Apple Lossless, Monkey's Audio, WMA Lossless, Ogg
// Vorbis and Opus; 0 for every other source)
function DamagedFramesOf(ASource: TAudioSource): Integer;
{ What the channels of a Vorbis stream are, in the order the format stores
  them (the centre between left and right); nil for one and two channels
  and for a count the format gives no order for }
function VorbisChannelRoles(AChannels: integer): TChannelRoles;
// The mix a source chain makes of a file with more than two channels: its
// channel count (0 = none), the bit depth of the file (1 for DSD) and what
// the sum was scaled down by
function DownmixOf(ASource: TAudioSource; out ASourceBits: integer; out AMakeup: double): integer;

const
  // DSD-to-PCM (TDsdToPcmSource), the same at every DSD rate
  DSD_DC_BLOCK_HZ = 2.0;   // the DC blocker's -3 dB point
  DSD_FADE_IN_MS  = 100;   // anti-pop fade-in after start / seek

// For TDsdToPcmSource's PCM output rate AOutRate: the pole of its
// first-order DC blocker, so that its -3 dB point is DSD_DC_BLOCK_HZ at every
// DSD rate (a fixed pole of 0.9995 would double it with every DSD rate: 7 Hz
// at DSD64, 28 Hz at DSD256, audible as weaker deep bass), and the fade-in
// length in samples (DSD_FADE_IN_MS at every rate)
function DsdDcBlockPole(AOutRate: Cardinal): Double;
function DsdFadeInSamples(AOutRate: Cardinal): Integer;

implementation

uses
  uAppStrings, uAppConsts;

const
  // ===========================================================================
  // PCM Integer & Floating-Point Rails / Scale Factors
  // ===========================================================================
  PCM16_MAX_FLT       = 32767.0;
  PCM16_MIN_FLT       = -32768.0;
  PCM16_SCALE_FLT     = 32768.0;
  INV_PCM16_FLT       = 1.0 / PCM16_SCALE_FLT;

  PCM24_MAX_INT       = 8388607;
  PCM24_MIN_INT       = -8388608;
  PCM24_MAX_FLT       = 8388607.0;
  PCM24_MIN_FLT       = -8388608.0;
  PCM24_SCALE_FLT     = 8388608.0;
  INV_PCM24_FLT       = 1.0 / PCM24_SCALE_FLT;
  PCM24_SIGN_BIT      = $800000;
  PCM24_SIGN_EXT_MASK = Integer($FF000000);

  PCM32_MAX_INT       = 2147483647;
  PCM32_MIN_INT       = -2147483648;
  PCM32_MAX_FLT       = 2147483647.0;
  PCM32_MIN_FLT       = -2147483648.0;
  PCM32_SCALE_FLT     = 2147483648.0;
  INV_PCM32_FLT       = 1.0 / PCM32_SCALE_FLT;

  // ===========================================================================
  // TPDF Dither & Integer Rounding Constants
  // ===========================================================================
  TPDF_DITHER_SCALE   = 1.0 / 2147483648.0; // 2^-31 scale for 31-bit PRNG diff
  DEFAULT_PRNG_SEED   = $A341316C;
  ROUND_BIAS_8BIT     = 128;                // Half-LSB bias before shr 8
  ROUND_BIAS_16BIT    = 32768;              // Half-LSB bias before shr 16

  // ===========================================================================
  // DoP & DSD-to-PCM Decimation Constants
  // ===========================================================================
  DOP_MARKER_DEFAULT    = $05;
  DOP_DECIMATE_IN_BYTES = 12;               // 2 DoP stereo frames (32 DSD bits/ch)
  PCM32_STEREO_BYTES    = 8;                // 1 stereo 32-bit PCM frame (2 * 4 bytes)

  DSD_FIR_TAPS          = 2048;             // 2048-tap Blackman symmetric FIR
  DSD_FIR_BYTES         = 256;              // 2048 bits / 8 bits per byte


  DSD_IN_CHUNK_FRAMES   = 8192;             // 8,192 frames * 12 B = 96 KB L2 chunk
  // The fade-in length and the DC blocker pole come from the
  // output rate (DsdFadeInSamples, DsdDcBlockPole; DSD_FADE_IN_MS / DSD_DC_BLOCK_HZ)
  DSD_LPF_CUTOFF_HZ     = 30000.0;          // 30 kHz ultrasonic low-pass cutoff
  DSD_DEFAULT_RAW_RATE  = 2822400.0;        // DSD64 raw bit rate (64 * 44.1 kHz)
  DSD_FALLBACK_PCM_RATE = 88200;

  // ===========================================================================
  // Resampler & Converter Buffer Constants
  // ===========================================================================
  RESAMP_IN_BUF_SAMPLES  = 16384;
  RESAMP_OUT_BUF_SAMPLES = 65536;
  RESAMP_INT_BUF_BYTES   = RESAMP_IN_BUF_SAMPLES * 4;
  RESAMPLER_LOOKAHEAD_FRAMES  = 512;

  RESAMPLER_MIN_BANDWIDTH     = 70.0;
  RESAMPLER_MAX_BANDWIDTH     = 99.0;
  RESAMPLER_MIN_ANTIALIAS     = 100.0;
  RESAMPLER_MAX_ANTIALIAS     = 120.0;

  CONV_TEMP_BUF_BYTES    = 65536;           // 64 KB L2-cache-friendly slice buffer

// =============================================================================
// TPDF DITHER: Lock-free Xorshift32 Triangular PDF generator (-1.0..+1.0 LSB)
// =============================================================================
function NextTPDFDither(var Seed: cardinal): double; inline;
var
  R1, R2: cardinal;
begin
  Seed := Seed xor (Seed shl 13);
  Seed := Seed xor (Seed shr 17);
  Seed := Seed xor (Seed shl 5);
  R1   := Seed;

  Seed := Seed xor (Seed shl 13);
  Seed := Seed xor (Seed shr 17);
  Seed := Seed xor (Seed shl 5);
  R2   := Seed;

  Result := (Integer(R1 shr 1) - Integer(R2 shr 1)) * TPDF_DITHER_SCALE;
end;

{ TAudioSource }

function TAudioSource.IsDoP: boolean;
begin
  Result := False;
end;

function TAudioSource.CheckClipping: boolean;
begin
  Result   := FClipped;
  FClipped := False;
end;

procedure TAudioSource.PrepareGapless(Previous: TAudioSource);
begin
end;

procedure TAudioSource.SetDSDGain(GainDB: double);
begin
end;

procedure TAudioSource.SetTargetBitDepth(Bits: word);
begin
  FTargetBits := Bits;
end;

function TAudioSource.GetDoPMarker: byte;
begin
  Result := $05;
end;

procedure TAudioSource.SetDoPMarker(Value: byte);
begin
end;

function TAudioSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then
    Result := Self
  else
    Result := nil;
end;

function TAudioSource.ChannelRoles: TChannelRoles;
begin
  Result := nil;
end;

{ TWavSource }

constructor TWavSource.Create(const f: string);
var
  Denom: Int64;
begin
  inherited Create;
  FReader := TWavReader.Create(f);
  FClipped := False;

  Denom := Int64(FReader.SampleRate) * Int64(FReader.Channels * (FReader.BitsPerSample div 8));
  if Denom > 0 then
    FDuration := FReader.DataSize / Denom
  else
    FDuration := 0.0;
end;

destructor TWavSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TWavSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TWavSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TWavSource.ChannelRoles: TChannelRoles;
begin
  Result := FReader.Roles;
end;

function TWavSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TWavSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TWavSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TWavSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TWavSource.Seek(Percent: double);
begin
  // Clamp seek range to 0.0..1.0
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

{ TAlacSource }

constructor TAlacSource.Create(const f: string);
var
  BytesPerSec: Int64;
begin
  inherited Create;
  FReader  := TAlacReader.Create(f);
  FClipped := False;
  BytesPerSec := Int64(FReader.SampleRate) * FReader.Channels * (FReader.BitsPerSample div 8);
  if BytesPerSec > 0 then
    FDuration := FReader.DataSize / BytesPerSec
  else
    FDuration := 0.0;
end;

destructor TAlacSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TAlacSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TAlacSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TAlacSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TAlacSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TAlacSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TAlacSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TAlacSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

function TAlacSource.DamagedFrames: Integer;
begin
  Result := FReader.DamagedFrames;
end;

function TFlacSource.DamagedFrames: Integer;
begin
  Result := FReader.DamagedFrames;
end;

{ The frames or packets of ASource's file that were damaged and given as
  silence so far (FLAC, Apple Lossless, Monkey's Audio, WMA Lossless, Ogg
  Vorbis and Opus; 0 for every other source) }
function DamagedFramesOf(ASource: TAudioSource): Integer;
var
  L: TAudioSource;
begin
  Result := 0;
  if ASource = nil then Exit;
  L := ASource.FindLayer(TFlacSource);
  if L <> nil then Exit(TFlacSource(L).DamagedFrames);
  L := ASource.FindLayer(TAlacSource);
  if L <> nil then Exit(TAlacSource(L).DamagedFrames);
  L := ASource.FindLayer(TApeSource);
  if L <> nil then Exit(TApeSource(L).DamagedFrames);
  L := ASource.FindLayer(TWmaSource);
  if L <> nil then Exit(TWmaSource(L).DamagedFrames);
  L := ASource.FindLayer(TVorbisSource);
  if L <> nil then Exit(TVorbisSource(L).DamagedFrames);
  L := ASource.FindLayer(TOpusSource);
  if L <> nil then Result := TOpusSource(L).DamagedFrames;
end;

{ TWmaSource }

constructor TWmaSource.Create(const f: string);
begin
  inherited Create;
  FReader  := TWmaReader.Create(f);
  FClipped := False;
  if FReader.SampleRate > 0 then
    FDuration := FReader.TotalFrames / FReader.SampleRate
  else
    FDuration := 0.0;
end;

destructor TWmaSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TWmaSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TWmaSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TWmaSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TWmaSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TWmaSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TWmaSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TWmaSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

{ The speakers the stream names for its channels; without them the count
  decides }
function TWmaSource.ChannelRoles: TChannelRoles;
begin
  Result := RolesOfChannelMask(FReader.ChannelMask, FReader.Channels);
end;

function TWmaSource.DamagedFrames: Integer;
begin
  Result := FReader.DamagedFrames;
end;

{ TApeSource }
constructor TApeSource.Create(const f: string);
var
  BytesPerSec: Int64;
begin
  inherited Create;
  FReader  := TApeReader.Create(f);
  FClipped := False;
  BytesPerSec := Int64(FReader.SampleRate) * FReader.Channels * (FReader.BitsPerSample div 8);
  if BytesPerSec > 0 then
    FDuration := FReader.DataSize / BytesPerSec
  else
    FDuration := 0.0;
end;

destructor TApeSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TApeSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TApeSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TApeSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TApeSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TApeSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TApeSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TApeSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

function TApeSource.DamagedFrames: Integer;
begin
  Result := FReader.DamagedFrames;
end;

function TAlacSource.ChannelRoles: TChannelRoles;
begin
  Result := FReader.Roles;
end;

{ TAacSource }

constructor TAacSource.Create(const f: string);
begin
  inherited Create;
  FReader  := TAacReader.Create(f);
  FClipped := False;
  if FReader.SampleRate > 0 then
    FDuration := FReader.TotalFrames / FReader.SampleRate
  else
    FDuration := 0.0;
end;

destructor TAacSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TAacSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TAacSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TAacSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TAacSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TAacSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TAacSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TAacSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

{ TMp3Source }

constructor TMp3Source.Create(const f: string);
begin
  inherited Create;
  FReader  := TMp3Reader.Create(f);
  FClipped := False;
  if FReader.SampleRate > 0 then
    FDuration := FReader.TotalFrames / FReader.SampleRate
  else
    FDuration := 0.0;
end;

destructor TMp3Source.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TMp3Source.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TMp3Source.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TMp3Source.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TMp3Source.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TMp3Source.GetDuration: double;
begin
  Result := FDuration;
end;

function TMp3Source.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TMp3Source.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

function VorbisChannelRoles(AChannels: integer): TChannelRoles;
const
  L3: array[0..2] of TChannelRole = (chLeft, chCentre, chRight);
  L4: array[0..3] of TChannelRole = (chLeft, chRight, chSurroundLeft, chSurroundRight);
  L5: array[0..4] of TChannelRole = (chLeft, chCentre, chRight, chSurroundLeft, chSurroundRight);
  L6: array[0..5] of TChannelRole = (chLeft, chCentre, chRight, chSurroundLeft, chSurroundRight, chLfe);
  L7: array[0..6] of TChannelRole = (chLeft, chCentre, chRight, chSurroundLeft, chSurroundRight, chRear, chLfe);
  // 7.1: the sides, then the rears
  L8: array[0..7] of TChannelRole = (chLeft, chCentre, chRight, chSurroundLeft, chSurroundRight,
                                    chSurroundLeft, chSurroundRight, chLfe);

  function Copied(const A: array of TChannelRole): TChannelRoles;
  var
    I: integer;
  begin
    Result := nil;
    SetLength(Result, Length(A));
    for I := 0 to High(A) do
      Result[I] := A[I];
  end;

begin
  case AChannels of
    3: Result := Copied(L3);
    4: Result := Copied(L4);
    5: Result := Copied(L5);
    6: Result := Copied(L6);
    7: Result := Copied(L7);
    8: Result := Copied(L8);
  else
    Result := nil;
  end;
end;

{ TVorbisSource }

constructor TVorbisSource.Create(const f: string);
begin
  inherited Create;
  FReader  := TVorbisReader.Create(f);
  FClipped := False;
  if FReader.SampleRate > 0 then
    FDuration := FReader.TotalFrames / FReader.SampleRate
  else
    FDuration := 0.0;
end;

destructor TVorbisSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TVorbisSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TVorbisSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TVorbisSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TVorbisSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TVorbisSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TVorbisSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TVorbisSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

function TVorbisSource.DamagedFrames: Integer;
begin
  Result := FReader.DamagedFrames;
end;

function TVorbisSource.ChannelRoles: TChannelRoles;
begin
  Result := VorbisChannelRoles(FReader.Channels);
end;

{ TOpusSource }

constructor TOpusSource.Create(const f: string);
begin
  inherited Create;
  FReader  := TOpusReader.Create(f);
  FClipped := False;
  FDuration := FReader.TotalFrames / OPUS_RATE;
end;

destructor TOpusSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TOpusSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TOpusSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TOpusSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TOpusSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TOpusSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TOpusSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TOpusSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

function TOpusSource.DamagedFrames: Integer;
begin
  Result := FReader.DamagedFrames;
end;

// the channels of an Opus file are in the order of Ogg Vorbis
function TOpusSource.ChannelRoles: TChannelRoles;
begin
  Result := VorbisChannelRoles(FReader.Channels);
end;

{ TAiffSource }

constructor TAiffSource.Create(const f: string);
var
  BytesPerSec: Int64;
begin
  inherited Create;
  FReader  := TAiffReader.Create(f);
  FClipped := False;
  BytesPerSec := Int64(FReader.SampleRate) * FReader.Channels * (FReader.BitsPerSample div 8);
  if BytesPerSec > 0 then
    FDuration := FReader.DataSize / BytesPerSec
  else
    FDuration := 0.0;
end;

destructor TAiffSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TAiffSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TAiffSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TAiffSource.ChannelRoles: TChannelRoles;
begin
  Result := FReader.Roles;
end;

function TAiffSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TAiffSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TAiffSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TAiffSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TAiffSource.Seek(Percent: double);
begin
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

{ TFlacSource }

constructor TFlacSource.Create(const f: string);
var
  Denom: Int64;
begin
  inherited Create;
  FReader := TFlacReader.Create(f);
  FClipped := False;

  Denom := Int64(FReader.SampleRate) * Int64(FReader.Channels) * (FReader.BitsPerSample div 8);
  if Denom > 0 then
    FDuration := FReader.DataSize / Denom
  else
    FDuration := 0.0;
end;

destructor TFlacSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TFlacSource.GetSampleRate: cardinal;
begin
  Result := FReader.SampleRate;
end;

function TFlacSource.GetChannels: word;
begin
  Result := FReader.Channels;
end;

function TFlacSource.GetBitsPerSample: word;
begin
  Result := FReader.BitsPerSample;
end;

function TFlacSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TFlacSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TFlacSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TFlacSource.Seek(Percent: double);
begin
  // Clamp seek range to 0.0..1.0
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

{ TDsfSource }

constructor TDsfSource.Create(const f: string);
var
  BytesPerSec: int64;
begin
  inherited Create;
  FReader := TDsfReader.Create(f);
  FClipped := False;

  if (FReader.DataSize > 0) and (FReader.GetSampleRate > 0) then
  begin
    BytesPerSec := int64(FReader.GetSampleRate) * 4;
    FDuration   := FReader.DataSize / BytesPerSec;
  end
  else
    FDuration := 0.0;
end;

destructor TDsfSource.Destroy;
begin
  FReader.Free;
  inherited;
end;

function TDsfSource.GetSampleRate: cardinal;
begin
  Result := FReader.GetSampleRate;
end;

function TDsfSource.GetChannels: word;
begin
  Result := FReader.GetChannels;
end;

function TDsfSource.GetBitsPerSample: word;
begin
  Result := FReader.GetBitsPerSample;
end;

function TDsfSource.IsDoP: boolean;
begin
  Result := True;
end;

function TDsfSource.GetProgress: double;
begin
  Result := FReader.GetProgress;
end;

function TDsfSource.GetDuration: double;
begin
  Result := FDuration;
end;

function TDsfSource.ReadData(B: Pointer; len: integer): integer;
begin
  Result := FReader.ReadData(B, len);
end;

procedure TDsfSource.Seek(Percent: double);
begin
  // Clamp seek range to 0.0..1.0
  FReader.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

procedure TDsfSource.PrepareGapless(Previous: TAudioSource);
var
  PrevDsf: TDsfSource;
begin
  inherited PrepareGapless(Previous);

  if Assigned(Previous) then
  begin
    PrevDsf := TDsfSource(Previous.FindLayer(TDsfSource));
    if Assigned(PrevDsf) then
      Self.FReader.SetDoPMarker(PrevDsf.FReader.GetDoPMarker);
  end;
end;

function TDsfSource.GetDoPMarker: byte;
begin
  Result := FReader.GetDoPMarker;
end;

procedure TDsfSource.SetDoPMarker(Value: byte);
begin
  FReader.SetDoPMarker(Value);
end;

{ DSD-to-PCM rate rules }

function DsdDcBlockPole(AOutRate: Cardinal): Double;
begin
  if AOutRate = 0 then
    AOutRate := DSD_FALLBACK_PCM_RATE;
  // y[n] = x[n] - x[n-1] + p * y[n-1]: -3 dB at about fc for p = e^(-2 pi fc / fs)
  Result := Exp(-2.0 * Pi * DSD_DC_BLOCK_HZ / AOutRate);
end;

function DsdFadeInSamples(AOutRate: Cardinal): Integer;
begin
  if AOutRate = 0 then
    AOutRate := DSD_FALLBACK_PCM_RATE;
  Result := Round(AOutRate * (DSD_FADE_IN_MS / 1000.0));
  if Result < 1 then
    Result := 1;
end;

{ TDsdToPcmSource }

{ The 2048-tap FIR of both channels from the byte lookup
  table: ARows = FLookupFIR[0, 0] (256 rows of 256 doubles), AL / AR = the
  256-byte windows, oldest first. On its own, so the compiler keeps the
  pointers and sums in registers (inside ReadData it would reload Self and
  the row offset for every byte). Four partial sums per channel (byte J goes to sum
  J mod 4) break the chain of 256 dependent additions: about twice as fast.
  The result differs from one running sum only in the last bits of a double
  (rarely +-1 in the 32-bit output, about -186 dBFS). }
procedure DsdFirStereo(ARows: PDouble; AL, AR: PByte; out AOutL, AOutR: Double);
var
  J: Integer;
  L0, L1, L2, L3, R0, R1, R2, R3: Double;
begin
  L0 := 0.0; L1 := 0.0; L2 := 0.0; L3 := 0.0;
  R0 := 0.0; R1 := 0.0; R2 := 0.0; R3 := 0.0;
  for J := 0 to (DSD_FIR_BYTES div 4) - 1 do
  begin
    L0 := L0 + ARows[AL[0]];
    R0 := R0 + ARows[AR[0]];
    L1 := L1 + ARows[256 + AL[1]];
    R1 := R1 + ARows[256 + AR[1]];
    L2 := L2 + ARows[512 + AL[2]];
    R2 := R2 + ARows[512 + AR[2]];
    L3 := L3 + ARows[768 + AL[3]];
    R3 := R3 + ARows[768 + AR[3]];
    Inc(ARows, 1024);
    Inc(AL, 4);
    Inc(AR, 4);
  end;
  AOutL := (L0 + L1) + (L2 + L3);
  AOutR := (R0 + R1) + (R2 + R3);
end;

constructor TDsdToPcmSource.Create(const FileName: string; GaindB: Integer; ApplyLPF: Boolean);
begin
  inherited Create;
  FDecim  := 1;
  FSource := TDsfSource.Create(FileName);

  // The DoP rate of the DSF or DFF file and its channel count (two here,
  // more than two for TDsdMixSource: AcceptsChannels) are checked BEFORE the
  // FIR lookup table is built. If this raises, TDsdToPcmSource.Destroy
  // frees FSource.
  // Accept both the 44.1 kHz family (DSD64 = 176,400 Hz DoP) and the
  // 48 kHz family (DSD64 @ 3.072 MHz = 192,000 Hz DoP)
  if (FSource.GetSampleRate < 88200) or
     (((FSource.GetSampleRate mod RATE_FAMILY_44K) <> 0) and ((FSource.GetSampleRate mod RATE_FAMILY_48K) <> 0)) then
    raise EAudioEngineError.CreateTyped(aeAudioFail, ERR_DECODE_DSF_RATE);

  if not AcceptsChannels(FSource.GetChannels) then
    raise EAudioEngineError.CreateTyped(aeMultiChannel, ERR_DECODE_DSF_STEREO);

  // Fixed 96 KB DoP input buffer (8,192 stereo frames * 12 bytes)
  SetLength(FInputBuffer, DSD_IN_CHUNK_FRAMES * DOP_DECIMATE_IN_BYTES);
  FGainLinear := Power(10.0, GaindB / 20.0);
  FApplyLPF   := ApplyLPF;

  FillChar(FHistL, SizeOf(FHistL), 0);
  FillChar(FHistR, SizeOf(FHistR), 0);
  FHistPos := 0;

  InitLookupTable;
  InitRateDependent;

  FLastInL       := 0.0;
  FLastInR       := 0.0;
  FDcOutL        := 0.0;
  FDcOutR        := 0.0;
  FClipped       := False;
end;

destructor TDsdToPcmSource.Destroy;
begin
  FSource.Free;
  inherited;
end;

function TDsdToPcmSource.AcceptsChannels(ACount: integer): Boolean;
begin
  Result := ACount = 2;
end;

procedure TDsdToPcmSource.SetDSDGain(GainDB: double);
begin
  FGainLinear := Power(10.0, GainDB / 20.0);
end;

{ The same DC blocker corner and fade-in time at every DSD rate
  (also after SetOutputRate) }
procedure TDsdToPcmSource.InitRateDependent;
begin
  FDcPole        := DsdDcBlockPole(GetSampleRate);
  FFadeLength    := DsdFadeInSamples(GetSampleRate);
  FInvFadeLength := 1.0 / FFadeLength;
  FFadeInSamples := FFadeLength;
end;

function TDsdToPcmSource.SetOutputRate(ARate: cardinal): Boolean;
var
  Natural, F: cardinal;
  Fc, Tw: double;
begin
  Result := False;
  if (FSource = nil) or (ARate = 0) then
    Exit;
  Natural := FSource.GetSampleRate div 2;      // the DSD rate / 32
  if (ARate >= Natural) or ((Natural mod ARate) <> 0) then
    Exit;
  F := Natural div ARate;
  if (F > 8) or ((F and (F - 1)) <> 0) then
    Exit;
  { the images of the band fold back around ARate: the cut-off plus the
    filter's transition band (Blackman, 74 dB: 5.5 / N of the DSD rate) must
    end below ARate - cut-off. True with the 30 kHz low-pass for DSD512 ->
    352.8 / 176.4, DSD256 -> 176.4, DSD128 -> 88.2; never without it (its
    cut-off follows the output rate). }
  if FApplyLPF then
    Fc := DSD_LPF_CUTOFF_HZ
  else
    Fc := ARate * 0.45;
  Tw := 5.5 * (FSource.GetSampleRate * 16.0) / DSD_FIR_TAPS;
  if ARate < 2.0 * Fc + Tw then
    Exit;
  FDecim := Integer(F);
  InitLookupTable;
  InitRateDependent;
  Result := True;
end;

procedure TDsdToPcmSource.PrepareGapless(Previous: TAudioSource);
var
  Prev: TDsdToPcmSource;
begin
  if Assigned(Previous) then
  begin
    Prev := TDsdToPcmSource(Previous.FindLayer(TDsdToPcmSource));
    // The window holds DSD bytes: only from a stream of the
    // same DSD rate and decimation (another one starts with its fade-in)
    if Assigned(Prev) and (Prev.ClassType = Self.ClassType) and
       (Prev.FDecim = Self.FDecim) and Assigned(Prev.FSource) and
       (Prev.FSource.GetSampleRate = Self.FSource.GetSampleRate) then
    begin
      Self.FLastInL := Prev.FLastInL;
      Self.FLastInR := Prev.FLastInR;
      Self.FDcOutL  := Prev.FDcOutL;
      Self.FDcOutR  := Prev.FDcOutR;
      Move(Prev.FHistL[0], Self.FHistL[0], SizeOf(FHistL));
      Move(Prev.FHistR[0], Self.FHistR[0], SizeOf(FHistR));
      Self.FHistPos := Prev.FHistPos;
      Self.FFadeInSamples := 0;
    end;
  end;
end;

procedure TDsdToPcmSource.InitLookupTable;
var
  i, byteVal, bitIdx, tap: integer;
  x, fc, sumH, sincVal, window, sumVal, RawDsdRate: double;
  h: array[0..DSD_FIR_TAPS - 1] of double;
begin
  if Assigned(FSource) and (FSource.GetSampleRate > 0) then
    RawDsdRate := FSource.GetSampleRate * 16.0
  else
    RawDsdRate := DSD_DEFAULT_RAW_RATE;

  if FApplyLPF then
    fc := DSD_LPF_CUTOFF_HZ / RawDsdRate
  else
    fc := (GetSampleRate * 0.45) / RawDsdRate;

  // Ensure fc is strictly positive so sumH can never be 0.0
  if fc <= 0.0 then
    fc := DSD_LPF_CUTOFF_HZ / DSD_DEFAULT_RAW_RATE;

  sumH := 0.0;

  for i := 0 to DSD_FIR_TAPS - 1 do
  begin
    x       := i - ((DSD_FIR_TAPS - 1) * 0.5);
    sincVal := Sin(2.0 * Pi * fc * x) / (Pi * x);
    window  := 0.42 - 0.5 * Cos(2.0 * Pi * i / (DSD_FIR_TAPS - 1)) +
               0.08 * Cos(4.0 * Pi * i / (DSD_FIR_TAPS - 1));
    h[i]    := sincVal * window;
    sumH    := sumH + h[i];
  end;

  if Abs(sumH) < 1e-18 then
    sumH := 1.0;

  for i := 0 to DSD_FIR_TAPS - 1 do
    h[i] := h[i] / sumH;

  for i := 0 to DSD_FIR_BYTES - 1 do
  begin
    for byteVal := 0 to 255 do
    begin
      sumVal := 0.0;
      for bitIdx := 0 to 7 do
      begin
        tap := (i * 8) + bitIdx;
        if (byteVal and (1 shl (7 - bitIdx))) <> 0 then
          sumVal := sumVal + h[tap]
        else
          sumVal := sumVal - h[tap];
      end;
      FLookupFIR[i, byteVal] := sumVal;
    end;
  end;
end;

function TDsdToPcmSource.GetSampleRate: cardinal;
begin
  if Assigned(FSource) then
    Result := FSource.GetSampleRate div cardinal(2 * Max(1, FDecim))
  else
    Result := DSD_FALLBACK_PCM_RATE;
end;

function TDsdToPcmSource.GetChannels: word;
begin
  if Assigned(FSource) then
    Result := FSource.GetChannels
  else
    Result := 2;
end;

function TDsdToPcmSource.GetBitsPerSample: word;
begin
  Result := 32;
end;

function TDsdToPcmSource.IsDoP: boolean;
begin
  Result := False;
end;

function TDsdToPcmSource.GetProgress: double;
begin
  Result := FSource.GetProgress;
end;

function TDsdToPcmSource.GetDuration: double;
begin
  Result := FSource.GetDuration;
end;

procedure TDsdToPcmSource.Seek(Percent: double);
begin
  // Clamp seek range to 0.0..1.0
  FSource.Seek(EnsureRange(Percent, 0.0, 1.0));
  FillChar(FHistL, SizeOf(FHistL), 0);
  FillChar(FHistR, SizeOf(FHistR), 0);
  FHistPos       := 0;
  FFadeInSamples := FFadeLength;
  FLastInL       := 0.0;
  FLastInR       := 0.0;
  FDcOutL        := 0.0;
  FDcOutR        := 0.0;
end;

function TDsdToPcmSource.ReadData(Buffer: Pointer; BytesToRead: integer): integer;
var
  TotalSamplesNeeded, TotalSamplesDone, MaxChunkSamples,
  ChunkSamples, DoPBytesNeeded, BytesRead, SamplesRead, I: integer;
  InBytesPerOut, N, P: integer;
  PIn, PL, PR: pbyte;
  PO32: PInteger;
  ValL, ValR, DcCurrL, DcCurrR, ScaleFactor, FadeScale: double;
begin
  if BytesToRead <= 0 then
    Exit(0);

  TotalSamplesNeeded := BytesToRead div PCM32_STEREO_BYTES;
  if TotalSamplesNeeded <= 0 then
    Exit(0);

  // Process in fixed chunks that fit inside FInputBuffer (Zero SetLength)
  // 2 x FDecim DoP frames (12 x FDecim bytes) per output sample
  InBytesPerOut   := DOP_DECIMATE_IN_BYTES * FDecim;
  MaxChunkSamples := Length(FInputBuffer) div InBytesPerOut;
  if MaxChunkSamples <= 0 then
    Exit(0);

  TotalSamplesDone := 0;
  PO32             := PInteger(Buffer);
  ScaleFactor      := FGainLinear * PCM32_SCALE_FLT;

  while TotalSamplesDone < TotalSamplesNeeded do
  begin
    ChunkSamples := TotalSamplesNeeded - TotalSamplesDone;
    if ChunkSamples > MaxChunkSamples then
      ChunkSamples := MaxChunkSamples;

    DoPBytesNeeded := ChunkSamples * InBytesPerOut;
    BytesRead      := FSource.ReadData(@FInputBuffer[0], DoPBytesNeeded);
    if BytesRead <= 0 then
      Break;

    SamplesRead := BytesRead div InBytesPerOut;
    if SamplesRead <= 0 then
      Break;

    PIn := @FInputBuffer[0];

    for I := 0 to SamplesRead - 1 do
    begin
      // The new DSD bytes of this sample into the ring (per
      // DoP frame and channel the high byte is the earlier one); the window
      // is then the newest 256 bytes (2048 bits), oldest first
      for N := 1 to 2 * FDecim do
      begin
        P := FHistPos;
        FHistL[P] := PIn[1];  FHistL[P + DSD_FIR_BYTES] := PIn[1];
        FHistR[P] := PIn[4];  FHistR[P + DSD_FIR_BYTES] := PIn[4];
        P := (P + 1) and (DSD_FIR_BYTES - 1);
        FHistL[P] := PIn[0];  FHistL[P + DSD_FIR_BYTES] := PIn[0];
        FHistR[P] := PIn[3];  FHistR[P + DSD_FIR_BYTES] := PIn[3];
        FHistPos := (P + 1) and (DSD_FIR_BYTES - 1);
        Inc(PIn, DOP_DECIMATE_IN_BYTES div 2);
      end;
      PL := @FHistL[FHistPos];
      PR := @FHistR[FHistPos];
      DsdFirStereo(@FLookupFIR[0, 0], PL, PR, ValL, ValR);

      DcCurrL  := ValL - FLastInL + (FDcPole * FDcOutL);
      DcCurrR  := ValR - FLastInR + (FDcPole * FDcOutR);
      FLastInL := ValL;
      FLastInR := ValR;
      FDcOutL  := DcCurrL;
      FDcOutR  := DcCurrR;

      ValL := DcCurrL * ScaleFactor;
      ValR := DcCurrR * ScaleFactor;

      if FFadeInSamples > 0 then
      begin
        FadeScale := 1.0 - (FFadeInSamples * FInvFadeLength);
        ValL      := ValL * FadeScale;
        ValR      := ValR * FadeScale;
        Dec(FFadeInSamples);
      end;

      if ValL > PCM32_MAX_FLT then
      begin
        ValL     := PCM32_MAX_FLT;
        FClipped := True;
      end
      else if ValL < PCM32_MIN_FLT then
      begin
        ValL     := PCM32_MIN_FLT;
        FClipped := True;
      end;

      if ValR > PCM32_MAX_FLT then
      begin
        ValR     := PCM32_MAX_FLT;
        FClipped := True;
      end
      else if ValR < PCM32_MIN_FLT then
      begin
        ValR     := PCM32_MIN_FLT;
        FClipped := True;
      end;

      PO32^ := Round(ValL);
      Inc(PO32);
      PO32^ := Round(ValR);
      Inc(PO32);
    end;

    Inc(TotalSamplesDone, SamplesRead);

    if BytesRead < DoPBytesNeeded then
      Break;
  end;

  Result := TotalSamplesDone * PCM32_STEREO_BYTES;
end;

{ TDsdMixSource }

constructor TDsdMixSource.Create(const FileName: string; ApplyLPF: Boolean);
begin
  // The converter at 0 dB: the DSD gain is the play thread's, with the volume
  inherited Create(FileName, 0, ApplyLPF);
  FMixCh := TDsfSource(FSource).Reader.FileChannels;
  if not DownmixWeights(TDsfSource(FSource).Reader.Roles, FCoefL, FCoefR, FMakeup) then
    DownmixMatrix(FMixCh, FCoefL, FCoefR, FMakeup);
  // 4 x FDecim bytes of every channel per output sample
  SetLength(FRaw, DSD_IN_CHUNK_FRAMES * 4 * FMixCh);
  ClearMixState;
end;

function TDsdMixSource.AcceptsChannels(ACount: integer): Boolean;
begin
  Result := (ACount > 2) and (ACount <= DOWNMIX_MAX_CHANNELS);
end;

procedure TDsdMixSource.ClearMixState;
var
  C: integer;
begin
  for C := 0 to High(FHist) do
  begin
    FillChar(FHist[C], SizeOf(FHist[C]), 0);
    FLastIn[C] := 0.0;
    FDcOut[C]  := 0.0;
  end;
  FHistPos := 0;
end;

function TDsdMixSource.GetChannels: word;
begin
  Result := 2;
end;

procedure TDsdMixSource.Seek(Percent: double);
begin
  inherited Seek(Percent);   // the file's position and the fade-in
  ClearMixState;
end;

procedure TDsdMixSource.PrepareGapless(Previous: TAudioSource);
var
  Prev: TDsdMixSource;
  Layer: TAudioSource;
begin
  if not Assigned(Previous) then
    Exit;
  Layer := Previous.FindLayer(TDsdMixSource);
  if not Assigned(Layer) then
    Exit;
  Prev := TDsdMixSource(Layer);
  // The windows hold DSD bytes: only from a stream of the same channels,
  // DSD rate and decimation (another one starts with its fade-in)
  if (Prev.FMixCh = FMixCh) and (Prev.FDecim = FDecim) and Assigned(Prev.FSource) and
     (Prev.FSource.GetSampleRate = FSource.GetSampleRate) then
  begin
    Move(Prev.FHist, FHist, SizeOf(FHist));
    Move(Prev.FLastIn, FLastIn, SizeOf(FLastIn));
    Move(Prev.FDcOut, FDcOut, SizeOf(FDcOut));
    FHistPos       := Prev.FHistPos;
    FFadeInSamples := 0;
  end;
end;

function TDsdMixSource.ReadData(Buffer: Pointer; BytesToRead: integer): integer;
var
  SamplesWanted, SamplesDone, MaxChunk, Chunk, StepsPerOut, StepsRead, SamplesRead: integer;
  I, K, C, P: integer;
  PIn: pbyte;
  PO32: PInteger;
  B: byte;
  Val: array[0..DOWNMIX_MAX_CHANNELS - 1] of double;
  Dc, Dummy, SumL, SumR, Scale, FadeScale: double;
  Reader: TDsfReader;
begin
  Result := 0;
  if BytesToRead <= 0 then
    Exit;
  SamplesWanted := BytesToRead div PCM32_STEREO_BYTES;
  StepsPerOut   := 4 * FDecim;
  MaxChunk      := Length(FRaw) div (StepsPerOut * FMixCh);
  if (SamplesWanted <= 0) or (MaxChunk <= 0) then
    Exit;

  Reader      := TDsfSource(FSource).Reader;
  SamplesDone := 0;
  PO32        := PInteger(Buffer);
  Scale       := FGainLinear * PCM32_SCALE_FLT / FMakeup;

  while SamplesDone < SamplesWanted do
  begin
    Chunk := SamplesWanted - SamplesDone;
    if Chunk > MaxChunk then
      Chunk := MaxChunk;

    StepsRead   := Reader.ReadRaw(@FRaw[0], Chunk * StepsPerOut);
    SamplesRead := StepsRead div StepsPerOut;
    if SamplesRead <= 0 then
      Break;

    PIn := @FRaw[0];
    for I := 0 to SamplesRead - 1 do
    begin
      // The new bytes of every channel into its ring, oldest first; the
      // window is then the newest 256 bytes
      P := FHistPos;
      for K := 1 to StepsPerOut do
      begin
        for C := 0 to FMixCh - 1 do
        begin
          B := PIn[C];
          FHist[C][P] := B;
          FHist[C][P + DSD_FIR_BYTES] := B;
        end;
        P := (P + 1) and (DSD_FIR_BYTES - 1);
        Inc(PIn, FMixCh);
      end;
      FHistPos := P;

      // The filter takes two channels at a time
      C := 0;
      while C < FMixCh do
      begin
        if C + 1 < FMixCh then
          DsdFirStereo(@FLookupFIR[0, 0], @FHist[C][P], @FHist[C + 1][P], Val[C], Val[C + 1])
        else
          DsdFirStereo(@FLookupFIR[0, 0], @FHist[C][P], @FHist[C][P], Val[C], Dummy);
        Inc(C, 2);
      end;

      SumL := 0.0;
      SumR := 0.0;
      for C := 0 to FMixCh - 1 do
      begin
        Dc         := Val[C] - FLastIn[C] + (FDcPole * FDcOut[C]);
        FLastIn[C] := Val[C];
        FDcOut[C]  := Dc;
        SumL       := SumL + Dc * FCoefL[C];
        SumR       := SumR + Dc * FCoefR[C];
      end;
      SumL := SumL * Scale;
      SumR := SumR * Scale;

      if FFadeInSamples > 0 then
      begin
        FadeScale := 1.0 - (FFadeInSamples * FInvFadeLength);
        SumL      := SumL * FadeScale;
        SumR      := SumR * FadeScale;
        Dec(FFadeInSamples);
      end;

      if SumL > PCM32_MAX_FLT then begin SumL := PCM32_MAX_FLT; FClipped := True; end
      else if SumL < PCM32_MIN_FLT then begin SumL := PCM32_MIN_FLT; FClipped := True; end;
      if SumR > PCM32_MAX_FLT then begin SumR := PCM32_MAX_FLT; FClipped := True; end
      else if SumR < PCM32_MIN_FLT then begin SumR := PCM32_MIN_FLT; FClipped := True; end;

      PO32^ := Round(SumL);
      Inc(PO32);
      PO32^ := Round(SumR);
      Inc(PO32);
    end;

    Inc(SamplesDone, SamplesRead);
    if StepsRead < Chunk * StepsPerOut then
      Break;
  end;

  Result := SamplesDone * PCM32_STEREO_BYTES;
end;

{ TResamplerSource }

constructor TResamplerSource.Create(Base: TAudioSource; TargetRate: Cardinal;
  const Config: TResamplerConfig);
begin
  inherited Create;

  FBaseSource := Base;
  FTargetRate := TargetRate;
  FDitherSeed := DEFAULT_PRNG_SEED;

  FConfig.Quality         := Config.Quality;
  FConfig.UpsamplePhase   := Config.UpsamplePhase;
  FConfig.DownsamplePhase := Config.DownsamplePhase;

  if Config.Bandwidth < RESAMPLER_MIN_BANDWIDTH then
    FConfig.Bandwidth := VAL_DEF_BANDWIDTH_FLOAT
  else if Config.Bandwidth > RESAMPLER_MAX_BANDWIDTH then
    FConfig.Bandwidth := RESAMPLER_MAX_BANDWIDTH
  else
    FConfig.Bandwidth := Config.Bandwidth;

  if Config.AntiAlias < RESAMPLER_MIN_ANTIALIAS then
    FConfig.AntiAlias := VAL_DEF_ANTI_ALIAS_FLOAT
  else if Config.AntiAlias > RESAMPLER_MAX_ANTIALIAS then
    FConfig.AntiAlias := RESAMPLER_MAX_ANTIALIAS
  else
    FConfig.AntiAlias := Config.AntiAlias;

  if (FTargetRate > 0) and (FBaseSource.GetSampleRate > 0) then
    FRatio := FTargetRate / FBaseSource.GetSampleRate
  else
    FRatio := 2.0;

  CreateResamplerState;

  SetLength(FInternalBufferInt, RESAMP_INT_BUF_BYTES);
  SetLength(FInputBufferFloat,  RESAMP_IN_BUF_SAMPLES);
  SetLength(FOutputBufferFloat, RESAMP_OUT_BUF_SAMPLES);
  SetLength(FLeftoverBuffer,    RESAMP_IN_BUF_SAMPLES);

  FLeftoverCount := 0;
  FClipped       := False;
end;

procedure TResamplerSource.SetDSDGain(GainDB: double);
begin
  if Assigned(FBaseSource) then
    FBaseSource.SetDSDGain(GainDB);
end;

procedure TResamplerSource.SetTargetBitDepth(Bits: word);
begin
  FTargetBits := Bits;
end;

function TResamplerSource.CheckClipping: boolean;
var
  BaseClipped: boolean;
begin
  BaseClipped := False;
  if Assigned(FBaseSource) then
    BaseClipped := FBaseSource.CheckClipping;

  Result   := FClipped or BaseClipped;
  FClipped := False;
end;

function TResamplerSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then
    Result := Self
  else if Assigned(FBaseSource) then
    Result := FBaseSource.FindLayer(AClass)
  else
    Result := nil;
end;

procedure TResamplerSource.PrepareGapless(Previous: TAudioSource);
var
  PrevUp: TResamplerSource;
  MaxLeftoverFrames: integer;
begin
  if Assigned(Previous) then
  begin
    PrevUp := TResamplerSource(Previous.FindLayer(TResamplerSource));
    if Assigned(PrevUp) and
       Assigned(Self.FBaseSource) and Assigned(PrevUp.FBaseSource) and
       (Self.FBaseSource.GetSampleRate = PrevUp.FBaseSource.GetSampleRate) and
       (Self.FBaseSource.GetChannels = PrevUp.FBaseSource.GetChannels) then
    begin
      FreeAndNil(Self.FResamplerState);

      Self.FResamplerState   := PrevUp.FResamplerState;
      PrevUp.FResamplerState := nil;
      Self.FDitherSeed  := PrevUp.FDitherSeed;

      // Clamp against pre-allocated FLeftoverBuffer capacity (Zero SetLength)
      MaxLeftoverFrames   := Length(Self.FLeftoverBuffer) div Max(1, Integer(Self.GetChannels));
      Self.FLeftoverCount := Min(PrevUp.FLeftoverCount, MaxLeftoverFrames);
      if Self.FLeftoverCount > 0 then
        Move(PrevUp.FLeftoverBuffer[0], Self.FLeftoverBuffer[0],
          Self.FLeftoverCount * Self.GetChannels * SizeOf(double));
      PrevUp.FLeftoverCount := 0;
    end;

    if Assigned(Self.FBaseSource) then
      Self.FBaseSource.PrepareGapless(Previous);
  end;
end;

// The built-in converter (AuResample) with the resampler settings:
// precision from the quality, the phase response for up- or downsampling,
// the pass band end (bandwidth) and the stop band start (anti-aliasing).
procedure TResamplerSource.CreateResamplerState;
begin
  try
    FResamplerState := TAuStreamResampler.Create(FBaseSource.GetSampleRate, FTargetRate,
      FBaseSource.GetChannels, FConfig);
  except
    on E: Exception do
      raise EAudioEngineError.CreateTyped(aeAudioFail, ERR_RESAMPLER_INIT + ' ' + E.Message);
  end;
end;
destructor TResamplerSource.Destroy;
begin
  FreeAndNil(FResamplerState);

  FBaseSource.Free;
  inherited;
end;

function TResamplerSource.GetSampleRate: cardinal;
begin
  if FTargetRate > 0 then
    Result := FTargetRate
  else
    Result := FBaseSource.GetSampleRate * 2;
end;

function TResamplerSource.GetChannels: word;
begin
  Result := FBaseSource.GetChannels;
end;

function TResamplerSource.GetBitsPerSample: word;
begin
  if FTargetBits > 0 then
    Result := FTargetBits
  else
    Result := FBaseSource.GetBitsPerSample;
end;

function TResamplerSource.GetProgress: double;
begin
  Result := FBaseSource.GetProgress;
end;

function TResamplerSource.GetDuration: double;
begin
  Result := FBaseSource.GetDuration;
end;

procedure TResamplerSource.Seek(Percent: double);
begin
  if Assigned(FBaseSource) then
    // Clamp seek range to 0.0..1.0
    FBaseSource.Seek(EnsureRange(Percent, 0.0, 1.0));

  // The converter starts again (the designed filter is kept
  // in the cache, so this costs nothing)
  if FResamplerState <> nil then
    FResamplerState.Reset
  else
    CreateResamplerState;
  FLeftoverCount := 0;
  FEndFlushed := False;
end;

function TResamplerSource.ReadData(B: Pointer; len: integer): integer;
var
  SafeFramesOut, TargetFramesOut, TotalOdone: integer;
  MaxOutFrames, MaxInFrames, MaxReadFrames: integer;
  SamplesNeeded, BytesRead, FramesRead, I, Channels, BytesPerSample,
  TotalFramesToProcess, NewSampleCount, OutSampleCount, BaseOffset: integer;
  InBits, OutBits, TargetBytesPerSample: integer;
  idone, odone: SizeUInt;
  ProcIn, ProcOut: Integer;
  PI16: PSmallInt;
  PI24: pbyte;
  PI32: PInteger;
  PO16: PSmallInt;
  PO24: pbyte;
  PO32: PInteger;
  S32: double;
  Val24: integer;
  LocalSeed: cardinal;
  FileHitEOF: Boolean;
  BlockClipped: Boolean;
begin
  if len <= 0 then
    Exit(0);

  // If FResamplerState is nil, return 0 (EOF) rather than
  // feeding mismatched sample rate / bit depth bytes into the device's buffer.
  if FResamplerState = nil then
    Exit(0);

  Channels := FBaseSource.GetChannels;
  InBits   := FBaseSource.GetBitsPerSample;
  if FTargetBits > 0 then
    OutBits := FTargetBits
  else
    OutBits := InBits;

  if (Channels = 0) or (InBits < 8) or (OutBits < 8) then
    Exit(0);

  BytesPerSample       := InBits div 8;
  TargetBytesPerSample := OutBits div 8;
  if FFloatOut then
    TargetBytesPerSample := SizeOf(Double);

  MaxOutFrames := Length(FOutputBufferFloat) div Channels;
  MaxInFrames  := Length(FInputBufferFloat) div Channels;

  SafeFramesOut := len div (Channels * TargetBytesPerSample);
  TotalOdone    := 0;
  FileHitEOF    := False;
  LocalSeed     := FDitherSeed;

  PO16 := PSmallInt(B);
  PO24 := pbyte(B);
  PO32 := PInteger(B);

  while TotalOdone < SafeFramesOut do
  begin
    TargetFramesOut := SafeFramesOut - TotalOdone;
    if TargetFramesOut > MaxOutFrames then
      TargetFramesOut := MaxOutFrames;

    MaxReadFrames := Length(FInternalBufferInt) div (Channels * BytesPerSample);
    if MaxReadFrames > (MaxInFrames - FLeftoverCount) then
      MaxReadFrames := MaxInFrames - FLeftoverCount;
    if MaxReadFrames < 0 then
      MaxReadFrames := 0;

    // Clamp Int64 Trunc before narrowing to Integer
    SamplesNeeded := EnsureRange(Trunc(TargetFramesOut / FRatio), 0, MaxReadFrames) +
                     RESAMPLER_LOOKAHEAD_FRAMES - FLeftoverCount;
    if SamplesNeeded > MaxReadFrames then
      SamplesNeeded := MaxReadFrames;
    if SamplesNeeded < 0 then
      SamplesNeeded := 0;

    BytesRead := 0;
    if (SamplesNeeded > 0) and (not FileHitEOF) then
    begin
      BytesRead := FBaseSource.ReadData(@FInternalBufferInt[0], SamplesNeeded * Channels * BytesPerSample);
      if BytesRead = 0 then
        FileHitEOF := True;
    end;

    if FileHitEOF and (FLeftoverCount = 0) then
    begin
      // All input is in: the converter's FFT stages compute
      // their last (shorter) block; what it gives is taken below like any
      // output (input 0). A gapless next track continues the converter.
      if not FEndFlushed then
      begin
        FResamplerState.Flush;
        FEndFlushed := True;
      end;
      if FResamplerState.Pending = 0 then
        Break;
    end;

    FramesRead           := BytesRead div (Channels * BytesPerSample);
    TotalFramesToProcess := FLeftoverCount + FramesRead;

    if FLeftoverCount > 0 then
      Move(FLeftoverBuffer[0], FInputBufferFloat[0], FLeftoverCount * Channels * SizeOf(double));

    NewSampleCount := FramesRead * Channels;
    BaseOffset     := FLeftoverCount * Channels;

    if NewSampleCount > 0 then
    begin
      if InBits = 16 then
      begin
        PI16 := PSmallInt(@FInternalBufferInt[0]);
        for I := 0 to NewSampleCount - 1 do
        begin
          FInputBufferFloat[BaseOffset + I] := PI16^ * INV_PCM16_FLT;
          Inc(PI16);
        end;
      end
      else if InBits = 24 then
      begin
        PI24 := pbyte(@FInternalBufferInt[0]);
        for I := 0 to NewSampleCount - 1 do
        begin
          Val24 := (PI24[0]) or (PI24[1] shl 8) or (PI24[2] shl 16);
          if (Val24 and PCM24_SIGN_BIT) <> 0 then
            Val24 := Val24 or PCM24_SIGN_EXT_MASK;
          FInputBufferFloat[BaseOffset + I] := Val24 * INV_PCM24_FLT;
          Inc(PI24, 3);
        end;
      end
      else if InBits = 32 then
      begin
        PI32 := PInteger(@FInternalBufferInt[0]);
        for I := 0 to NewSampleCount - 1 do
        begin
          FInputBufferFloat[BaseOffset + I] := PI32^ * INV_PCM32_FLT;
          Inc(PI32);
        end;
      end;
    end;

    idone := 0;
    odone := 0;

    FResamplerState.Process(@FInputBufferFloat[0], TotalFramesToProcess, ProcIn,
      @FOutputBufferFloat[0], TargetFramesOut, ProcOut);
    idone := SizeUInt(ProcIn);
    odone := SizeUInt(ProcOut);

    if idone < SizeUInt(TotalFramesToProcess) then
    begin
      FLeftoverCount := TotalFramesToProcess - idone;
      Move(FInputBufferFloat[idone * Channels], FLeftoverBuffer[0],
        FLeftoverCount * Channels * SizeOf(double));
    end
    else
      FLeftoverCount := 0;

    if (FileHitEOF and (odone = 0)) or ((idone = 0) and (odone = 0)) then
      Break;

    OutSampleCount := integer(odone) * Channels;

    if FFloatOut then
    begin
      { the gain stage gives its samples on the 32-bit scale; without it they
        are put on that scale here. Nothing is rounded or limited. }
      if Assigned(FOnFloatDSP) then
      begin
        BlockClipped := False;
        FOnFloatDSP(@FOutputBufferFloat[0], integer(odone), Channels, 32, BlockClipped);
        if BlockClipped then
          FClipped := True;
        Move(FOutputBufferFloat[0], (PByte(B) + TotalOdone * Channels * SizeOf(Double))^,
          OutSampleCount * SizeOf(Double));
      end
      else
        for I := 0 to OutSampleCount - 1 do
          PDouble(PByte(B) + (TotalOdone * Channels + I) * SizeOf(Double))^ :=
            FOutputBufferFloat[I] * PCM32_SCALE_FLT;
    end
    else if Assigned(FOnFloatDSP) then
    begin
      BlockClipped := False;
      FOnFloatDSP(@FOutputBufferFloat[0], integer(odone), Channels, OutBits, BlockClipped);
      if BlockClipped then
        FClipped := True;

      if OutBits = 32 then
      begin
        for I := 0 to OutSampleCount - 1 do
        begin
          PO32^ := Round(FOutputBufferFloat[I]);
          Inc(PO32);
        end;
      end
      else if OutBits = 24 then
      begin
        for I := 0 to OutSampleCount - 1 do
        begin
          Val24   := Round(FOutputBufferFloat[I]);
          PO24[0] := Val24 and $FF;
          PO24[1] := (Val24 shr 8) and $FF;
          PO24[2] := (Val24 shr 16) and $FF;
          Inc(PO24, 3);
        end;
      end
      else if OutBits = 16 then
      begin
        for I := 0 to OutSampleCount - 1 do
        begin
          PO16^ := Round(FOutputBufferFloat[I]);
          Inc(PO16);
        end;
      end;
    end
    else
    begin
      if OutBits = 32 then
      begin
        for I := 0 to OutSampleCount - 1 do
        begin
          S32 := FOutputBufferFloat[I] * PCM32_SCALE_FLT;
          if S32 > PCM32_MAX_FLT then
          begin
            S32      := PCM32_MAX_FLT;
            FClipped := True;
          end
          else if S32 < PCM32_MIN_FLT then
          begin
            S32      := PCM32_MIN_FLT;
            FClipped := True;
          end;
          PO32^ := Round(S32);
          Inc(PO32);
        end;
      end
      else if OutBits = 24 then
      begin
        for I := 0 to OutSampleCount - 1 do
        begin
          S32 := (FOutputBufferFloat[I] * PCM24_SCALE_FLT) + NextTPDFDither(LocalSeed);
          if S32 > PCM24_MAX_FLT then
          begin
            S32      := PCM24_MAX_FLT;
            FClipped := True;
          end
          else if S32 < PCM24_MIN_FLT then
          begin
            S32      := PCM24_MIN_FLT;
            FClipped := True;
          end;
          Val24   := Round(S32);
          PO24[0] := Val24 and $FF;
          PO24[1] := (Val24 shr 8) and $FF;
          PO24[2] := (Val24 shr 16) and $FF;
          Inc(PO24, 3);
        end;
      end
      else if OutBits = 16 then
      begin
        for I := 0 to OutSampleCount - 1 do
        begin
          S32 := (FOutputBufferFloat[I] * PCM16_SCALE_FLT) + NextTPDFDither(LocalSeed);
          if S32 > PCM16_MAX_FLT then
          begin
            S32      := PCM16_MAX_FLT;
            FClipped := True;
          end
          else if S32 < PCM16_MIN_FLT then
          begin
            S32      := PCM16_MIN_FLT;
            FClipped := True;
          end;
          PO16^ := Round(S32);
          Inc(PO16);
        end;
      end;
    end;

    Inc(TotalOdone, odone);
  end;

  FDitherSeed := LocalSeed;
  Result      := TotalOdone * Channels * TargetBytesPerSample;
end;

{ TBitDepthConverterSource }

constructor TBitDepthConverterSource.Create(Base: TAudioSource; TargetBits: word);
begin
  inherited Create;
  FBaseSource := Base;
  FTargetBits := TargetBits;
  FDitherSeed := DEFAULT_PRNG_SEED;
  SetLength(FTempBuffer, CONV_TEMP_BUF_BYTES);
end;

destructor TBitDepthConverterSource.Destroy;
begin
  FBaseSource.Free;
  inherited;
end;

function TBitDepthConverterSource.GetSampleRate: cardinal;
begin
  Result := FBaseSource.GetSampleRate;
end;

function TBitDepthConverterSource.GetChannels: word;
begin
  Result := FBaseSource.GetChannels;
end;

function TBitDepthConverterSource.GetBitsPerSample: word;
begin
  Result := FTargetBits;
end;

function TResamplerSource.GetSourceBitsPerSample: word;
begin
  if Assigned(FBaseSource) then
    Result := FBaseSource.GetBitsPerSample
  else
    Result := 0;
end;

function TBitDepthConverterSource.GetSourceBitsPerSample: word;
begin
  if Assigned(FBaseSource) then
    Result := FBaseSource.GetBitsPerSample
  else
    Result := FTargetBits;
end;

function TBitDepthConverterSource.GetProgress: double;
begin
  Result := FBaseSource.GetProgress;
end;

function TBitDepthConverterSource.GetDuration: double;
begin
  Result := FBaseSource.GetDuration;
end;

procedure TBitDepthConverterSource.Seek(Percent: double);
begin
  // Clamp seek range to 0.0..1.0
  FBaseSource.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

procedure TBitDepthConverterSource.PrepareGapless(Previous: TAudioSource);
var
  PrevBit: TBitDepthConverterSource;
begin
  if Assigned(Previous) then
  begin
    PrevBit := TBitDepthConverterSource(Previous.FindLayer(TBitDepthConverterSource));
    if Assigned(PrevBit) then
      Self.FDitherSeed := PrevBit.FDitherSeed;
  end;
  FBaseSource.PrepareGapless(Previous);
end;

procedure TBitDepthConverterSource.SetDSDGain(GainDB: double);
begin
  FBaseSource.SetDSDGain(GainDB);
end;

function TBitDepthConverterSource.IsDoP: boolean;
begin
  Result := FBaseSource.IsDoP;
end;

function TBitDepthConverterSource.CheckClipping: boolean;
var
  BaseClipped: boolean;
begin
  BaseClipped := False;
  if Assigned(FBaseSource) then
    BaseClipped := FBaseSource.CheckClipping;

  Result   := FClipped or BaseClipped;
  FClipped := False;
end;

function TBitDepthConverterSource.GetDoPMarker: byte;
begin
  if Assigned(FBaseSource) then
    Result := FBaseSource.GetDoPMarker
  else
    Result := DOP_MARKER_DEFAULT;
end;

procedure TBitDepthConverterSource.SetDoPMarker(Value: byte);
begin
  if Assigned(FBaseSource) then
    FBaseSource.SetDoPMarker(Value);
end;

function TBitDepthConverterSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then
    Result := Self
  else if Assigned(FBaseSource) then
    Result := FBaseSource.FindLayer(AClass)
  else
    Result := nil;
end;

function TBitDepthConverterSource.ReadData(B: Pointer; len: integer): integer;
var
  InBits, OutBits, Channels, InBlockAlign, OutBlockAlign: integer;
  TotalFramesRequested, TotalFramesDone, MaxChunkFrames, ChunkFrames: integer;
  BytesToRead, BytesRead, FramesRead, TotalSamples, I, Val32, Dither: integer;
  Val64: int64;
  LocalSeed: cardinal;
  PI16, PO16: PSmallInt;
  PI24, PO24: pbyte;
  PI32, PO32: PInteger;
begin
  InBits   := FBaseSource.GetBitsPerSample;
  OutBits  := FTargetBits;
  Channels := FBaseSource.GetChannels;

  if (Channels = 0) or (InBits < 8) or (OutBits < 8) then
    Exit(0);

  if InBits = OutBits then
    Exit(FBaseSource.ReadData(B, len));

  if len <= 0 then
    Exit(0);

  InBlockAlign  := Channels * (InBits div 8);
  OutBlockAlign := Channels * (OutBits div 8);

  MaxChunkFrames       := Length(FTempBuffer) div InBlockAlign;
  TotalFramesRequested := len div OutBlockAlign;
  if (MaxChunkFrames <= 0) or (TotalFramesRequested <= 0) then
    Exit(0);

  TotalFramesDone := 0;
  LocalSeed       := FDitherSeed;

  PO16 := PSmallInt(B);
  PO24 := pbyte(B);
  PO32 := PInteger(B);

  while TotalFramesDone < TotalFramesRequested do
  begin
    ChunkFrames := TotalFramesRequested - TotalFramesDone;
    if ChunkFrames > MaxChunkFrames then
      ChunkFrames := MaxChunkFrames;

    BytesToRead := ChunkFrames * InBlockAlign;
    BytesRead   := FBaseSource.ReadData(@FTempBuffer[0], BytesToRead);
    if BytesRead <= 0 then
      Break;

    FramesRead := BytesRead div InBlockAlign;
    if FramesRead <= 0 then
      Break;

    TotalSamples := FramesRead * Channels;

    PI16 := PSmallInt(@FTempBuffer[0]);
    PI24 := pbyte(@FTempBuffer[0]);
    PI32 := PInteger(@FTempBuffer[0]);

    if (InBits = 16) and (OutBits = 32) then
    begin
      for I := 0 to TotalSamples - 1 do
      begin
        PO32^ := Integer(PI16^) shl 16;
        Inc(PI16);
        Inc(PO32);
      end;
    end
    else if (InBits = 24) and (OutBits = 32) then
    begin
      for I := 0 to TotalSamples - 1 do
      begin
        Val32 := PI24[0] or (PI24[1] shl 8) or (PI24[2] shl 16);
        if (Val32 and PCM24_SIGN_BIT) <> 0 then
          Val32 := Val32 or PCM24_SIGN_EXT_MASK;
        PO32^ := Val32 shl 8;
        Inc(PI24, 3);
        Inc(PO32);
      end;
    end
    else if (InBits = 16) and (OutBits = 24) then
    begin
      for I := 0 to TotalSamples - 1 do
      begin
        Val32   := Integer(PI16^) shl 8;
        PO24[0] := Val32 and $FF;
        PO24[1] := (Val32 shr 8) and $FF;
        PO24[2] := (Val32 shr 16) and $FF;
        Inc(PI16);
        Inc(PO24, 3);
      end;
    end
    else if (InBits = 32) and (OutBits = 24) then
    begin
      for I := 0 to TotalSamples - 1 do
      begin
        LocalSeed := LocalSeed xor (LocalSeed shl 13);
        LocalSeed := LocalSeed xor (LocalSeed shr 17);
        LocalSeed := LocalSeed xor (LocalSeed shl 5);

        Dither := Integer(LocalSeed and $FF) - Integer((LocalSeed shr 16) and $FF);
        Val64  := Int64(PI32^) + ROUND_BIAS_8BIT + Dither;

        if Val64 > PCM32_MAX_INT then
        begin
          Val64    := PCM32_MAX_INT;
          FClipped := True;
        end
        else if Val64 < PCM32_MIN_INT then
        begin
          Val64    := PCM32_MIN_INT;
          FClipped := True;
        end;

        Val32   := Integer(Val64 shr 8);
        PO24[0] := Val32 and $FF;
        PO24[1] := (Val32 shr 8) and $FF;
        PO24[2] := (Val32 shr 16) and $FF;
        Inc(PI32);
        Inc(PO24, 3);
      end;
    end
    else if (InBits = 24) and (OutBits = 16) then
    begin
      for I := 0 to TotalSamples - 1 do
      begin
        Val32 := PI24[0] or (PI24[1] shl 8) or (PI24[2] shl 16);
        if (Val32 and PCM24_SIGN_BIT) <> 0 then
          Val32 := Val32 or PCM24_SIGN_EXT_MASK;

        LocalSeed := LocalSeed xor (LocalSeed shl 13);
        LocalSeed := LocalSeed xor (LocalSeed shr 17);
        LocalSeed := LocalSeed xor (LocalSeed shl 5);

        Dither := Integer(LocalSeed and $FF) - Integer((LocalSeed shr 16) and $FF);
        Val32  := Val32 + ROUND_BIAS_8BIT + Dither;

        if Val32 > PCM24_MAX_INT then
        begin
          Val32    := PCM24_MAX_INT;
          FClipped := True;
        end
        else if Val32 < PCM24_MIN_INT then
        begin
          Val32    := PCM24_MIN_INT;
          FClipped := True;
        end;

        PO16^ := SmallInt(Val32 shr 8);
        Inc(PI24, 3);
        Inc(PO16);
      end;
    end
    else if (InBits = 32) and (OutBits = 16) then
    begin
      for I := 0 to TotalSamples - 1 do
      begin
        LocalSeed := LocalSeed xor (LocalSeed shl 13);
        LocalSeed := LocalSeed xor (LocalSeed shr 17);
        LocalSeed := LocalSeed xor (LocalSeed shl 5);

        Dither := Integer(LocalSeed and $FFFF) - Integer(LocalSeed shr 16);
        Val64  := Int64(PI32^) + ROUND_BIAS_16BIT + Dither;

        if Val64 > PCM32_MAX_INT then
        begin
          Val64    := PCM32_MAX_INT;
          FClipped := True;
        end
        else if Val64 < PCM32_MIN_INT then
        begin
          Val64    := PCM32_MIN_INT;
          FClipped := True;
        end;

        PO16^ := SmallInt(Val64 shr 16);
        Inc(PI32);
        Inc(PO16);
      end;
    end;

    Inc(TotalFramesDone, FramesRead);

    if BytesRead < BytesToRead then
      Break;
  end;

  FDitherSeed := LocalSeed;
  Result      := TotalFramesDone * OutBlockAlign;
end;

{ TMonoToStereoSource }

constructor TMonoToStereoSource.Create(Base: TAudioSource);
begin
  inherited Create;
  FBaseSource := Base;
  SetLength(FTempBuffer, CONV_TEMP_BUF_BYTES);
end;

destructor TMonoToStereoSource.Destroy;
begin
  FBaseSource.Free;
  inherited;
end;

function TMonoToStereoSource.GetSampleRate: cardinal;
begin
  Result := FBaseSource.GetSampleRate;
end;

function TMonoToStereoSource.GetChannels: word;
begin
  Result := 2;
end;

function TMonoToStereoSource.GetBitsPerSample: word;
begin
  Result := FBaseSource.GetBitsPerSample;
end;

function TMonoToStereoSource.GetProgress: double;
begin
  Result := FBaseSource.GetProgress;
end;

function TMonoToStereoSource.GetDuration: double;
begin
  Result := FBaseSource.GetDuration;
end;

procedure TMonoToStereoSource.Seek(Percent: double);
begin
  // Clamp seek range to 0.0..1.0
  FBaseSource.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

procedure TMonoToStereoSource.PrepareGapless(Previous: TAudioSource);
begin
  FBaseSource.PrepareGapless(Previous);
end;

procedure TMonoToStereoSource.SetDSDGain(GainDB: double);
begin
  FBaseSource.SetDSDGain(GainDB);
end;

function TMonoToStereoSource.IsDoP: boolean;
begin
  Result := FBaseSource.IsDoP;
end;

function TMonoToStereoSource.CheckClipping: boolean;
begin
  Result := FBaseSource.CheckClipping;
end;

function TMonoToStereoSource.GetDoPMarker: byte;
begin
  Result := FBaseSource.GetDoPMarker;
end;

procedure TMonoToStereoSource.SetDoPMarker(Value: byte);
begin
  FBaseSource.SetDoPMarker(Value);
end;

procedure TMonoToStereoSource.SetTargetBitDepth(Bits: word);
begin
  FBaseSource.SetTargetBitDepth(Bits);
end;

function TMonoToStereoSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then
    Result := Self
  else if Assigned(FBaseSource) then
    Result := FBaseSource.FindLayer(AClass)
  else
    Result := nil;
end;

function TMonoToStereoSource.ReadData(B: Pointer; len: integer): integer;
var
  BytesPerSample, TotalFramesRequested, TotalFramesDone,
  MaxChunkFrames, ChunkFrames, BytesToRead, BytesRead, FramesRead, I: integer;
  PI16, PO16: PSmallInt;
  PI32, PO32: PInteger;
  PIn, POut: pbyte;
begin
  if len <= 0 then
    Exit(0);

  BytesPerSample := FBaseSource.GetBitsPerSample div 8;
  if BytesPerSample <= 0 then
    Exit(0);

  // Loop in fixed 64 KB FTempBuffer slices (Zero SetLength)
  MaxChunkFrames       := Length(FTempBuffer) div BytesPerSample;
  TotalFramesRequested := len div (2 * BytesPerSample);
  if (MaxChunkFrames <= 0) or (TotalFramesRequested <= 0) then
    Exit(0);

  TotalFramesDone := 0;
  PO16            := PSmallInt(B);
  PO32            := PInteger(B);
  POut            := pbyte(B);

  while TotalFramesDone < TotalFramesRequested do
  begin
    ChunkFrames := TotalFramesRequested - TotalFramesDone;
    if ChunkFrames > MaxChunkFrames then
      ChunkFrames := MaxChunkFrames;

    BytesToRead := ChunkFrames * BytesPerSample;
    BytesRead   := FBaseSource.ReadData(@FTempBuffer[0], BytesToRead);
    if BytesRead <= 0 then
      Break;

    FramesRead := BytesRead div BytesPerSample;
    if FramesRead <= 0 then
      Break;

    if BytesPerSample = 2 then // 16-bit
    begin
      PI16 := PSmallInt(@FTempBuffer[0]);
      for I := 0 to FramesRead - 1 do
      begin
        PO16^ := PI16^;
        Inc(PO16);
        PO16^ := PI16^;
        Inc(PO16);
        Inc(PI16);
      end;
    end
    else if BytesPerSample = 3 then // 24-bit
    begin
      PIn := pbyte(@FTempBuffer[0]);
      for I := 0 to FramesRead - 1 do
      begin
        POut[0] := PIn[0];
        POut[1] := PIn[1];
        POut[2] := PIn[2];
        POut[3] := PIn[0];
        POut[4] := PIn[1];
        POut[5] := PIn[2];
        Inc(POut, 6);
        Inc(PIn, 3);
      end;
    end
    else if BytesPerSample = 4 then // 32-bit
    begin
      PI32 := PInteger(@FTempBuffer[0]);
      for I := 0 to FramesRead - 1 do
      begin
        PO32^ := PI32^;
        Inc(PO32);
        PO32^ := PI32^;
        Inc(PO32);
        Inc(PI32);
      end;
    end
    else if BytesPerSample = 1 then // 8-bit
    begin
      PIn := pbyte(@FTempBuffer[0]);
      for I := 0 to FramesRead - 1 do
      begin
        POut^ := PIn^;
        Inc(POut);
        POut^ := PIn^;
        Inc(POut);
        Inc(PIn);
      end;
    end;

    Inc(TotalFramesDone, FramesRead);

    if BytesRead < BytesToRead then
      Break;
  end;

  Result := TotalFramesDone * 2 * BytesPerSample;
end;

{ TDownmixSource }

procedure DownmixMatrix(AChannels: integer;
  out ACoefL, ACoefR: TDownmixWeights; out ANorm: double);
const
  SIDE = 0.70710678118654752;   // -3 dB
  REAR = 0.5;                   // one rear channel into both sides: -6 dB each

  procedure Put(AIndex: integer; AL, AR: double);
  begin
    ACoefL[AIndex] := AL;
    ACoefR[AIndex] := AR;
  end;

var
  I: integer;
  SumL, SumR: double;
begin
  for I := 0 to High(ACoefL) do
  begin
    ACoefL[I] := 0.0;
    ACoefR[I] := 0.0;
  end;

  Put(0, 1.0, 0.0);              // front left
  Put(1, 0.0, 1.0);              // front right
  case AChannels of
    3: Put(2, SIDE, SIDE);                       // L R C
    4: begin                                     // L R Ls Rs
         Put(2, SIDE, 0.0);
         Put(3, 0.0, SIDE);
       end;
    5: begin                                     // L R C Ls Rs
         Put(2, SIDE, SIDE);
         Put(3, SIDE, 0.0);
         Put(4, 0.0, SIDE);
       end;
    6: begin                                     // L R C LFE Ls Rs
         Put(2, SIDE, SIDE);
         Put(4, SIDE, 0.0);
         Put(5, 0.0, SIDE);
       end;
    7: begin                                     // L R C LFE Cs Sl Sr
         Put(2, SIDE, SIDE);
         Put(4, REAR, REAR);
         Put(5, SIDE, 0.0);
         Put(6, 0.0, SIDE);
       end;
    8: begin                                     // L R C LFE Bl Br Sl Sr
         Put(2, SIDE, SIDE);
         Put(4, SIDE, 0.0);
         Put(5, 0.0, SIDE);
         Put(6, SIDE, 0.0);
         Put(7, 0.0, SIDE);
       end;
  end;

  SumL := 0.0;
  SumR := 0.0;
  for I := 0 to High(ACoefL) do SumL := SumL + Abs(ACoefL[I]);
  for I := 0 to High(ACoefR) do SumR := SumR + Abs(ACoefR[I]);
  ANorm := Max(1.0, Max(SumL, SumR));
end;

function DownmixWeights(const ARoles: TChannelRoles;
  out ACoefL, ACoefR: TDownmixWeights; out ANorm: double): Boolean;
const
  SIDE = 0.70710678118654752;
  REAR = 0.5;
var
  I: integer;
  SumL, SumR: double;
  HasL, HasR: Boolean;
begin
  for I := 0 to High(ACoefL) do
  begin
    ACoefL[I] := 0.0;
    ACoefR[I] := 0.0;
  end;
  HasL := False;
  HasR := False;
  for I := 0 to Min(High(ARoles), High(ACoefL)) do
    case ARoles[I] of
      chLeft:          begin ACoefL[I] := 1.0; HasL := True; end;
      chRight:         begin ACoefR[I] := 1.0; HasR := True; end;
      chCentre:        begin ACoefL[I] := SIDE; ACoefR[I] := SIDE; end;
      chSurroundLeft:  ACoefL[I] := SIDE;
      chSurroundRight: ACoefR[I] := SIDE;
      chRear:          begin ACoefL[I] := REAR; ACoefR[I] := REAR; end;
    end;
  SumL := 0.0;
  SumR := 0.0;
  for I := 0 to High(ACoefL) do
  begin
    SumL := SumL + ACoefL[I];
    SumR := SumR + ACoefR[I];
  end;
  ANorm  := Max(1.0, Max(SumL, SumR));
  Result := HasL and HasR;
end;

function DsdFileChannels(const AFileName: string): integer;
var
  R: TDsfReader;
begin
  Result := 0;
  try
    R := TDsfReader.Create(AFileName);
    try
      Result := R.FileChannels;
    finally
      R.Free;
    end;
  except
    Result := 0;
  end;
end;

function DownmixOf(ASource: TAudioSource; out ASourceBits: integer; out AMakeup: double): integer;
var
  Layer: TAudioSource;
begin
  Result      := 0;
  ASourceBits := 0;
  AMakeup     := 1.0;
  if ASource = nil then
    Exit;
  Layer := ASource.FindLayer(TDownmixSource);
  if Assigned(Layer) then
  begin
    Result      := TDownmixSource(Layer).SourceChannels;
    ASourceBits := TDownmixSource(Layer).SourceBits;
    AMakeup     := TDownmixSource(Layer).MakeupGain;
    Exit;
  end;
  Layer := ASource.FindLayer(TDsdMixSource);
  if Assigned(Layer) then
  begin
    Result      := TDsdMixSource(Layer).SourceChannels;
    ASourceBits := 1;
    AMakeup     := TDsdMixSource(Layer).MakeupGain;
  end;
end;

function ChannelLayoutName(AChannels: integer): string;
begin
  case AChannels of
    3: Result := '3.0';
    4: Result := 'quadraphonic';
    5: Result := '5.0';
    6: Result := '5.1';
    7: Result := '6.1';
    8: Result := '7.1';
  else
    Result := IntToStr(AChannels) + ' channels';
  end;
end;

{ TCueWindowSource }

const
  CD_FRAMES_PER_SECOND = 75;
  CUE_SEEK_BACK        = 64;      // frames in front of a target, read and dropped
  CUE_DROP_BYTES       = 65536;

constructor TCueWindowSource.Create(Base: TAudioSource; AStart, AEnd: int64);
var
  Rate: int64;
begin
  inherited Create;
  FBaseSource := Base;
  Rate        := Base.GetSampleRate;
  FFrameBytes := integer(Base.GetChannels) * (Base.GetBitsPerSample div 8);
  FTotal      := Round(Base.GetDuration * Rate);
  SetLength(FDrop, CUE_DROP_BYTES);

  if AStart < 0 then
    AStart := 0;
  FFirst := AStart * Rate div CD_FRAMES_PER_SECOND;
  if AEnd < 0 then
    FLast := FTotal
  else
    FLast := AEnd * Rate div CD_FRAMES_PER_SECOND;
  if FLast > FTotal then
    FLast := FTotal;
  if FFirst > FLast then
    FFirst := FLast;
  GoToFrame(FFirst);
end;

destructor TCueWindowSource.Destroy;
begin
  FBaseSource.Free;
  inherited;
end;

// The source is put a little in front of AFrame and read up to it: a seek
// takes a fraction of the length, which may land one frame beside the
// target, while the position the source reports afterwards is exact.
procedure TCueWindowSource.GoToFrame(AFrame: int64);
var
  At, ToDrop: int64;
  Want, Got: integer;
begin
  if AFrame > FLast then
    AFrame := FLast;
  if AFrame < FFirst then
    AFrame := FFirst;
  FPos := AFrame;
  if (FTotal <= 0) or (FFrameBytes <= 0) or (AFrame >= FTotal) then
    Exit;

  At := AFrame - CUE_SEEK_BACK;
  if At < 0 then
    At := 0;
  FBaseSource.Seek(At / FTotal);
  At := Round(FBaseSource.GetProgress * FTotal);
  if At > AFrame then
  begin
    FBaseSource.Seek(0.0);
    At := Round(FBaseSource.GetProgress * FTotal);
    // a source that cannot be put in front of the target: the track gives
    // nothing rather than another part of the file
    if At > AFrame then
    begin
      FPos := FLast;
      Exit;
    end;
  end;

  ToDrop := (AFrame - At) * FFrameBytes;
  while ToDrop > 0 do
  begin
    Want := Length(FDrop) - (Length(FDrop) mod FFrameBytes);
    if ToDrop < Want then
      Want := ToDrop;
    Got := FBaseSource.ReadData(@FDrop[0], Want);
    if Got <= 0 then
      Break;
    Dec(ToDrop, Got);
  end;
end;

function TCueWindowSource.GetSampleRate: cardinal;
begin
  Result := FBaseSource.GetSampleRate;
end;

function TCueWindowSource.GetChannels: word;
begin
  Result := FBaseSource.GetChannels;
end;

function TCueWindowSource.GetBitsPerSample: word;
begin
  Result := FBaseSource.GetBitsPerSample;
end;

function TCueWindowSource.GetProgress: double;
begin
  if FLast <= FFirst then
    Result := 1.0
  else
    Result := EnsureRange((FPos - FFirst) / (FLast - FFirst), 0.0, 1.0);
end;

function TCueWindowSource.GetDuration: double;
begin
  if FBaseSource.GetSampleRate = 0 then
    Result := 0.0
  else
    Result := (FLast - FFirst) / FBaseSource.GetSampleRate;
end;

function TCueWindowSource.ReadData(B: Pointer; len: integer): integer;
var
  Left: int64;
begin
  Result := 0;
  if (len <= 0) or (FFrameBytes <= 0) then
    Exit;
  Left := (FLast - FPos) * FFrameBytes;
  if Left <= 0 then
    Exit;
  len := len - (len mod FFrameBytes);
  if len > Left then
    len := Left;
  if len <= 0 then
    Exit;
  Result := FBaseSource.ReadData(B, len);
  if Result > 0 then
    Inc(FPos, Result div FFrameBytes);
end;

procedure TCueWindowSource.Seek(Percent: double);
begin
  GoToFrame(FFirst + Round(EnsureRange(Percent, 0.0, 1.0) * (FLast - FFirst)));
end;

procedure TCueWindowSource.PrepareGapless(Previous: TAudioSource);
begin
  FBaseSource.PrepareGapless(Previous);
end;

function TCueWindowSource.CheckClipping: boolean;
begin
  Result   := FClipped or FBaseSource.CheckClipping;
  FClipped := False;
end;

function TCueWindowSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then
    Result := Self
  else
    Result := FBaseSource.FindLayer(AClass);
end;

function TCueWindowSource.ChannelRoles: TChannelRoles;
begin
  Result := FBaseSource.ChannelRoles;
end;

constructor TDownmixSource.Create(Base: TAudioSource);
begin
  inherited Create;
  FBaseSource := Base;
  FInChannels := Base.GetChannels;
  // By what each channel is when the source says so, else by the usual order
  if not DownmixWeights(Base.ChannelRoles, FCoefL, FCoefR, FMakeup) then
    DownmixMatrix(FInChannels, FCoefL, FCoefR, FMakeup);
  SetLength(FTempBuffer, CONV_TEMP_BUF_BYTES);
end;

destructor TDownmixSource.Destroy;
begin
  FBaseSource.Free;
  inherited;
end;

function TDownmixSource.GetSampleRate: cardinal;
begin
  Result := FBaseSource.GetSampleRate;
end;

function TDownmixSource.GetChannels: word;
begin
  Result := 2;
end;

function TDownmixSource.GetBitsPerSample: word;
begin
  Result := 32;
end;

function TDownmixSource.SourceBits: integer;
begin
  Result := FBaseSource.GetBitsPerSample;
end;

function TDownmixSource.GetProgress: double;
begin
  Result := FBaseSource.GetProgress;
end;

function TDownmixSource.GetDuration: double;
begin
  Result := FBaseSource.GetDuration;
end;

procedure TDownmixSource.Seek(Percent: double);
begin
  FBaseSource.Seek(EnsureRange(Percent, 0.0, 1.0));
end;

procedure TDownmixSource.PrepareGapless(Previous: TAudioSource);
begin
  FBaseSource.PrepareGapless(Previous);
end;

function TDownmixSource.FindLayer(AClass: TClass): TAudioSource;
begin
  if Self is AClass then
    Result := Self
  else if Assigned(FBaseSource) then
    Result := FBaseSource.FindLayer(AClass)
  else
    Result := nil;
end;

function TDownmixSource.ReadData(B: Pointer; len: integer): integer;
var
  BytesPerSample, InFrameBytes, Used, C: integer;
  FramesWanted, FramesDone, MaxChunkFrames, ChunkFrames, BytesRead, FramesRead, I: integer;
  PIn: pbyte;
  PO32: PInteger;
  Scale, V, SumL, SumR: double;
begin
  Result := 0;
  if len <= 0 then
    Exit;

  BytesPerSample := FBaseSource.GetBitsPerSample div 8;
  if (BytesPerSample < 2) or (BytesPerSample > 4) or (FInChannels < 1) then
    Exit;

  InFrameBytes   := FInChannels * BytesPerSample;
  MaxChunkFrames := Length(FTempBuffer) div InFrameBytes;
  FramesWanted   := len div PCM32_STEREO_BYTES;
  if (MaxChunkFrames <= 0) or (FramesWanted <= 0) then
    Exit;

  // Input samples to the 32 bit scale, and the mix down by its largest sum
  case BytesPerSample of
    2: Scale := 65536.0;
    3: Scale := 256.0;
  else
    Scale := 1.0;
  end;
  Scale := Scale / FMakeup;

  Used := FInChannels;
  if Used > DOWNMIX_MAX_CHANNELS then
    Used := DOWNMIX_MAX_CHANNELS;

  FramesDone := 0;
  PO32       := PInteger(B);

  while FramesDone < FramesWanted do
  begin
    ChunkFrames := FramesWanted - FramesDone;
    if ChunkFrames > MaxChunkFrames then
      ChunkFrames := MaxChunkFrames;

    BytesRead := FBaseSource.ReadData(@FTempBuffer[0], ChunkFrames * InFrameBytes);
    if BytesRead <= 0 then
      Break;
    FramesRead := BytesRead div InFrameBytes;
    if FramesRead <= 0 then
      Break;

    PIn := @FTempBuffer[0];
    for I := 0 to FramesRead - 1 do
    begin
      SumL := 0.0;
      SumR := 0.0;
      for C := 0 to Used - 1 do
      begin
        case BytesPerSample of
          2: V := PSmallInt(PIn + C * 2)^;
          3: V := Integer(PIn[C * 3]) or (Integer(PIn[C * 3 + 1]) shl 8) or
                  (Integer(ShortInt(PIn[C * 3 + 2])) shl 16);
        else
          V := PInteger(PIn + C * 4)^;
        end;
        SumL := SumL + V * FCoefL[C];
        SumR := SumR + V * FCoefR[C];
      end;
      Inc(PIn, InFrameBytes);

      SumL := SumL * Scale;
      SumR := SumR * Scale;
      if SumL > PCM32_MAX_FLT then SumL := PCM32_MAX_FLT
      else if SumL < PCM32_MIN_FLT then SumL := PCM32_MIN_FLT;
      if SumR > PCM32_MAX_FLT then SumR := PCM32_MAX_FLT
      else if SumR < PCM32_MIN_FLT then SumR := PCM32_MIN_FLT;

      PO32^ := Round(SumL);
      Inc(PO32);
      PO32^ := Round(SumR);
      Inc(PO32);
    end;

    Inc(FramesDone, FramesRead);
    if FramesRead < ChunkFrames then
      Break;
  end;

  Result := FramesDone * PCM32_STEREO_BYTES;
end;

end.
