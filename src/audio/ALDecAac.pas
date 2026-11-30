unit ALDecAac;

{$mode ObjFPC}{$H+}
{$POINTERMATH ON}

{ ==============================================================================
  AulumicNS - ALDecAac
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The decoder of AAC Low Complexity (AAC-LC, MPEG-2 and MPEG-4): mono and
  stereo, frames of 1024 samples, every sample rate from 8 to 96 kHz. It
  takes one frame (a raw data block) and gives the samples of its channels;
  finding the frames is the reader's job (ALReaderAAC), with the header
  functions of this unit.

  Not decoded, and named when a file is opened: the Main, SSR and LTP kinds
  of AAC, frames of 960 samples, more than two channels, and the high
  efficiency kinds (HE-AAC and HE-AAC v2), which carry half of the sound as
  a description that a second stage would have to rebuild. A frame that
  holds such a description says so (HasSbrData).

  The decoder follows FAAD2 - Freeware Advanced Audio (AAC) Decoder,
  Copyright (C) 2003-2005 M. Bakker, Nero AG, http://www.nero.com, under the
  GNU General Public License, version 2 or later (see THIRD-PARTY-NOTICES):
  the reading of a frame, the Huffman tables, the stereo, noise and
  tone-shaping tools and the windows are taken over from it. Its licence
  asks for this message where a program shows its legal notices (the About
  window does): "Code from FAAD2 is copyright (c) Nero AG, www.nero.com". The transform is written anew, in double precision. The samples come
  out unrounded, in the scale of 16-bit samples (full scale = 32768).

  Range and overflow checks are off only around the routines that work with
  wrapping 32-bit arithmetic (the bit reader, the noise generator); everywhere
  else a build with checks reports a wrong index. A damaged frame cannot make
  the decoder read or write outside its buffers: every index that comes from
  the frame is checked, also where the decoder walks its buffers by pointer,
  which no compiler check covers, and a frame that asks for something
  impossible is given up.
==============================================================================}

interface

uses
  SysUtils, AuAudioTypes;

const
  AAC_FRAME_LEN    = 1024;   // samples per channel in a frame
  AAC_MAX_CHANNELS = 2;

  // why a stream is not played (TAacConfig.Refusal)
  AAC_OK             = 0;
  AAC_NOT_AAC        = 1;    // the description cannot be read
  AAC_KIND           = 2;    // Main, SSR, LTP or another kind that is not AAC-LC
  AAC_HIGH_EFFICIENCY = 3;   // HE-AAC or HE-AAC v2
  AAC_FRAME_960      = 4;    // frames of 960 samples
  AAC_CHANNELS       = 5;    // more than two channels

type
  // What a stream is, from its description (AudioSpecificConfig) or from the
  // header of a raw .aac file (ADTS)
  TAacConfig = record
    ObjectType: integer;      // 2 = AAC-LC
    SrIndex: integer;         // 0..11
    SampleRate: integer;
    ChannelConfig: integer;   // 1 = mono, 2 = stereo, 0 = said in the stream
    Refusal: integer;         // AAC_OK or why it is not played
  end;

  // The header of a frame in a raw .aac file
  TAdtsHeader = record
    Valid: boolean;
    HeaderBytes: integer;     // 7, or 9 with a checksum
    FrameBytes: integer;      // header included
    Blocks: integer;          // raw data blocks in the frame (1 as a rule)
    Config: TAacConfig;
  end;

  TAacBits = record
    Buf: PByte;
    Pos, Limit: integer;      // in bits
    Error: boolean;           // read past the end
  end;

  TAacTns = record
    NFilt: array[0..7] of byte;
    CoefRes: array[0..7] of byte;
    Length, Order, Direction, CoefCompress: array[0..7, 0..3] of byte;
    Coef: array[0..7, 0..3, 0..31] of byte;
  end;

  // One channel of a frame as it was read
  // The lines of one channel, and its quantized numbers (with room behind
  // them for the last group of four); indexed through these types, a build
  // with range checks reports a position that a frame got wrong
  TAacSpec  = array[0..AAC_FRAME_LEN - 1] of double;
  PAacSpec  = ^TAacSpec;
  TAacQuant = array[0..AAC_FRAME_LEN + 7] of smallint;
  PAacQuant = ^TAacQuant;

  TAacIcs = record
    GlobalGain: integer;
    WindowSequence, WindowShape: integer;
    MaxSfb, NumSwb, NumWindows, NumWindowGroups: integer;
    ScaleFactorGrouping: integer;
    WindowGroupLength: array[0..7] of integer;
    SwbOffset: array[0..63] of integer;
    SwbOffsetMax: integer;
    SectSfbOffset: array[0..7, 0..63] of integer;
    NumSec: array[0..7] of integer;
    SectCb, SectStart, SectEnd: array[0..7, 0..127] of integer;
    SfbCb: array[0..7, 0..127] of byte;
    ScaleFactors: array[0..7, 0..63] of integer;
    MsMaskPresent: integer;
    MsUsed: array[0..7, 0..63] of byte;
    PulsePresent: boolean;
    NumberPulse, PulseStartSfb: integer;
    PulseOffset, PulseAmp: array[0..3] of integer;
    TnsPresent: boolean;
    Tns: TAacTns;
  end;
  PAacIcs = ^TAacIcs;

  TAacDecoder = class
  private
    FCfg: TAacConfig;
    FBits: TAacBits;
    // what lasts from frame to frame, per channel
    // (the FGuard fields between the buffers hold AU_GUARD: see CheckGuards)
    FOverlap: array[0..AAC_MAX_CHANNELS - 1, 0..AAC_FRAME_LEN - 1] of double;
    FGuard0: QWord;
    FPrevShape: array[0..AAC_MAX_CHANNELS - 1] of integer;
    FRng1, FRng2: cardinal;
    // the work space of one frame
    FIcs: array[0..AAC_MAX_CHANNELS - 1] of TAacIcs;
    FGuard1: QWord;
    FQuant: array[0..AAC_MAX_CHANNELS - 1] of TAacQuant;
    FGuard2: QWord;
    FSpec: array[0..AAC_MAX_CHANNELS - 1] of TAacSpec;
    FGuard3: QWord;
    FTime: array[0..AAC_MAX_CHANNELS - 1, 0..AAC_FRAME_LEN - 1] of double;
    FGuard4: QWord;
    FTransf: array[0..2 * AAC_FRAME_LEN - 1] of double;
    FGuard5: QWord;
    // the work space of the transform: pairs of numbers
    FWork: array[0..4 * AAC_FRAME_LEN - 1] of double;
    FGuard6: QWord;
    FChannels: integer;          // channels found in the frame so far
    FHasSbr: boolean;
    procedure CheckGuards;
    function DecodeOne(AData: PByte; ASize: integer; AFrameIndex: integer): boolean;
    function IcsInfo(AIcs: PAacIcs): boolean;
    function WindowGroupingInfo(AIcs: PAacIcs): boolean;
    function SectionData(AIcs: PAacIcs): boolean;
    function ScaleFactorData(AIcs: PAacIcs): boolean;
    function PulseData(AIcs: PAacIcs): boolean;
    procedure TnsData(AIcs: PAacIcs);
    function SpectralData(AIcs: PAacIcs; AQuant: PAacQuant): boolean;
    function IndividualChannelStream(AIcs: PAacIcs; ACommonWindow: boolean; AQuant: PAacQuant): boolean;
    function SingleChannelElement: boolean;
    function ChannelPairElement: boolean;
    function FillElement: boolean;
    function DataStreamElement: boolean;
    function ProgramConfigElement: boolean;
    function QuantToSpec(AIcs: PAacIcs; AQuant: PAacQuant; ASpec: PAacSpec): boolean;
    procedure PnsDecode(ALeft, ARight: PAacIcs; ASpecL, ASpecR: PAacSpec);
    procedure MsDecode(ALeft, ARight: PAacIcs; ASpecL, ASpecR: PAacSpec);
    procedure IsDecode(ALeft, ARight: PAacIcs; ASpecL, ASpecR: PAacSpec);
    procedure TnsDecodeFrame(AIcs: PAacIcs; ASpec: PAacSpec);
    procedure FilterBank(ACh: integer; AIcs: PAacIcs);
    procedure GenRandVector(ASpec: PAacSpec; AFirst, AScaleFactor, ASize: integer; var R1, R2: cardinal);
  public
    constructor Create(const ACfg: TAacConfig);
    // Forgets everything of the frames before (after a seek)
    procedure Reset;
    // One raw data block of ASize bytes. False when it cannot be decoded:
    // the caller plays silence for it, and the frames behind it start anew.
    // AFrameIndex: the number of the frame in its stream. The noise that a
    // frame asks for is drawn from it, so a frame gives the same samples
    // whatever was decoded before it.
    function DecodeFrame(AData: PByte; ASize: integer; AFrameIndex: integer = 0): boolean;
    // After DecodeFrame: the channels the frame held, the 1024 samples of
    // each (full scale = 32768), and whether it carried the description of
    // the high efficiency kinds
    property Channels: integer read FChannels;
    function Samples(ACh: integer): PDouble;
    property HasSbrData: boolean read FHasSbr;
    property Config: TAacConfig read FCfg;
  end;

// The description of a stream in an MP4 file (AudioSpecificConfig)
function AacParseConfig(AData: PByte; ASize: integer): TAacConfig;
// The header of a frame of a raw .aac file at AData (Valid = False: none)
function AacParseAdts(AData: PByte; AAvail: integer): TAdtsHeader;
function AacSampleRateOf(ASrIndex: integer): integer;
// The transform of a block of AN / 2 lines into AN samples by its formula,
// slowly: what the fast one must give (for the tests)
procedure AacImdctByFormula(AIn, AOut: PDouble; AN: integer);
procedure AacImdctFast(AIn, AOut: PDouble; AN: integer);

implementation

uses
  Math;

{$I ALDecAacHuff.inc}

const
  ONLY_LONG_SEQUENCE   = 0;
  LONG_START_SEQUENCE  = 1;
  EIGHT_SHORT_SEQUENCE = 2;
  LONG_STOP_SEQUENCE   = 3;

  ZERO_HCB       = 0;
  FIRST_PAIR_HCB = 5;
  ESC_HCB        = 11;
  NOISE_HCB      = 13;
  INTENSITY_HCB2 = 14;
  INTENSITY_HCB  = 15;

  ID_SCE = 0;
  ID_CPE = 1;
  ID_CCE = 2;
  ID_LFE = 3;
  ID_DSE = 4;
  ID_PCE = 5;
  ID_FIL = 6;
  ID_END = 7;

  EXT_SBR_DATA     = 13;
  EXT_SBR_DATA_CRC = 14;

  TNS_MAX_ORDER = 20;
  IQ_TABLE_SIZE = 8192;
  N_SHORT       = AAC_FRAME_LEN div 8;

  SAMPLE_RATES: array[0..11] of integer = (96000, 88200, 64000, 48000, 44100, 32000,
    24000, 22050, 16000, 12000, 11025, 8000);

  NUM_SWB_1024: array[0..11] of byte = (41, 41, 47, 49, 49, 51, 47, 47, 43, 43, 43, 40);
  NUM_SWB_128: array[0..11] of byte = (12, 12, 12, 14, 14, 14, 15, 15, 15, 15, 15, 15);

  SWB_1024_96: array[0..41] of word = (0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56,
    64, 72, 80, 88, 96, 108, 120, 132, 144, 156, 172, 188, 212, 240,
    276, 320, 384, 448, 512, 576, 640, 704, 768, 832, 896, 960, 1024);
  SWB_1024_64: array[0..47] of word = (0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48, 52, 56,
    64, 72, 80, 88, 100, 112, 124, 140, 156, 172, 192, 216, 240, 268,
    304, 344, 384, 424, 464, 504, 544, 584, 624, 664, 704, 744, 784, 824,
    864, 904, 944, 984, 1024);
  SWB_1024_48: array[0..49] of word = (0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 48, 56, 64, 72,
    80, 88, 96, 108, 120, 132, 144, 160, 176, 196, 216, 240, 264, 292,
    320, 352, 384, 416, 448, 480, 512, 544, 576, 608, 640, 672, 704, 736,
    768, 800, 832, 864, 896, 928, 1024);
  SWB_1024_32: array[0..51] of word = (0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 48, 56, 64, 72,
    80, 88, 96, 108, 120, 132, 144, 160, 176, 196, 216, 240, 264, 292,
    320, 352, 384, 416, 448, 480, 512, 544, 576, 608, 640, 672, 704, 736,
    768, 800, 832, 864, 896, 928, 960, 992, 1024);
  SWB_1024_24: array[0..47] of word = (0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 52, 60, 68,
    76, 84, 92, 100, 108, 116, 124, 136, 148, 160, 172, 188, 204, 220,
    240, 260, 284, 308, 336, 364, 396, 432, 468, 508, 552, 600, 652, 704,
    768, 832, 896, 960, 1024);
  SWB_1024_16: array[0..43] of word = (0, 8, 16, 24, 32, 40, 48, 56, 64, 72, 80, 88, 100, 112, 124,
    136, 148, 160, 172, 184, 196, 212, 228, 244, 260, 280, 300, 320, 344,
    368, 396, 424, 456, 492, 532, 572, 616, 664, 716, 772, 832, 896, 960, 1024);
  SWB_1024_8: array[0..40] of word = (0, 12, 24, 36, 48, 60, 72, 84, 96, 108, 120, 132, 144, 156, 172,
    188, 204, 220, 236, 252, 268, 288, 308, 328, 348, 372, 396, 420, 448,
    476, 508, 544, 580, 620, 664, 712, 764, 820, 880, 944, 1024);

  SWB_128_96: array[0..12] of word = (0, 4, 8, 12, 16, 20, 24, 32, 40, 48, 64, 92, 128);
  SWB_128_48: array[0..14] of word = (0, 4, 8, 12, 16, 20, 28, 36, 44, 56, 68, 80, 96, 112, 128);
  SWB_128_24: array[0..15] of word = (0, 4, 8, 12, 16, 20, 24, 28, 36, 44, 52, 64, 76, 92, 108, 128);
  SWB_128_16: array[0..15] of word = (0, 4, 8, 12, 16, 20, 24, 28, 32, 40, 48, 60, 72, 88, 108, 128);
  SWB_128_8: array[0..15] of word = (0, 4, 8, 12, 16, 20, 24, 28, 36, 44, 52, 60, 72, 88, 108, 128);

  // the highest band the tone-shaping tool reaches: long and short windows
  TNS_SFB_MAX: array[0..11, 0..1] of byte = ((31, 9), (31, 9), (34, 10), (40, 14), (42, 14),
    (51, 14), (46, 14), (46, 14), (42, 14), (42, 14), (42, 14), (39, 14));

  TNS_COEF_0_3: array[0..15] of double = (0.0, 0.4338837391, 0.7818314825, 0.9749279122,
    -0.9848077530, -0.8660254038, -0.6427876097, -0.3420201433,
    -0.4338837391, -0.7818314825, -0.9749279122, -0.9749279122,
    -0.9848077530, -0.8660254038, -0.6427876097, -0.3420201433);
  TNS_COEF_0_4: array[0..15] of double = (0.0, 0.2079116908, 0.4067366431, 0.5877852523,
    0.7431448255, 0.8660254038, 0.9510565163, 0.9945218954,
    -0.9957341763, -0.9618256432, -0.8951632914, -0.7980172273,
    -0.6736956436, -0.5264321629, -0.3612416662, -0.1837495178);
  TNS_COEF_1_3: array[0..15] of double = (0.0, 0.4338837391, -0.6427876097, -0.3420201433,
    0.9749279122, 0.7818314825, -0.6427876097, -0.3420201433,
    -0.4338837391, -0.7818314825, -0.6427876097, -0.3420201433,
    -0.7818314825, -0.4338837391, -0.6427876097, -0.3420201433);
  TNS_COEF_1_4: array[0..15] of double = (0.0, 0.2079116908, 0.4067366431, 0.5877852523,
    -0.6736956436, -0.5264321629, -0.3612416662, -0.1837495178,
    0.9945218954, 0.9510565163, 0.8660254038, 0.7431448255,
    -0.6736956436, -0.5264321629, -0.3612416662, -0.1837495178);

type
  TComplex = record
    Re, Im: double;
  end;
  PComplex = ^TComplex;

  // The tables of a transform of one size
  TMdctTab = record
    N: integer;                    // samples out; N / 2 lines in
    Bits: integer;
    Rev: array of integer;         // bit reversal
    Twid: array of TComplex;       // e^(+i 2 pi k / N), k < N / 2
    Pre: array of TComplex;        // e^(i pi n0 k / (N / 2)), k < N / 2
    Post: array of TComplex;       // (2 / N) e^(i pi (n + n0) / N), n < N
  end;

var
  IqTable: array[0..IQ_TABLE_SIZE - 1] of double;      // x^(4/3)
  Pow2Sf: array[0..255] of double;                     // 2^(0.25 (sf - 100))
  Parity: array[0..255] of byte;
  // [shape: 0 sine, 1 Kaiser-Bessel][index]: the rising half of the window
  LongWindow: array[0..1, 0..AAC_FRAME_LEN - 1] of double;
  ShortWindow: array[0..1, 0..N_SHORT - 1] of double;
  Mdct2048, Mdct256: TMdctTab;

{ --- the transform ------------------------------------------------------------- }

procedure InitMdct(var T: TMdctTab; AN: integer);
var
  I, J, B, M: integer;
  N0, A: double;
begin
  T.N := AN;
  T.Bits := 0;
  while (1 shl T.Bits) < AN do
    Inc(T.Bits);
  M := AN div 2;
  SetLength(T.Rev, AN);
  SetLength(T.Twid, M);
  SetLength(T.Pre, M);
  SetLength(T.Post, AN);
  for I := 0 to AN - 1 do
  begin
    J := 0;
    for B := 0 to T.Bits - 1 do
      if (I and (1 shl B)) <> 0 then
        J := J or (1 shl (T.Bits - 1 - B));
    T.Rev[I] := J;
  end;
  for I := 0 to M - 1 do
  begin
    A := 2.0 * Pi * I / AN;
    T.Twid[I].Re := Cos(A);
    T.Twid[I].Im := Sin(A);
  end;
  N0 := (M + 1) / 2.0;
  for I := 0 to M - 1 do
  begin
    A := Pi * N0 * I / M;
    T.Pre[I].Re := Cos(A);
    T.Pre[I].Im := Sin(A);
  end;
  for I := 0 to AN - 1 do
  begin
    A := Pi * (I + N0) / AN;
    T.Post[I].Re := 2.0 / AN * Cos(A);
    T.Post[I].Im := 2.0 / AN * Sin(A);
  end;
end;

// x[n] = 2/N sum X[k] cos(2 pi / N (n + n0) (k + 1/2)), n0 = (N/2 + 1) / 2:
// the lines turned by their phase, one transform of N points with the upper
// half empty, and the result turned again. AWork: room for N pairs of
// numbers, the caller's own (the tables are shared by every decoder).
procedure Imdct(const T: TMdctTab; AIn, AOut: PDouble; AWork: Pointer);
var
  N, M, I, J, K, Len, Half, Step: integer;
  W: PComplex;
  A, B: PComplex;
  Tr, Ti, Ur, Ui: double;
begin
  N := T.N;
  M := N div 2;
  W := PComplex(AWork);
  for I := 0 to M - 1 do
  begin
    J := T.Rev[I];
    W[J].Re := AIn[I] * T.Pre[I].Re;
    W[J].Im := AIn[I] * T.Pre[I].Im;
  end;
  for I := M to N - 1 do
  begin
    J := T.Rev[I];
    W[J].Re := 0.0;
    W[J].Im := 0.0;
  end;

  Len := 2;
  while Len <= N do
  begin
    Half := Len div 2;
    Step := N div Len;
    I := 0;
    while I < N do
    begin
      K := 0;
      for J := 0 to Half - 1 do
      begin
        A := @W[I + J];
        B := @W[I + J + Half];
        Tr := B^.Re * T.Twid[K].Re - B^.Im * T.Twid[K].Im;
        Ti := B^.Re * T.Twid[K].Im + B^.Im * T.Twid[K].Re;
        Ur := A^.Re;
        Ui := A^.Im;
        A^.Re := Ur + Tr;
        A^.Im := Ui + Ti;
        B^.Re := Ur - Tr;
        B^.Im := Ui - Ti;
        Inc(K, Step);
      end;
      Inc(I, Len);
    end;
    Len := Len * 2;
  end;

  for I := 0 to N - 1 do
    AOut[I] := W[I].Re * T.Post[I].Re - W[I].Im * T.Post[I].Im;
end;

procedure AacImdctFast(AIn, AOut: PDouble; AN: integer);
var
  Work: array of TComplex;
begin
  Work := nil;
  SetLength(Work, AN);
  if AN = 2 * AAC_FRAME_LEN then
    Imdct(Mdct2048, AIn, AOut, @Work[0])
  else if AN = 2 * N_SHORT then
    Imdct(Mdct256, AIn, AOut, @Work[0]);
end;

procedure AacImdctByFormula(AIn, AOut: PDouble; AN: integer);
var
  N, K: integer;
  N0, S: double;
begin
  N0 := (AN div 2 + 1) / 2.0;
  for N := 0 to AN - 1 do
  begin
    S := 0.0;
    for K := 0 to AN div 2 - 1 do
      S := S + AIn[K] * Cos(2.0 * Pi / AN * (N + N0) * (K + 0.5));
    AOut[N] := S * 2.0 / AN;
  end;
end;

{ --- bits ---------------------------------------------------------------------- }

procedure BitsInit(out B: TAacBits; AData: PByte; ABytes: integer);
begin
  B.Buf   := AData;
  B.Pos   := 0;
  B.Limit := ABytes * 8;
  B.Error := False;
end;

// The next N bits (N <= 25) without taking them; 0 for what lies past the end
{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function ShowBits(var B: TAacBits; N: integer): cardinal;
var
  P, Sh, I: integer;
  V: cardinal;
begin
  if N <= 0 then
    Exit(0);
  P := B.Pos shr 3;
  V := 0;
  for I := 0 to 3 do
  begin
    V := V shl 8;
    if (P + I) * 8 < B.Limit then
      V := V or B.Buf[P + I];
  end;
  Sh := B.Pos and 7;
  V := cardinal(V shl Sh);
  Result := V shr (32 - N);
end;
{$pop}

procedure FlushBits(var B: TAacBits; N: integer); inline;
begin
  Inc(B.Pos, N);
  if B.Pos > B.Limit then
    B.Error := True;
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function GetBits(var B: TAacBits; N: integer): cardinal;
begin
  if N <= 0 then
    Exit(0);
  if N > 25 then
  begin
    Result := GetBits(B, N - 16) shl 16;
    Result := Result or GetBits(B, 16);
    Exit;
  end;
  Result := ShowBits(B, N);
  FlushBits(B, N);
end;
{$pop}

function Get1Bit(var B: TAacBits): cardinal; inline;
begin
  Result := GetBits(B, 1);
end;

procedure ByteAlign(var B: TAacBits);
begin
  if (B.Pos and 7) <> 0 then
    FlushBits(B, 8 - (B.Pos and 7));
end;

{ --- Huffman -------------------------------------------------------------------- }

function HuffmanScaleFactor(var B: TAacBits): integer;
var
  Offset: integer;
begin
  Offset := 0;
  while AAC_HCB_SF[Offset * 2 + 1] <> 0 do
  begin
    Inc(Offset, AAC_HCB_SF[Offset * 2 + integer(Get1Bit(B))]);
    if B.Error or (Offset < 0) or (Offset > 240) then
      Exit(60);
  end;
  Result := AAC_HCB_SF[Offset * 2];
end;

procedure HuffmanSignBits(var B: TAacBits; Sp: PSmallInt; ALen: integer);
var
  I: integer;
begin
  for I := 0 to ALen - 1 do
    if Sp[I] <> 0 then
      if Get1Bit(B) <> 0 then
        Sp[I] := -Sp[I];
end;

// False: an escape that is too long
function HuffmanGetEscape(var B: TAacBits; Sp: PSmallInt): boolean;
var
  Neg: boolean;
  I, Off, J: integer;
begin
  Result := True;
  if Sp^ < 0 then
  begin
    if Sp^ <> -16 then Exit;
    Neg := True;
  end
  else
  begin
    if Sp^ <> 16 then Exit;
    Neg := False;
  end;
  I := 4;
  while I < 16 do
  begin
    if Get1Bit(B) = 0 then
      Break;
    Inc(I);
  end;
  if I >= 16 then
    Exit(False);
  Off := GetBits(B, I);
  J := Off or (1 shl I);
  // more than the quantizer can hold: the frame is damaged
  if J >= IQ_TABLE_SIZE then
    Exit(False);
  if Neg then
    J := -J;
  Sp^ := J;
end;

// Codebooks that are looked up in two steps: four values or two per code
function Huffman2Step(ARoot: PSmallInt; ARootBits: integer; ATable: PSmallInt; AWidth, ACount: integer;
  var B: TAacBits; Sp: PSmallInt): boolean;
var
  Cw, Offset, Extra, I: integer;
begin
  Cw     := ShowBits(B, ARootBits);
  Offset := ARoot[Cw * 2];
  Extra  := ARoot[Cw * 2 + 1];
  if Extra <> 0 then
  begin
    FlushBits(B, ARootBits);
    Inc(Offset, ShowBits(B, Extra));
    if (Offset < 0) or (Offset >= ACount) then
      Exit(False);
    FlushBits(B, ATable[Offset * AWidth] - ARootBits);
  end
  else
  begin
    if (Offset < 0) or (Offset >= ACount) then
      Exit(False);
    FlushBits(B, ATable[Offset * AWidth]);
  end;
  for I := 1 to AWidth - 1 do
    Sp[I - 1] := ATable[Offset * AWidth + I];
  Result := True;
end;

// Codebooks that are walked bit by bit
function HuffmanBinary(ATable: PSmallInt; AWidth, ACount: integer; var B: TAacBits; Sp: PSmallInt): boolean;
var
  Offset, I: integer;
begin
  Offset := 0;
  while ATable[Offset * AWidth] = 0 do
  begin
    Inc(Offset, ATable[Offset * AWidth + 1 + integer(Get1Bit(B))]);
    if B.Error or (Offset < 0) or (Offset >= ACount) then
      Exit(False);
  end;
  for I := 1 to AWidth - 1 do
    Sp[I - 1] := ATable[Offset * AWidth + I];
  Result := True;
end;

function HuffmanSpectralData(ACb: integer; var B: TAacBits; Sp: PSmallInt): boolean;
begin
  case ACb of
    1: Result := Huffman2Step(@AAC_HCB1_1[0], 5, @AAC_HCB1_2[0], 5, Length(AAC_HCB1_2) div 5, B, Sp);
    2: Result := Huffman2Step(@AAC_HCB2_1[0], 5, @AAC_HCB2_2[0], 5, Length(AAC_HCB2_2) div 5, B, Sp);
    3: begin
         Result := HuffmanBinary(@AAC_HCB3[0], 5, Length(AAC_HCB3) div 5, B, Sp);
         if Result then HuffmanSignBits(B, Sp, 4);
       end;
    4: begin
         Result := Huffman2Step(@AAC_HCB4_1[0], 5, @AAC_HCB4_2[0], 5, Length(AAC_HCB4_2) div 5, B, Sp);
         if Result then HuffmanSignBits(B, Sp, 4);
       end;
    5: Result := HuffmanBinary(@AAC_HCB5[0], 3, Length(AAC_HCB5) div 3, B, Sp);
    6: Result := Huffman2Step(@AAC_HCB6_1[0], 5, @AAC_HCB6_2[0], 3, Length(AAC_HCB6_2) div 3, B, Sp);
    7: begin
         Result := HuffmanBinary(@AAC_HCB7[0], 3, Length(AAC_HCB7) div 3, B, Sp);
         if Result then HuffmanSignBits(B, Sp, 2);
       end;
    8: begin
         Result := Huffman2Step(@AAC_HCB8_1[0], 5, @AAC_HCB8_2[0], 3, Length(AAC_HCB8_2) div 3, B, Sp);
         if Result then HuffmanSignBits(B, Sp, 2);
       end;
    9: begin
         Result := HuffmanBinary(@AAC_HCB9[0], 3, Length(AAC_HCB9) div 3, B, Sp);
         if Result then HuffmanSignBits(B, Sp, 2);
       end;
    10: begin
          Result := Huffman2Step(@AAC_HCB10_1[0], 6, @AAC_HCB10_2[0], 3, Length(AAC_HCB10_2) div 3, B, Sp);
          if Result then HuffmanSignBits(B, Sp, 2);
        end;
    11: begin
          Result := Huffman2Step(@AAC_HCB11_1[0], 5, @AAC_HCB11_2[0], 3, Length(AAC_HCB11_2) div 3, B, Sp);
          if Result then
          begin
            HuffmanSignBits(B, Sp, 2);
            Result := HuffmanGetEscape(B, @Sp[0]) and HuffmanGetEscape(B, @Sp[1]);
          end;
        end;
  else
    Result := False;
  end;
end;

{ --- headers ---------------------------------------------------------------------- }

function AacSampleRateOf(ASrIndex: integer): integer;
begin
  if (ASrIndex >= 0) and (ASrIndex <= 11) then
    Result := SAMPLE_RATES[ASrIndex]
  else
    Result := 0;
end;

function SrIndexOf(ARate: integer): integer;
var
  I: integer;
begin
  Result := -1;
  for I := 0 to 11 do
    if SAMPLE_RATES[I] = ARate then
      Exit(I);
end;

function ReadObjectType(var B: TAacBits): integer;
begin
  Result := GetBits(B, 5);
  if Result = 31 then
    Result := 32 + integer(GetBits(B, 6));
end;

// A sample rate index, or the rate itself in 24 bits behind index 15
function ReadSrIndex(var B: TAacBits; out ARate: integer): integer;
begin
  Result := GetBits(B, 4);
  if Result = 15 then
  begin
    ARate  := GetBits(B, 24);
    Result := SrIndexOf(ARate);
  end
  else
    ARate := AacSampleRateOf(Result);
end;

function AacParseConfig(AData: PByte; ASize: integer): TAacConfig;
var
  B: TAacBits;
  ExtRate, ExtType: integer;
begin
  Result := Default(TAacConfig);
  Result.Refusal := AAC_NOT_AAC;
  if (AData = nil) or (ASize < 2) then
    Exit;
  BitsInit(B, AData, ASize);

  Result.ObjectType    := ReadObjectType(B);
  Result.SrIndex       := ReadSrIndex(B, Result.SampleRate);
  Result.ChannelConfig := GetBits(B, 4);
  if B.Error then
    Exit;

  // the high efficiency kinds, said outright: the kind of the core follows
  if (Result.ObjectType = 5) or (Result.ObjectType = 29) then
  begin
    Result.Refusal := AAC_HIGH_EFFICIENCY;
    Exit;
  end;
  if Result.ObjectType <> 2 then
  begin
    Result.Refusal := AAC_KIND;
    Exit;
  end;
  if (Result.SrIndex < 0) or (Result.SrIndex > 11) then
    Exit;

  // frames of 960 samples; a stream that leans on another one
  if Get1Bit(B) <> 0 then
  begin
    Result.Refusal := AAC_FRAME_960;
    Exit;
  end;
  if Get1Bit(B) <> 0 then
    GetBits(B, 14);
  Get1Bit(B);   // extension flag
  if B.Error then
    Exit;

  if Result.ChannelConfig > 2 then
  begin
    Result.Refusal := AAC_CHANNELS;
    Exit;
  end;

  // the high efficiency kinds, said behind the description of the core
  // (only looked for when the channels are named: else a list of the
  // channels stands here)
  if (Result.ChannelConfig <> 0) and (B.Limit - B.Pos >= 16) and (ShowBits(B, 11) = $2B7) then
  begin
    FlushBits(B, 11);
    ExtType := ReadObjectType(B);
    if (ExtType = 5) and (Get1Bit(B) <> 0) and (not B.Error) then
    begin
      ReadSrIndex(B, ExtRate);
      Result.Refusal := AAC_HIGH_EFFICIENCY;
      Exit;
    end;
  end;

  Result.Refusal := AAC_OK;
end;

function AacParseAdts(AData: PByte; AAvail: integer): TAdtsHeader;
var
  Layer, Profile: integer;
begin
  Result := Default(TAdtsHeader);
  if AAvail < 7 then
    Exit;
  // twelve bits set, then the layer, which is always 0
  if (AData[0] <> $FF) or ((AData[1] and $F0) <> $F0) then
    Exit;
  Layer := (AData[1] shr 1) and 3;
  if Layer <> 0 then
    Exit;
  if (AData[1] and 1) <> 0 then
    Result.HeaderBytes := 7
  else
    Result.HeaderBytes := 9;
  Profile := AData[2] shr 6;
  Result.Config.ObjectType    := Profile + 1;
  Result.Config.SrIndex       := (AData[2] shr 2) and 15;
  Result.Config.SampleRate    := AacSampleRateOf(Result.Config.SrIndex);
  Result.Config.ChannelConfig := ((AData[2] and 1) shl 2) or (AData[3] shr 6);
  Result.FrameBytes := ((integer(AData[3]) and 3) shl 11) or (integer(AData[4]) shl 3) or (AData[5] shr 5);
  Result.Blocks     := (AData[6] and 3) + 1;
  if (Result.Config.SrIndex > 11) or (Result.FrameBytes <= Result.HeaderBytes) then
    Exit;
  if Result.Config.ObjectType <> 2 then
    Result.Config.Refusal := AAC_KIND
  else if Result.Config.ChannelConfig > 2 then
    Result.Config.Refusal := AAC_CHANNELS
  else
    Result.Config.Refusal := AAC_OK;
  Result.Valid := True;
end;

{ --- TAacDecoder: reading a frame ------------------------------------------------- }

constructor TAacDecoder.Create(const ACfg: TAacConfig);
begin
  inherited Create;
  FCfg := ACfg;
  FGuard0 := AU_GUARD;
  FGuard1 := AU_GUARD;
  FGuard2 := AU_GUARD;
  FGuard3 := AU_GUARD;
  FGuard4 := AU_GUARD;
  FGuard5 := AU_GUARD;
  FGuard6 := AU_GUARD;
  Reset;
end;

// A buffer written past its end has changed the value behind it. The values
// are put back, so one fault is reported once.
procedure TAacDecoder.CheckGuards;
var
  Which: integer;
begin
  Which := -1;
  if FGuard6 <> AU_GUARD then Which := 6;
  if FGuard5 <> AU_GUARD then Which := 5;
  if FGuard4 <> AU_GUARD then Which := 4;
  if FGuard3 <> AU_GUARD then Which := 3;
  if FGuard2 <> AU_GUARD then Which := 2;
  if FGuard1 <> AU_GUARD then Which := 1;
  if FGuard0 <> AU_GUARD then Which := 0;
  if Which < 0 then
    Exit;
  FGuard0 := AU_GUARD;
  FGuard1 := AU_GUARD;
  FGuard2 := AU_GUARD;
  FGuard3 := AU_GUARD;
  FGuard4 := AU_GUARD;
  FGuard5 := AU_GUARD;
  FGuard6 := AU_GUARD;
  Reset;
  raise EAuGuard.CreateFmt('AAC decoder: buffer %d was written past its end', [Which]);
end;

procedure TAacDecoder.Reset;
begin
  FillChar(FOverlap, SizeOf(FOverlap), 0);
  FillChar(FPrevShape, SizeOf(FPrevShape), 0);
  FillChar(FTime, SizeOf(FTime), 0);
  FRng1 := $2BB431EA;
  FRng2 := $206155B7;
  FChannels := 0;
  FHasSbr := False;
end;

function TAacDecoder.Samples(ACh: integer): PDouble;
begin
  if (ACh < 0) or (ACh >= AAC_MAX_CHANNELS) then
    ACh := 0;
  Result := @FTime[ACh, 0];
end;

function TAacDecoder.WindowGroupingInfo(AIcs: PAacIcs): boolean;
var
  I, G, Sf, Width, SectSfb, Offset: integer;
  Long, Short: PWord;
begin
  Result := False;
  Sf := FCfg.SrIndex;
  if (Sf < 0) or (Sf > 11) then
    Exit;

  case Sf of
    0, 1: begin Long := @SWB_1024_96[0]; Short := @SWB_128_96[0]; end;
    2:    begin Long := @SWB_1024_64[0]; Short := @SWB_128_96[0]; end;
    3, 4: begin Long := @SWB_1024_48[0]; Short := @SWB_128_48[0]; end;
    5:    begin Long := @SWB_1024_32[0]; Short := @SWB_128_48[0]; end;
    6, 7: begin Long := @SWB_1024_24[0]; Short := @SWB_128_24[0]; end;
    8, 9, 10: begin Long := @SWB_1024_16[0]; Short := @SWB_128_16[0]; end;
  else
    begin Long := @SWB_1024_8[0]; Short := @SWB_128_8[0]; end;
  end;

  if AIcs^.WindowSequence <> EIGHT_SHORT_SEQUENCE then
  begin
    AIcs^.NumWindows           := 1;
    AIcs^.NumWindowGroups      := 1;
    AIcs^.WindowGroupLength[0] := 1;
    AIcs^.NumSwb := NUM_SWB_1024[Sf];
    if AIcs^.MaxSfb > AIcs^.NumSwb then
      Exit;
    for I := 0 to AIcs^.NumSwb - 1 do
    begin
      AIcs^.SectSfbOffset[0, I] := Long[I];
      AIcs^.SwbOffset[I]        := Long[I];
    end;
    AIcs^.SectSfbOffset[0, AIcs^.NumSwb] := AAC_FRAME_LEN;
    AIcs^.SwbOffset[AIcs^.NumSwb]        := AAC_FRAME_LEN;
    AIcs^.SwbOffsetMax := AAC_FRAME_LEN;
  end
  else
  begin
    AIcs^.NumWindows           := 8;
    AIcs^.NumWindowGroups      := 1;
    AIcs^.WindowGroupLength[0] := 1;
    AIcs^.NumSwb := NUM_SWB_128[Sf];
    if AIcs^.MaxSfb > AIcs^.NumSwb then
      Exit;
    for I := 0 to AIcs^.NumSwb - 1 do
      AIcs^.SwbOffset[I] := Short[I];
    AIcs^.SwbOffset[AIcs^.NumSwb] := N_SHORT;
    AIcs^.SwbOffsetMax := N_SHORT;

    for I := 0 to AIcs^.NumWindows - 2 do
      if (AIcs^.ScaleFactorGrouping and (1 shl (6 - I))) = 0 then
      begin
        Inc(AIcs^.NumWindowGroups);
        AIcs^.WindowGroupLength[AIcs^.NumWindowGroups - 1] := 1;
      end
      else
        Inc(AIcs^.WindowGroupLength[AIcs^.NumWindowGroups - 1]);

    // the offsets of the bands of a group, the windows of the group in a row
    for G := 0 to AIcs^.NumWindowGroups - 1 do
    begin
      SectSfb := 0;
      Offset  := 0;
      for I := 0 to AIcs^.NumSwb - 1 do
      begin
        if I + 1 = AIcs^.NumSwb then
          Width := N_SHORT - Short[I]
        else
          Width := Short[I + 1] - Short[I];
        Width := Width * AIcs^.WindowGroupLength[G];
        AIcs^.SectSfbOffset[G, SectSfb] := Offset;
        Inc(SectSfb);
        Inc(Offset, Width);
      end;
      AIcs^.SectSfbOffset[G, SectSfb] := Offset;
    end;
  end;
  Result := True;
end;

function TAacDecoder.IcsInfo(AIcs: PAacIcs): boolean;
begin
  Result := False;
  if Get1Bit(FBits) <> 0 then
    Exit;   // reserved
  AIcs^.WindowSequence := GetBits(FBits, 2);
  AIcs^.WindowShape    := Get1Bit(FBits);
  if AIcs^.WindowSequence = EIGHT_SHORT_SEQUENCE then
  begin
    AIcs^.MaxSfb := GetBits(FBits, 4);
    AIcs^.ScaleFactorGrouping := GetBits(FBits, 7);
  end
  else
  begin
    AIcs^.MaxSfb := GetBits(FBits, 6);
    AIcs^.ScaleFactorGrouping := 0;
  end;
  if not WindowGroupingInfo(AIcs) then
    Exit;
  if AIcs^.WindowSequence <> EIGHT_SHORT_SEQUENCE then
    // prediction: not part of AAC-LC
    if Get1Bit(FBits) <> 0 then
      Exit;
  Result := not FBits.Error;
end;

function TAacDecoder.SectionData(AIcs: PAacIcs): boolean;
var
  G, K, I, SectBits, SectLim, SectEsc, SectLen, Incr, Sfb, Cb: integer;
begin
  Result := False;
  if AIcs^.WindowSequence = EIGHT_SHORT_SEQUENCE then
  begin
    SectBits := 3;
    SectLim  := 8 * 15;
  end
  else
  begin
    SectBits := 5;
    SectLim  := 51;
  end;
  SectEsc := (1 shl SectBits) - 1;

  for G := 0 to AIcs^.NumWindowGroups - 1 do
  begin
    K := 0;
    I := 0;
    while K < AIcs^.MaxSfb do
    begin
      if FBits.Error or (I >= SectLim) then
        Exit;
      Cb := GetBits(FBits, 4);
      if Cb = 12 then
        Exit;
      AIcs^.SectCb[G, I] := Cb;
      SectLen := 0;
      Incr := GetBits(FBits, SectBits);
      while Incr = SectEsc do
      begin
        Inc(SectLen, Incr);
        if SectLen > SectLim then
          Exit;
        Incr := GetBits(FBits, SectBits);
      end;
      Inc(SectLen, Incr);
      AIcs^.SectStart[G, I] := K;
      AIcs^.SectEnd[G, I]   := K + SectLen;
      if (SectLen > SectLim) or (K + SectLen > SectLim) or (K + SectLen > AIcs^.MaxSfb) then
        Exit;
      for Sfb := K to K + SectLen - 1 do
        AIcs^.SfbCb[G, Sfb] := Cb;
      Inc(K, SectLen);
      Inc(I);
    end;
    AIcs^.NumSec[G] := I;
    if K <> AIcs^.MaxSfb then
      Exit;
  end;
  Result := True;
end;

function TAacDecoder.ScaleFactorData(AIcs: PAacIcs): boolean;
var
  G, Sfb, T, ScaleFactor, IsPosition, NoiseEnergy: integer;
  NoisePcm: boolean;
begin
  Result := False;
  ScaleFactor := AIcs^.GlobalGain;
  IsPosition  := 0;
  NoisePcm    := True;
  NoiseEnergy := AIcs^.GlobalGain - 90;

  for G := 0 to AIcs^.NumWindowGroups - 1 do
    for Sfb := 0 to AIcs^.MaxSfb - 1 do
      case AIcs^.SfbCb[G, Sfb] of
        ZERO_HCB:
          AIcs^.ScaleFactors[G, Sfb] := 0;
        INTENSITY_HCB, INTENSITY_HCB2:
          begin
            T := HuffmanScaleFactor(FBits);
            Inc(IsPosition, T - 60);
            AIcs^.ScaleFactors[G, Sfb] := IsPosition;
          end;
        NOISE_HCB:
          begin
            if NoisePcm then
            begin
              NoisePcm := False;
              T := integer(GetBits(FBits, 9)) - 256;
            end
            else
              T := HuffmanScaleFactor(FBits) - 60;
            Inc(NoiseEnergy, T);
            AIcs^.ScaleFactors[G, Sfb] := NoiseEnergy;
          end;
      else
        begin
          T := HuffmanScaleFactor(FBits);
          Inc(ScaleFactor, T - 60);
          if (ScaleFactor < 0) or (ScaleFactor > 255) then
            Exit;
          AIcs^.ScaleFactors[G, Sfb] := ScaleFactor;
        end;
      end;
  Result := not FBits.Error;
end;

function TAacDecoder.PulseData(AIcs: PAacIcs): boolean;
var
  I: integer;
begin
  AIcs^.NumberPulse   := GetBits(FBits, 2);
  AIcs^.PulseStartSfb := GetBits(FBits, 6);
  if AIcs^.PulseStartSfb > AIcs^.NumSwb then
    Exit(False);
  for I := 0 to AIcs^.NumberPulse do
  begin
    AIcs^.PulseOffset[I] := GetBits(FBits, 5);
    AIcs^.PulseAmp[I]    := GetBits(FBits, 4);
  end;
  Result := True;
end;

procedure TAacDecoder.TnsData(AIcs: PAacIcs);
var
  W, Filt, I, CoefBits, StartCoefBits, NFiltBits, LengthBits, OrderBits: integer;
begin
  FillChar(AIcs^.Tns, SizeOf(AIcs^.Tns), 0);
  if AIcs^.WindowSequence = EIGHT_SHORT_SEQUENCE then
  begin
    NFiltBits  := 1;
    LengthBits := 4;
    OrderBits  := 3;
  end
  else
  begin
    NFiltBits  := 2;
    LengthBits := 6;
    OrderBits  := 5;
  end;
  for W := 0 to AIcs^.NumWindows - 1 do
  begin
    StartCoefBits := 3;
    AIcs^.Tns.NFilt[W] := GetBits(FBits, NFiltBits);
    if AIcs^.Tns.NFilt[W] <> 0 then
    begin
      AIcs^.Tns.CoefRes[W] := Get1Bit(FBits);
      if AIcs^.Tns.CoefRes[W] <> 0 then
        StartCoefBits := 4;
    end;
    for Filt := 0 to AIcs^.Tns.NFilt[W] - 1 do
    begin
      AIcs^.Tns.Length[W, Filt] := GetBits(FBits, LengthBits);
      AIcs^.Tns.Order[W, Filt]  := GetBits(FBits, OrderBits);
      if AIcs^.Tns.Order[W, Filt] <> 0 then
      begin
        AIcs^.Tns.Direction[W, Filt]    := Get1Bit(FBits);
        AIcs^.Tns.CoefCompress[W, Filt] := Get1Bit(FBits);
        CoefBits := StartCoefBits - AIcs^.Tns.CoefCompress[W, Filt];
        for I := 0 to AIcs^.Tns.Order[W, Filt] - 1 do
          AIcs^.Tns.Coef[W, Filt, I] := GetBits(FBits, CoefBits);
      end;
    end;
  end;
end;

function TAacDecoder.SpectralData(AIcs: PAacIcs; AQuant: PAacQuant): boolean;
var
  G, I, K, P, Groups, Cb, Incr, KEnd: integer;
begin
  Result := False;
  Groups := 0;
  for G := 0 to AIcs^.NumWindowGroups - 1 do
  begin
    P := Groups * N_SHORT;
    for I := 0 to AIcs^.NumSec[G] - 1 do
    begin
      Cb := AIcs^.SectCb[G, I];
      if Cb >= FIRST_PAIR_HCB then Incr := 2 else Incr := 4;
      K    := AIcs^.SectSfbOffset[G, AIcs^.SectStart[G, I]];
      KEnd := AIcs^.SectSfbOffset[G, AIcs^.SectEnd[G, I]];
      case Cb of
        ZERO_HCB, NOISE_HCB, INTENSITY_HCB, INTENSITY_HCB2:
          Inc(P, KEnd - K);
      else
        while K < KEnd do
        begin
          if (P < 0) or (P + Incr > AAC_FRAME_LEN) or FBits.Error then
            Exit;
          if not HuffmanSpectralData(Cb, FBits, @AQuant^[P]) then
            Exit;
          Inc(P, Incr);
          Inc(K, Incr);
        end;
      end;
    end;
    Inc(Groups, AIcs^.WindowGroupLength[G]);
  end;
  Result := not FBits.Error;
end;

function TAacDecoder.IndividualChannelStream(AIcs: PAacIcs; ACommonWindow: boolean;
  AQuant: PAacQuant): boolean;
var
  I, K: integer;
begin
  Result := False;
  AIcs^.GlobalGain := GetBits(FBits, 8);
  if not ACommonWindow then
    if not IcsInfo(AIcs) then
      Exit;
  if not SectionData(AIcs) then
    Exit;
  if not ScaleFactorData(AIcs) then
    Exit;

  AIcs^.PulsePresent := Get1Bit(FBits) <> 0;
  if AIcs^.PulsePresent then
    if not PulseData(AIcs) then
      Exit;
  AIcs^.TnsPresent := Get1Bit(FBits) <> 0;
  if AIcs^.TnsPresent then
    TnsData(AIcs);
  // gain control: not part of AAC-LC
  if Get1Bit(FBits) <> 0 then
    Exit;
  if FBits.Error then
    Exit;

  if not SpectralData(AIcs, AQuant) then
    Exit;

  if AIcs^.PulsePresent then
  begin
    // pulses are only allowed in long windows
    if AIcs^.WindowSequence = EIGHT_SHORT_SEQUENCE then
      Exit;
    K := Min(AIcs^.SwbOffset[AIcs^.PulseStartSfb], AIcs^.SwbOffsetMax);
    for I := 0 to AIcs^.NumberPulse do
    begin
      Inc(K, AIcs^.PulseOffset[I]);
      if K >= AAC_FRAME_LEN then
        Exit;
      if AQuant^[K] > 0 then
        Inc(AQuant^[K], AIcs^.PulseAmp[I])
      else
        Dec(AQuant^[K], AIcs^.PulseAmp[I]);
    end;
  end;
  Result := True;
end;

{ --- TAacDecoder: from the numbers of a frame to its lines ----------------------- }

function IsIntensity(AIcs: PAacIcs; G, Sfb: integer): integer; inline;
begin
  case AIcs^.SfbCb[G, Sfb] of
    INTENSITY_HCB:  Result := 1;
    INTENSITY_HCB2: Result := -1;
  else
    Result := 0;
  end;
end;

function IsNoise(AIcs: PAacIcs; G, Sfb: integer): boolean; inline;
begin
  Result := AIcs^.SfbCb[G, Sfb] = NOISE_HCB;
end;

// The quantized numbers, which stand band by band with the windows of a
// group one behind the other, to lines window by window, each with the
// scale of its band
function TAacDecoder.QuantToSpec(AIcs: PAacIcs; AQuant: PAacQuant; ASpec: PAacSpec): boolean;
var
  G, Sfb, Win, Bin, Width, K, GIndex, J, GIncrease, WinInc, Wa, Q, Sf: integer;
  Scf, V: double;
begin
  Result := True;
  FillChar(ASpec^, SizeOf(TAacSpec), 0);
  K      := 0;
  GIndex := 0;
  for G := 0 to AIcs^.NumWindowGroups - 1 do
  begin
    J         := 0;
    GIncrease := 0;
    WinInc    := AIcs^.SwbOffset[AIcs^.NumSwb];
    for Sfb := 0 to AIcs^.NumSwb - 1 do
    begin
      Width := AIcs^.SwbOffset[Sfb + 1] - AIcs^.SwbOffset[Sfb];
      Wa    := GIndex + J;
      if Sfb < AIcs^.MaxSfb then
        Sf := AIcs^.ScaleFactors[G, Sfb]
      else
        Sf := 0;
      if (Sfb < AIcs^.MaxSfb) and ((IsIntensity(AIcs, G, Sfb) <> 0) or IsNoise(AIcs, G, Sfb)) then
        Scf := 0.0
      else
        Scf := Pow2Sf[EnsureRange(Sf, 0, 255)];
      for Win := 0 to AIcs^.WindowGroupLength[G] - 1 do
      begin
        for Bin := 0 to Width - 1 do
        begin
          if (K >= AAC_FRAME_LEN) or (Wa + Bin >= AAC_FRAME_LEN) then
            Exit(False);
          Q := AQuant^[K];
          if Q <> 0 then
          begin
            if Abs(Q) >= IQ_TABLE_SIZE then
              Exit(False);
            V := IqTable[Abs(Q)] * Scf;
            if Q < 0 then
              V := -V;
            ASpec^[Wa + Bin] := V;
          end;
          Inc(K);
        end;
        Inc(GIncrease, Width);
        Inc(Wa, WinInc);
      end;
      Inc(J, Width);
    end;
    Inc(GIndex, GIncrease);
  end;
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function NeRng(var R1, R2: cardinal): cardinal;
var
  T1, T2, T3, T4: cardinal;
begin
  T3 := R1;
  T1 := R1;
  T4 := R2;
  T2 := R2;
  T1 := T1 and $F5;
  T2 := T2 shr 25;
  T1 := Parity[T1];
  T2 := T2 and $63;
  T1 := cardinal(T1 shl 31);
  T2 := Parity[T2];
  R1 := (T3 shr 1) or T1;
  R2 := cardinal(T4 + T4) or T2;
  Result := R1 xor R2;
end;
{$pop}

// ASize random lines whose energy is that of the band's scale
procedure TAacDecoder.GenRandVector(ASpec: PAacSpec; AFirst, AScaleFactor, ASize: integer; var R1, R2: cardinal);
var
  I: integer;
  Energy, Tmp, Scale: double;
begin
  AScaleFactor := EnsureRange(AScaleFactor, -120, 120);
  Energy := 0.0;
  for I := 0 to ASize - 1 do
  begin
    Tmp := integer(NeRng(R1, R2));
    ASpec^[AFirst + I] := Tmp;
    Energy := Energy + Tmp * Tmp;
  end;
  if Energy > 0 then
  begin
    Scale := 1.0 / Sqrt(Energy) * Power(2.0, 0.25 * AScaleFactor);
    for I := 0 to ASize - 1 do
      ASpec^[AFirst + I] := ASpec^[AFirst + I] * Scale;
  end;
end;

procedure TAacDecoder.PnsDecode(ALeft, ARight: PAacIcs; ASpecL, ASpecR: PAacSpec);
var
  G, B, Sfb, Group, Base, First, Last: integer;
  R1Dep, R2Dep: cardinal;
begin
  Group := 0;
  for G := 0 to ALeft^.NumWindowGroups - 1 do
    for B := 0 to ALeft^.WindowGroupLength[G] - 1 do
    begin
      Base := Group * N_SHORT;
      for Sfb := 0 to ALeft^.MaxSfb - 1 do
      begin
        R1Dep := 0;
        R2Dep := 0;
        if IsNoise(ALeft, G, Sfb) then
        begin
          First := Min(Base + ALeft^.SwbOffset[Sfb], AAC_FRAME_LEN);
          Last  := Min(Base + ALeft^.SwbOffset[Sfb + 1], AAC_FRAME_LEN);
          R1Dep := FRng1;
          R2Dep := FRng2;
          GenRandVector(ASpecL, First, ALeft^.ScaleFactors[G, Sfb], Last - First, FRng1, FRng2);
        end;
        // the same noise in both channels where the pair says so
        if (ARight <> nil) and (Sfb < ARight^.MaxSfb) and IsNoise(ARight, G, Sfb) then
        begin
          First := Min(Base + ARight^.SwbOffset[Sfb], AAC_FRAME_LEN);
          Last  := Min(Base + ARight^.SwbOffset[Sfb + 1], AAC_FRAME_LEN);
          if IsNoise(ALeft, G, Sfb) and
             (((ALeft^.MsMaskPresent = 1) and (ALeft^.MsUsed[G, Sfb] <> 0)) or (ALeft^.MsMaskPresent = 2)) then
            GenRandVector(ASpecR, First, ARight^.ScaleFactors[G, Sfb], Last - First, R1Dep, R2Dep)
          else
            GenRandVector(ASpecR, First, ARight^.ScaleFactors[G, Sfb], Last - First, FRng1, FRng2);
        end;
      end;
      Inc(Group);
    end;
end;

procedure TAacDecoder.MsDecode(ALeft, ARight: PAacIcs; ASpecL, ASpecR: PAacSpec);
var
  G, B, Sfb, Group, I, K: integer;
  Tmp: double;
begin
  if ALeft^.MsMaskPresent < 1 then
    Exit;
  Group := 0;
  for G := 0 to ALeft^.NumWindowGroups - 1 do
    for B := 0 to ALeft^.WindowGroupLength[G] - 1 do
    begin
      for Sfb := 0 to ALeft^.MaxSfb - 1 do
        if ((ALeft^.MsUsed[G, Sfb] <> 0) or (ALeft^.MsMaskPresent = 2)) and
           (IsIntensity(ARight, G, Sfb) = 0) and (not IsNoise(ALeft, G, Sfb)) then
          for I := ALeft^.SwbOffset[Sfb] to Min(ALeft^.SwbOffset[Sfb + 1], ALeft^.SwbOffsetMax) - 1 do
          begin
            K := Group * N_SHORT + I;
            Tmp := ASpecL^[K] - ASpecR^[K];
            ASpecL^[K] := ASpecL^[K] + ASpecR^[K];
            ASpecR^[K] := Tmp;
          end;
      Inc(Group);
    end;
end;

procedure TAacDecoder.IsDecode(ALeft, ARight: PAacIcs; ASpecL, ASpecR: PAacSpec);
var
  G, B, Sfb, Group, I, K, Sf, Invert: integer;
  Scale: double;
begin
  Group := 0;
  for G := 0 to ARight^.NumWindowGroups - 1 do
    for B := 0 to ARight^.WindowGroupLength[G] - 1 do
    begin
      for Sfb := 0 to ARight^.MaxSfb - 1 do
        if IsIntensity(ARight, G, Sfb) <> 0 then
        begin
          Sf := EnsureRange(ARight^.ScaleFactors[G, Sfb], -120, 120);
          Scale := Power(0.5, 0.25 * Sf);
          if ALeft^.MsMaskPresent = 1 then
            Invert := 1 - 2 * ALeft^.MsUsed[G, Sfb]
          else
            Invert := 1;
          if IsIntensity(ARight, G, Sfb) <> Invert then
            Scale := -Scale;
          for I := ARight^.SwbOffset[Sfb] to Min(ARight^.SwbOffset[Sfb + 1], ALeft^.SwbOffsetMax) - 1 do
          begin
            K := Group * N_SHORT + I;
            ASpecR^[K] := ASpecL^[K] * Scale;
          end;
        end;
      Inc(Group);
    end;
end;

// The filter of the tone-shaping tool from the numbers of the frame
procedure TnsDecodeCoef(AOrder, ACoefResBits, ACoefCompress: integer; ACoef: PByte; A: PDouble);
var
  I, M: integer;
  Tmp2, B: array[0..TNS_MAX_ORDER] of double;
  Tab: PDouble;
begin
  if ACoefCompress <> 0 then
  begin
    if ACoefResBits <> 3 then Tab := @TNS_COEF_1_4[0] else Tab := @TNS_COEF_1_3[0];
  end
  else
  begin
    if ACoefResBits <> 3 then Tab := @TNS_COEF_0_4[0] else Tab := @TNS_COEF_0_3[0];
  end;
  FillChar(Tmp2, SizeOf(Tmp2), 0);
  FillChar(B, SizeOf(B), 0);
  for I := 0 to AOrder - 1 do
    Tmp2[I] := Tab[ACoef[I] and 15];
  A[0] := 1.0;
  for M := 1 to AOrder do
  begin
    A[M] := Tmp2[M - 1];
    for I := 1 to M - 1 do
      B[I] := A[I] + A[M] * A[M - I];
    for I := 1 to M - 1 do
      A[I] := B[I];
  end;
end;

// y(n) = x(n) - lpc[1] y(n-1) - ... - lpc[order] y(n-order), in place
procedure TnsArFilter(ASpec: PAacSpec; AStart, ASize, AInc: integer; ALpc: PDouble; AOrder: integer);
var
  I, J, StateIndex, Pos: integer;
  State: array[0..2 * TNS_MAX_ORDER - 1] of double;
  Y: double;
begin
  FillChar(State, SizeOf(State), 0);
  StateIndex := 0;
  Pos := AStart;
  for I := 0 to ASize - 1 do
  begin
    Y := 0.0;
    for J := 0 to AOrder - 1 do
      Y := Y + State[StateIndex + J] * ALpc[J + 1];
    Y := ASpec^[Pos] - Y;
    Dec(StateIndex);
    if StateIndex < 0 then
      StateIndex := AOrder - 1;
    State[StateIndex]          := Y;
    State[StateIndex + AOrder] := Y;
    ASpec^[Pos] := Y;
    Inc(Pos, AInc);
  end;
end;

procedure TAacDecoder.TnsDecodeFrame(AIcs: PAacIcs; ASpec: PAacSpec);
var
  W, F, TnsOrder, Size, Bottom, Top, First, Last, Incr, MaxTns: integer;
  Lpc: array[0..TNS_MAX_ORDER] of double;
begin
  if not AIcs^.TnsPresent then
    Exit;
  MaxTns := TNS_SFB_MAX[FCfg.SrIndex, Ord(AIcs^.WindowSequence = EIGHT_SHORT_SEQUENCE)];
  for W := 0 to AIcs^.NumWindows - 1 do
  begin
    Bottom := AIcs^.NumSwb;
    for F := 0 to AIcs^.Tns.NFilt[W] - 1 do
    begin
      Top    := Bottom;
      Bottom := Max(Top - AIcs^.Tns.Length[W, F], 0);
      TnsOrder := Min(AIcs^.Tns.Order[W, F], TNS_MAX_ORDER);
      if TnsOrder = 0 then
        Continue;
      TnsDecodeCoef(TnsOrder, AIcs^.Tns.CoefRes[W] + 3, AIcs^.Tns.CoefCompress[W, F],
        @AIcs^.Tns.Coef[W, F, 0], @Lpc[0]);

      First := Min(Bottom, MaxTns);
      First := Min(First, AIcs^.MaxSfb);
      First := Min(AIcs^.SwbOffset[First], AIcs^.SwbOffsetMax);
      Last := Min(Top, MaxTns);
      Last := Min(Last, AIcs^.MaxSfb);
      Last := Min(AIcs^.SwbOffset[Last], AIcs^.SwbOffsetMax);
      Size := Last - First;
      if Size <= 0 then
        Continue;
      if AIcs^.Tns.Direction[W, F] <> 0 then
      begin
        Incr  := -1;
        First := Last - 1;
      end
      else
        Incr := 1;
      TnsArFilter(ASpec, W * N_SHORT + First, Size, Incr, @Lpc[0], TnsOrder);
    end;
  end;
end;

{ --- TAacDecoder: from lines to samples ------------------------------------------- }

procedure TAacDecoder.FilterBank(ACh: integer; AIcs: PAacIcs);
const
  NLONG   = AAC_FRAME_LEN;
  NSHORT  = N_SHORT;
  TRANS   = NSHORT div 2;
  NFLAT   = (NLONG - NSHORT) div 2;
var
  I, W: integer;
  WLong, WLongPrev, WShort, WShortPrev: PDouble;
  T, Ov, FreqIn, TimeOut: PDouble;
begin
  WLong      := @LongWindow[AIcs^.WindowShape and 1, 0];
  WLongPrev  := @LongWindow[FPrevShape[ACh] and 1, 0];
  WShort     := @ShortWindow[AIcs^.WindowShape and 1, 0];
  WShortPrev := @ShortWindow[FPrevShape[ACh] and 1, 0];
  T       := @FTransf[0];
  Ov      := @FOverlap[ACh, 0];
  FreqIn  := @FSpec[ACh, 0];
  TimeOut := @FTime[ACh, 0];

  case AIcs^.WindowSequence of
    ONLY_LONG_SEQUENCE:
      begin
        Imdct(Mdct2048, FreqIn, T, @FWork[0]);
        for I := 0 to NLONG - 1 do
          TimeOut[I] := Ov[I] + T[I] * WLongPrev[I];
        for I := 0 to NLONG - 1 do
          Ov[I] := T[NLONG + I] * WLong[NLONG - 1 - I];
      end;
    LONG_START_SEQUENCE:
      begin
        Imdct(Mdct2048, FreqIn, T, @FWork[0]);
        for I := 0 to NLONG - 1 do
          TimeOut[I] := Ov[I] + T[I] * WLongPrev[I];
        for I := 0 to NFLAT - 1 do
          Ov[I] := T[NLONG + I];
        for I := 0 to NSHORT - 1 do
          Ov[NFLAT + I] := T[NLONG + NFLAT + I] * WShort[NSHORT - I - 1];
        for I := 0 to NFLAT - 1 do
          Ov[NFLAT + NSHORT + I] := 0.0;
      end;
    EIGHT_SHORT_SEQUENCE:
      begin
        for W := 0 to 7 do
          Imdct(Mdct256, FreqIn + W * NSHORT, T + 2 * NSHORT * W, @FWork[0]);
        for I := 0 to NFLAT - 1 do
          TimeOut[I] := Ov[I];
        for I := 0 to NSHORT - 1 do
        begin
          TimeOut[NFLAT + I] := Ov[NFLAT + I] + T[I] * WShortPrev[I];
          TimeOut[NFLAT + 1 * NSHORT + I] := Ov[NFLAT + NSHORT * 1 + I] +
            T[NSHORT * 1 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 2 + I] * WShort[I];
          TimeOut[NFLAT + 2 * NSHORT + I] := Ov[NFLAT + NSHORT * 2 + I] +
            T[NSHORT * 3 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 4 + I] * WShort[I];
          TimeOut[NFLAT + 3 * NSHORT + I] := Ov[NFLAT + NSHORT * 3 + I] +
            T[NSHORT * 5 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 6 + I] * WShort[I];
          if I < TRANS then
            TimeOut[NFLAT + 4 * NSHORT + I] := Ov[NFLAT + NSHORT * 4 + I] +
              T[NSHORT * 7 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 8 + I] * WShort[I];
        end;
        for I := 0 to NSHORT - 1 do
        begin
          if I >= TRANS then
            Ov[NFLAT + 4 * NSHORT + I - NLONG] :=
              T[NSHORT * 7 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 8 + I] * WShort[I];
          Ov[NFLAT + 5 * NSHORT + I - NLONG] :=
            T[NSHORT * 9 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 10 + I] * WShort[I];
          Ov[NFLAT + 6 * NSHORT + I - NLONG] :=
            T[NSHORT * 11 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 12 + I] * WShort[I];
          Ov[NFLAT + 7 * NSHORT + I - NLONG] :=
            T[NSHORT * 13 + I] * WShort[NSHORT - 1 - I] + T[NSHORT * 14 + I] * WShort[I];
          Ov[NFLAT + 8 * NSHORT + I - NLONG] := T[NSHORT * 15 + I] * WShort[NSHORT - 1 - I];
        end;
        for I := 0 to NFLAT - 1 do
          Ov[NFLAT + NSHORT + I] := 0.0;
      end;
  else
    begin   // LONG_STOP_SEQUENCE
      Imdct(Mdct2048, FreqIn, T, @FWork[0]);
      for I := 0 to NFLAT - 1 do
        TimeOut[I] := Ov[I];
      for I := 0 to NSHORT - 1 do
        TimeOut[NFLAT + I] := Ov[NFLAT + I] + T[NFLAT + I] * WShortPrev[I];
      for I := 0 to NFLAT - 1 do
        TimeOut[NFLAT + NSHORT + I] := Ov[NFLAT + NSHORT + I] + T[NFLAT + NSHORT + I];
      for I := 0 to NLONG - 1 do
        Ov[I] := T[NLONG + I] * WLong[NLONG - 1 - I];
    end;
  end;
  FPrevShape[ACh] := AIcs^.WindowShape and 1;
end;

{ --- TAacDecoder: the elements of a frame ------------------------------------------ }

function TAacDecoder.SingleChannelElement: boolean;
var
  Ch: integer;
  Ics: PAacIcs;
begin
  Result := False;
  if FChannels + 1 > AAC_MAX_CHANNELS then
    Exit;
  Ch  := FChannels;
  Ics := @FIcs[Ch];
  GetBits(FBits, 4);   // the tag of the element
  FillChar(FQuant[Ch], SizeOf(FQuant[Ch]), 0);
  Ics^.MsMaskPresent := 0;
  if not IndividualChannelStream(Ics, False, @FQuant[Ch]) then
    Exit;

  if not QuantToSpec(Ics, @FQuant[Ch], @FSpec[Ch]) then
    Exit;
  PnsDecode(Ics, nil, @FSpec[Ch], nil);
  TnsDecodeFrame(Ics, @FSpec[Ch]);
  FilterBank(Ch, Ics);
  Inc(FChannels);
  Result := True;
end;

function TAacDecoder.ChannelPairElement: boolean;
var
  Ch, G, Sfb: integer;
  Ics1, Ics2: PAacIcs;
  Common: boolean;
begin
  Result := False;
  if FChannels + 2 > AAC_MAX_CHANNELS then
    Exit;
  Ch   := FChannels;
  Ics1 := @FIcs[Ch];
  Ics2 := @FIcs[Ch + 1];
  GetBits(FBits, 4);   // the tag of the element
  FillChar(FQuant[Ch], SizeOf(FQuant[Ch]), 0);
  FillChar(FQuant[Ch + 1], SizeOf(FQuant[Ch + 1]), 0);

  Common := Get1Bit(FBits) <> 0;
  if Common then
  begin
    if not IcsInfo(Ics1) then
      Exit;
    Ics1^.MsMaskPresent := GetBits(FBits, 2);
    if Ics1^.MsMaskPresent = 3 then
      Exit;
    FillChar(Ics1^.MsUsed, SizeOf(Ics1^.MsUsed), 0);
    if Ics1^.MsMaskPresent = 1 then
      for G := 0 to Ics1^.NumWindowGroups - 1 do
        for Sfb := 0 to Ics1^.MaxSfb - 1 do
          Ics1^.MsUsed[G, Sfb] := Get1Bit(FBits);
    Ics2^ := Ics1^;
  end
  else
  begin
    Ics1^.MsMaskPresent := 0;
    Ics2^.MsMaskPresent := 0;
  end;

  if not IndividualChannelStream(Ics1, Common, @FQuant[Ch]) then
    Exit;
  if not IndividualChannelStream(Ics2, Common, @FQuant[Ch + 1]) then
    Exit;

  if not QuantToSpec(Ics1, @FQuant[Ch], @FSpec[Ch]) then
    Exit;
  if not QuantToSpec(Ics2, @FQuant[Ch + 1], @FSpec[Ch + 1]) then
    Exit;
  // the stereo tools work on a pair with the same windows only
  if Common then
  begin
    PnsDecode(Ics1, Ics2, @FSpec[Ch], @FSpec[Ch + 1]);
    MsDecode(Ics1, Ics2, @FSpec[Ch], @FSpec[Ch + 1]);
    IsDecode(Ics1, Ics2, @FSpec[Ch], @FSpec[Ch + 1]);
  end
  else
  begin
    PnsDecode(Ics1, nil, @FSpec[Ch], nil);
    PnsDecode(Ics2, nil, @FSpec[Ch + 1], nil);
    // intensity stereo is also allowed without common windows when the two
    // channels happen to have the same ones
    if (Ics1^.WindowSequence = Ics2^.WindowSequence) and (Ics1^.NumWindowGroups = Ics2^.NumWindowGroups) and
       (Ics1^.ScaleFactorGrouping = Ics2^.ScaleFactorGrouping) then
      IsDecode(Ics1, Ics2, @FSpec[Ch], @FSpec[Ch + 1]);
  end;
  TnsDecodeFrame(Ics1, @FSpec[Ch]);
  TnsDecodeFrame(Ics2, @FSpec[Ch + 1]);
  FilterBank(Ch, Ics1);
  FilterBank(Ch + 1, Ics2);
  Inc(FChannels, 2);
  Result := True;
end;

// Filling, or data for a later stage: passed over; the description of the
// high efficiency kinds is noted
function TAacDecoder.FillElement: boolean;
var
  Count, ExtType: integer;
begin
  Count := GetBits(FBits, 4);
  if Count = 15 then
    Inc(Count, integer(GetBits(FBits, 8)) - 1);
  if Count > 0 then
  begin
    ExtType := ShowBits(FBits, 4);
    if (ExtType = EXT_SBR_DATA) or (ExtType = EXT_SBR_DATA_CRC) then
      FHasSbr := True;
    FlushBits(FBits, Count * 8);
  end;
  Result := not FBits.Error;
end;

function TAacDecoder.DataStreamElement: boolean;
var
  Count: integer;
  Align: boolean;
begin
  GetBits(FBits, 4);
  Align := Get1Bit(FBits) <> 0;
  Count := GetBits(FBits, 8);
  if Count = 255 then
    Inc(Count, GetBits(FBits, 8));
  if Align then
    ByteAlign(FBits);
  FlushBits(FBits, Count * 8);
  Result := not FBits.Error;
end;

// The list of the channels of a stream: read past
function TAacDecoder.ProgramConfigElement: boolean;
var
  I, Front, Side, Back, Lfe, Assoc, Cc, N: integer;
begin
  GetBits(FBits, 4);   // tag
  GetBits(FBits, 2);   // kind
  GetBits(FBits, 4);   // sample rate
  Front := GetBits(FBits, 4);
  Side  := GetBits(FBits, 4);
  Back  := GetBits(FBits, 4);
  Lfe   := GetBits(FBits, 2);
  Assoc := GetBits(FBits, 3);
  Cc    := GetBits(FBits, 4);
  if Get1Bit(FBits) <> 0 then GetBits(FBits, 4);
  if Get1Bit(FBits) <> 0 then GetBits(FBits, 4);
  if Get1Bit(FBits) <> 0 then GetBits(FBits, 3);
  for I := 1 to Front + Side + Back do
    GetBits(FBits, 5);
  for I := 1 to Lfe do
    GetBits(FBits, 4);
  for I := 1 to Assoc do
    GetBits(FBits, 4);
  for I := 1 to Cc do
    GetBits(FBits, 5);
  ByteAlign(FBits);
  N := GetBits(FBits, 8);
  FlushBits(FBits, N * 8);
  Result := not FBits.Error;
end;

function TAacDecoder.DecodeFrame(AData: PByte; ASize: integer; AFrameIndex: integer): boolean;
begin
  Result := DecodeOne(AData, ASize, AFrameIndex);
  CheckGuards;
end;

function TAacDecoder.DecodeOne(AData: PByte; ASize: integer; AFrameIndex: integer): boolean;
var
  Id: integer;
  Ok: boolean;
begin
  Result    := False;
  FChannels := 0;
  FHasSbr   := False;
  {$push}{$R-}{$Q-}   // the seeds wrap
  FRng1 := $2BB431EA xor cardinal(cardinal(AFrameIndex) * $9E3779B1);
  FRng2 := $206155B7 xor cardinal(cardinal(AFrameIndex) * $85EBCA6B);
  {$pop}
  if (AData = nil) or (ASize <= 0) then
    Exit;
  BitsInit(FBits, AData, ASize);

  Ok := True;
  while Ok do
  begin
    Id := GetBits(FBits, 3);
    if FBits.Error then
    begin
      Ok := False;
      Break;
    end;
    case Id of
      ID_SCE: Ok := SingleChannelElement;
      ID_CPE: Ok := ChannelPairElement;
      ID_DSE: Ok := DataStreamElement;
      ID_PCE: Ok := ProgramConfigElement;
      ID_FIL: Ok := FillElement;
      ID_END: Break;
    else
      // a low frequency or a coupling channel: more than two channels
      Ok := False;
    end;
  end;

  if (not Ok) or (FChannels = 0) then
  begin
    // the frames behind a lost one must not add to what it left over
    FillChar(FOverlap, SizeOf(FOverlap), 0);
    FillChar(FTime, SizeOf(FTime), 0);
    FChannels := 0;
    Exit;
  end;
  Result := True;
end;

{ --- tables ---------------------------------------------------------------------------- }

function BesselI0(X: double): double;
var
  Sum, Term, K: double;
begin
  Sum  := 1.0;
  Term := 1.0;
  K    := 1.0;
  repeat
    Term := Term * (X / (2.0 * K)) * (X / (2.0 * K));
    Sum  := Sum + Term;
    K    := K + 1.0;
  until Term < Sum * 1e-18;
  Result := Sum;
end;

// The rising half of a Kaiser-Bessel derived window of 2 AN samples
procedure MakeKbd(AWin: PDouble; AN: integer; AAlpha: double);
var
  I: integer;
  Total, Acc, X: double;
  Kernel: array of double;
begin
  Kernel := nil;
  SetLength(Kernel, AN + 1);
  Total := 0.0;
  for I := 0 to AN do
  begin
    X := 2.0 * I / AN - 1.0;
    Kernel[I] := BesselI0(Pi * AAlpha * Sqrt(Max(0.0, 1.0 - X * X)));
    Total := Total + Kernel[I];
  end;
  Acc := 0.0;
  for I := 0 to AN - 1 do
  begin
    Acc := Acc + Kernel[I];
    AWin[I] := Sqrt(Acc / Total);
  end;
end;

procedure InitTables;
var
  I, B, P: integer;
begin
  for I := 0 to IQ_TABLE_SIZE - 1 do
    IqTable[I] := Power(I, 4.0 / 3.0);
  IqTable[0] := 0.0;
  for I := 0 to 255 do
    Pow2Sf[I] := Power(2.0, 0.25 * (I - 100));
  for I := 0 to 255 do
  begin
    P := 0;
    for B := 0 to 7 do
      if (I and (1 shl B)) <> 0 then
        P := P xor 1;
    Parity[I] := P;
  end;
  for I := 0 to AAC_FRAME_LEN - 1 do
    LongWindow[0, I] := Sin(Pi / (2.0 * AAC_FRAME_LEN) * (I + 0.5));
  for I := 0 to N_SHORT - 1 do
    ShortWindow[0, I] := Sin(Pi / (2.0 * N_SHORT) * (I + 0.5));
  MakeKbd(@LongWindow[1, 0], AAC_FRAME_LEN, 4.0);
  MakeKbd(@ShortWindow[1, 0], N_SHORT, 6.0);
  InitMdct(Mdct2048, 2 * AAC_FRAME_LEN);
  InitMdct(Mdct256, 2 * N_SHORT);
end;

initialization
  InitTables;

end.
