unit ALDecMp3;

{$mode ObjFPC}{$H+}
{$POINTERMATH ON}

{ ==============================================================================
  AulumicNS - ALDecMp3
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The decoder of MPEG audio Layer III (MP3): MPEG-1, MPEG-2 and MPEG-2.5,
  mono and stereo, every bit rate including free format. It takes one frame
  and gives its samples; finding the frames in a file is the reader's job
  (ALReaderMP3), with the header functions of this unit.

  The decoder follows minimp3 by lieff (https://github.com/lieff/minimp3),
  which its authors dedicated to the public domain (CC0 1.0). It works in
  double precision and hands out the samples unrounded, in the scale of
  16-bit samples (full scale = 32768), so the caller chooses the bit depth.

  Range and overflow checks are off only around the routines that work with
  wrapping 32-bit arithmetic (the bit reader, the side information, the
  scale factors and the Huffman decoder); everywhere else a build with
  checks reports a wrong index. The buffers are walked by pointer, which no
  compiler check covers: there the limits below hold.

  A damaged frame cannot make the decoder read or write outside its own
  buffers: the number of values per granule is limited by the side
  information, the tables are closed, and the bit buffer has room behind
  its end for the bytes a damaged frame may ask for.
==============================================================================}

interface

uses
  SysUtils, AuAudioTypes;

const
  MP3_HDR_SIZE          = 4;
  MP3_MAX_FRAME_SAMPLES = 1152;   // per channel
  MP3_MAX_FREE_FORMAT   = 2304;   // the largest free format frame accepted
  MP3_MAX_FRAME_BYTES   = MP3_MAX_FREE_FORMAT + 1;
  MP3_DECODER_DELAY     = 529;    // samples the decoder itself adds at the start

type
  // What the first frame of a file says about the whole of it, when it is a
  // header frame of an encoder and no sound
  TMp3VbrTag = record
    Found: boolean;       // the frame is a header frame: it holds no sound
    HasDelay: boolean;    // Delay and Padding are known
    Delay: integer;       // samples the encoder added at the start
    Padding: integer;     // samples the encoder added at the end
    Frames: cardinal;     // the number of sound frames it names (0 = not named)
  end;

  TMp3GrInfo = record
    SfbTab: PByte;
    Part23Length, BigValues, ScalefacCompress: word;
    GlobalGain, BlockType, MixedBlockFlag, NLongSfb, NShortSfb: byte;
    TableSelect, RegionCount, SubblockGain: array[0..2] of byte;
    Preflag, ScalefacScale, Count1Table, Scfsi: byte;
  end;
  PMp3GrInfo = ^TMp3GrInfo;

  TMp3Bits = record
    Buf: PByte;
    Pos, Limit: integer;   // in bits
  end;

  TMp3Decoder = class
  private
    // what lasts from frame to frame
    // (the FGuard fields between the buffers hold AU_GUARD: see CheckGuards)
    FOverlap: array[0..1, 0..9 * 32 - 1] of double;
    FGuard0: QWord;
    FQmf: array[0..15 * 2 * 32 - 1] of double;
    FGuard1: QWord;
    FReserv: integer;
    FReservBuf: array[0..510] of byte;
    FGuard2: QWord;
    FHeader: array[0..3] of byte;
    // the work space of one frame
    FBs: TMp3Bits;
    FMainData: array[0..511 + MP3_MAX_FRAME_BYTES + 4096] of byte;
    FGuard3: QWord;
    FGr: array[0..3] of TMp3GrInfo;
    FGrBuf: array[0..1, 0..575] of double;
    FGuard4: QWord;
    FScf: array[0..47] of double;
    FGuard5: QWord;
    FSyn: array[0..(18 + 15) * 64 - 1] of double;
    FGuard6: QWord;
    FIstPos: array[0..1, 0..47] of byte;
    FGuard7: QWord;
    procedure CheckGuards;
    function DecodeOne(AFrame: PByte; ASize: integer; APcm: PDouble): integer;
    function RestoreReservoir(const AFrame: TMp3Bits; AMainDataBegin: integer): boolean;
    procedure SaveReservoir;
    procedure DecodeGranule(AGr: PMp3GrInfo; ANch: integer);
  public
    constructor Create;
    // Forgets everything of the frames before (after a seek)
    procedure Reset;
    // One frame of ASize bytes (header included) into APcm: the samples of
    // its channels interleaved, full scale = 32768. Returns the samples per
    // channel, or 0 when the frame cannot be decoded (the caller plays
    // silence for it); the frame still counts for the frames that follow.
    function DecodeFrame(AFrame: PByte; ASize: integer; APcm: PDouble): integer;
  end;

// The 4 bytes of a frame header
function Mp3HdrValid(H: PByte): boolean;
// Same kind of stream: version, layer, sample rate and free format
function Mp3HdrCompare(H1, H2: PByte): boolean;
function Mp3HdrLayer(H: PByte): integer;          // 1, 2 or 3
function Mp3HdrChannels(H: PByte): integer;
function Mp3HdrSampleRate(H: PByte): integer;
function Mp3HdrBitrateKbps(H: PByte): integer;    // 0 = free format
function Mp3HdrFrameSamples(H: PByte): integer;   // per channel
// The length of the frame in bytes without its padding byte; AFreeFormat for
// a free format frame, which does not say its length
function Mp3HdrFrameBytes(H: PByte; AFreeFormat: integer): integer;
function Mp3HdrPadding(H: PByte): integer;

// The first frame in ABytes bytes at AData: its offset, and its length with
// padding in AFrameBytes (0 and ABytes when there is none). A header counts
// only when the headers of the frames behind it agree with it. AFreeFormat
// is the frame length of a free format stream once it is known.
function Mp3FindFrame(AData: PByte; ABytes: integer; var AFreeFormat: integer;
  out AFrameBytes: integer): integer;

// Whether the Layer III frame at AFrame is the header frame of an encoder
// ('Xing', 'Info' or 'VBRI'), and what it says
function Mp3ReadVbrTag(AFrame: PByte; ASize: integer): TMp3VbrTag;

implementation

uses
  Math;

{$I ALDecMp3Tables.inc}

const
  MAX_BITRESERVOIR_BYTES = 511;
  SHORT_BLOCK_TYPE       = 2;
  STOP_BLOCK_TYPE        = 3;
  MODE_JOINT_STEREO      = 1;
  MAX_FRAME_SYNC_MATCHES = 10;
  // scale factors: the dequantizer works one bit below the samples
  MAX_SCF  = 255 - 4 - 210;
  MAX_SCFI = (MAX_SCF + 3) and (not 3);

var
  // x^(4/3): [0..15] = -(x^(4/3)) for x = 0..15, [16 + x] for x = 0..128
  Pow43Tab: array[0..144] of double;
  // 2^-30 * 2^(-k/4)
  ExpFrac: array[0..3] of double;

{ --- header ----------------------------------------------------------------- }

function HdrIsMono(H: PByte): boolean; inline;
begin
  Result := (H[3] and $C0) = $C0;
end;

function HdrIsMsStereo(H: PByte): boolean; inline;
begin
  Result := (H[3] and $E0) = $60;
end;

// Intensity stereo is only a meaning of its bit in joint stereo
function HdrIsIntensityStereo(H: PByte): boolean; inline;
begin
  Result := (H[3] and $D0) = $50;
end;

function HdrIsFreeFormat(H: PByte): boolean; inline;
begin
  Result := (H[2] and $F0) = 0;
end;

function HdrIsCrc(H: PByte): boolean; inline;
begin
  Result := (H[1] and 1) = 0;
end;

function HdrTestMpeg1(H: PByte): boolean; inline;
begin
  Result := (H[1] and 8) <> 0;
end;

function HdrTestNotMpeg25(H: PByte): boolean; inline;
begin
  Result := (H[1] and $10) <> 0;
end;

function HdrTestMsStereo(H: PByte): boolean; inline;
begin
  Result := (H[3] and $20) <> 0;
end;

function HdrGetLayer(H: PByte): integer; inline;
begin
  Result := (H[1] shr 1) and 3;
end;

function HdrGetBitrate(H: PByte): integer; inline;
begin
  Result := H[2] shr 4;
end;

function HdrGetSampleRate(H: PByte): integer; inline;
begin
  Result := (H[2] shr 2) and 3;
end;

// 0..2 MPEG-2.5, 3..5 MPEG-2, 6..8 MPEG-1
function HdrGetMySampleRate(H: PByte): integer; inline;
begin
  Result := HdrGetSampleRate(H) + (((H[1] shr 3) and 1) + ((H[1] shr 4) and 1)) * 3;
end;

function HdrIsFrame576(H: PByte): boolean; inline;
begin
  Result := (H[1] and 14) = 2;
end;

function HdrIsLayer1(H: PByte): boolean; inline;
begin
  Result := (H[1] and 6) = 6;
end;

function Mp3HdrValid(H: PByte): boolean;
begin
  Result := (H[0] = $FF) and
            (((H[1] and $F0) = $F0) or ((H[1] and $FE) = $E2)) and
            (HdrGetLayer(H) <> 0) and
            (HdrGetBitrate(H) <> 15) and
            (HdrGetSampleRate(H) <> 3);
end;

function Mp3HdrCompare(H1, H2: PByte): boolean;
begin
  Result := Mp3HdrValid(H2) and
            (((H1[1] xor H2[1]) and $FE) = 0) and
            (((H1[2] xor H2[2]) and $0C) = 0) and
            (HdrIsFreeFormat(H1) = HdrIsFreeFormat(H2));
end;

function Mp3HdrLayer(H: PByte): integer;
begin
  Result := 4 - HdrGetLayer(H);
end;

function Mp3HdrChannels(H: PByte): integer;
begin
  if HdrIsMono(H) then
    Result := 1
  else
    Result := 2;
end;

function Mp3HdrBitrateKbps(H: PByte): integer;
const
  HALFRATE: array[0..1, 0..2, 0..14] of byte = (
    ((0,4,8,12,16,20,24,28,32,40,48,56,64,72,80),
     (0,4,8,12,16,20,24,28,32,40,48,56,64,72,80),
     (0,16,24,28,32,40,48,56,64,72,80,88,96,112,128)),
    ((0,16,20,24,28,32,40,48,56,64,80,96,112,128,160),
     (0,16,24,28,32,40,48,56,64,80,96,112,128,160,192),
     (0,16,32,48,64,80,96,112,128,144,160,176,192,208,224)));
begin
  Result := 2 * HALFRATE[Ord(HdrTestMpeg1(H)), HdrGetLayer(H) - 1, HdrGetBitrate(H)];
end;

function Mp3HdrSampleRate(H: PByte): integer;
const
  HZ: array[0..2] of integer = (44100, 48000, 32000);
begin
  Result := HZ[HdrGetSampleRate(H)];
  if not HdrTestMpeg1(H) then
    Result := Result shr 1;
  if not HdrTestNotMpeg25(H) then
    Result := Result shr 1;
end;

function Mp3HdrFrameSamples(H: PByte): integer;
begin
  if HdrIsLayer1(H) then
    Result := 384
  else if HdrIsFrame576(H) then
    Result := 576
  else
    Result := 1152;
end;

function Mp3HdrFrameBytes(H: PByte; AFreeFormat: integer): integer;
begin
  Result := Mp3HdrFrameSamples(H) * Mp3HdrBitrateKbps(H) * 125 div Mp3HdrSampleRate(H);
  if HdrIsLayer1(H) then
    Result := Result and (not 3);
  if Result = 0 then
    Result := AFreeFormat;
end;

function Mp3HdrPadding(H: PByte): integer;
begin
  if (H[2] and 2) = 0 then
    Result := 0
  else if HdrIsLayer1(H) then
    Result := 4
  else
    Result := 1;
end;

function HdrIsNullOrTag(H: PByte; ABytesLeft: integer): boolean;
begin
  Result := ((H[0] = 0) and (H[1] = 0) and (H[2] = 0) and (H[3] = 0)) or
            ((ABytesLeft = 128) and (H[0] = Ord('T')) and (H[1] = Ord('A')) and (H[2] = Ord('G')));
end;

// The headers of the frames behind H agree with it
function MatchFrame(H: PByte; ABytes, AFrameBytes: integer): boolean;
var
  I, NMatch: integer;
begin
  I      := 0;
  NMatch := 0;
  while NMatch < MAX_FRAME_SYNC_MATCHES do
  begin
    Inc(I, Mp3HdrFrameBytes(H + I, AFrameBytes) + Mp3HdrPadding(H + I));
    if I + MP3_HDR_SIZE > ABytes then
      Exit(NMatch > 0);
    if HdrIsNullOrTag(H + I, ABytes - I) then
      Exit(NMatch > 0);
    if not Mp3HdrCompare(H, H + I) then
      Exit(False);
    Inc(NMatch);
  end;
  Result := True;
end;

function Mp3FindFrame(AData: PByte; ABytes: integer; var AFreeFormat: integer;
  out AFrameBytes: integer): integer;
var
  I, K, FrameBytes, FrameAndPadding, Fb, NextFb: integer;
  P: PByte;
begin
  AFrameBytes := 0;
  P := AData;
  I := 0;
  while I < ABytes - MP3_HDR_SIZE do
  begin
    if Mp3HdrValid(P) then
    begin
      FrameBytes      := Mp3HdrFrameBytes(P, AFreeFormat);
      FrameAndPadding := FrameBytes + Mp3HdrPadding(P);

      // free format: the length is the distance to the next two headers
      K := MP3_HDR_SIZE;
      while (FrameBytes = 0) and (K < MP3_MAX_FREE_FORMAT) and
            (I + 2 * K < ABytes - MP3_HDR_SIZE) do
      begin
        if Mp3HdrCompare(P, P + K) then
        begin
          Fb     := K - Mp3HdrPadding(P);
          NextFb := Fb + Mp3HdrPadding(P + K);
          if (I + K + NextFb + MP3_HDR_SIZE <= ABytes) and Mp3HdrCompare(P, P + K + NextFb) then
          begin
            FrameAndPadding := K;
            FrameBytes      := Fb;
            AFreeFormat     := Fb;
          end;
        end;
        Inc(K);
      end;

      if ((FrameBytes <> 0) and (I + FrameAndPadding <= ABytes) and
          MatchFrame(P, ABytes - I, FrameBytes)) or
         ((I = 0) and (FrameAndPadding = ABytes)) then
      begin
        AFrameBytes := FrameAndPadding;
        Exit(I);
      end;
      AFreeFormat := 0;
    end;
    Inc(I);
    Inc(P);
  end;
  Result := ABytes;
end;

{ --- bits -------------------------------------------------------------------- }

procedure BsInit(out ABs: TMp3Bits; AData: PByte; ABytes: integer); inline;
begin
  ABs.Buf   := AData;
  ABs.Pos   := 0;
  ABs.Limit := ABytes * 8;
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function GetBits(var ABs: TMp3Bits; N: integer): cardinal;
var
  Next, Cache, S: cardinal;
  Sh: integer;
  P: PByte;
begin
  Cache := 0;
  S  := ABs.Pos and 7;
  Sh := N + integer(S);
  P  := ABs.Buf + (ABs.Pos shr 3);
  Inc(ABs.Pos, N);
  if ABs.Pos > ABs.Limit then
    Exit(0);
  Next := P^ and (255 shr S);
  Inc(P);
  Dec(Sh, 8);
  while Sh > 0 do
  begin
    Cache := Cache or cardinal(Next shl Sh);
    Next  := P^;
    Inc(P);
    Dec(Sh, 8);
  end;
  Result := Cache or (Next shr (-Sh));
end;
{$pop}

{ --- Layer III: side information and scale factors --------------------------- }

// Returns where the main data begins (bytes back into the frames before),
// or -1 when the side information cannot be right
{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
function L3ReadSideInfo(var ABs: TMp3Bits; AGr: PMp3GrInfo; H: PByte): integer;
var
  Tables, Scfsi: cardinal;
  MainDataBegin, Part23Sum, GrCount, GrTotal, SrIdx: integer;
  Mpeg1, Mono: boolean;
begin
  Scfsi     := 0;
  Part23Sum := 0;
  Mpeg1 := HdrTestMpeg1(H);
  Mono  := HdrIsMono(H);
  if Mono then GrCount := 1 else GrCount := 2;
  SrIdx := HdrGetMySampleRate(H);
  if SrIdx <> 0 then
    Dec(SrIdx);

  if Mpeg1 then
  begin
    GrCount := GrCount * 2;
    MainDataBegin := GetBits(ABs, 9);
    Scfsi := GetBits(ABs, 7 + GrCount);
  end
  else
    MainDataBegin := GetBits(ABs, 8 + GrCount) shr GrCount;
  GrTotal := GrCount;

  repeat
    if Mono then
      Scfsi := cardinal(Scfsi shl 4);
    AGr^.Part23Length := GetBits(ABs, 12);
    Inc(Part23Sum, AGr^.Part23Length);
    AGr^.BigValues := GetBits(ABs, 9);
    if AGr^.BigValues > 288 then
      Exit(-1);
    AGr^.GlobalGain := GetBits(ABs, 8);
    if Mpeg1 then
      AGr^.ScalefacCompress := GetBits(ABs, 4)
    else
      AGr^.ScalefacCompress := GetBits(ABs, 9);
    AGr^.SfbTab    := @MP3_SCF_LONG[SrIdx, 0];
    AGr^.NLongSfb  := 22;
    AGr^.NShortSfb := 0;
    if GetBits(ABs, 1) <> 0 then
    begin
      AGr^.BlockType := GetBits(ABs, 2);
      if AGr^.BlockType = 0 then
        Exit(-1);
      AGr^.MixedBlockFlag := GetBits(ABs, 1);
      AGr^.RegionCount[0] := 7;
      AGr^.RegionCount[1] := 255;
      AGr^.RegionCount[2] := 255;
      if AGr^.BlockType = SHORT_BLOCK_TYPE then
      begin
        Scfsi := Scfsi and $0F0F;
        if AGr^.MixedBlockFlag = 0 then
        begin
          AGr^.RegionCount[0] := 8;
          AGr^.SfbTab    := @MP3_SCF_SHORT[SrIdx, 0];
          AGr^.NLongSfb  := 0;
          AGr^.NShortSfb := 39;
        end
        else
        begin
          AGr^.SfbTab := @MP3_SCF_MIXED[SrIdx, 0];
          if Mpeg1 then AGr^.NLongSfb := 8 else AGr^.NLongSfb := 6;
          AGr^.NShortSfb := 30;
        end;
      end;
      Tables := GetBits(ABs, 10);
      Tables := Tables shl 5;
      AGr^.SubblockGain[0] := GetBits(ABs, 3);
      AGr^.SubblockGain[1] := GetBits(ABs, 3);
      AGr^.SubblockGain[2] := GetBits(ABs, 3);
    end
    else
    begin
      AGr^.BlockType      := 0;
      AGr^.MixedBlockFlag := 0;
      AGr^.SubblockGain[0] := 0;
      AGr^.SubblockGain[1] := 0;
      AGr^.SubblockGain[2] := 0;
      Tables := GetBits(ABs, 15);
      AGr^.RegionCount[0] := GetBits(ABs, 4);
      AGr^.RegionCount[1] := GetBits(ABs, 3);
      AGr^.RegionCount[2] := 255;
    end;
    AGr^.TableSelect[0] := (Tables shr 10) and 31;
    AGr^.TableSelect[1] := (Tables shr 5) and 31;
    AGr^.TableSelect[2] := Tables and 31;
    if Mpeg1 then
      AGr^.Preflag := GetBits(ABs, 1)
    else
      AGr^.Preflag := Ord(AGr^.ScalefacCompress >= 500);
    AGr^.ScalefacScale := GetBits(ABs, 1);
    AGr^.Count1Table   := GetBits(ABs, 1);
    AGr^.Scfsi := (Scfsi shr 12) and 15;
    // the first granule of a frame never takes its scale factors from
    // another one
    if Mpeg1 and (GrCount > GrTotal div 2) then
      AGr^.Scfsi := 0;
    Scfsi := cardinal(Scfsi shl 4);
    Inc(AGr);
    Dec(GrCount);
  until GrCount = 0;

  if Part23Sum + ABs.Pos > ABs.Limit + MainDataBegin * 8 then
    Exit(-1);
  Result := MainDataBegin;
end;
{$pop}

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
procedure L3ReadScalefactors(AScf, AIstPos, AScfSize, AScfCount: PByte;
  var ABs: TMp3Bits; AScfsi: integer);
var
  I, K, Cnt, Bits, MaxScf, S: integer;
begin
  I := 0;
  while (I < 4) and (AScfCount[I] <> 0) do
  begin
    Cnt := AScfCount[I];
    if (AScfsi and 8) <> 0 then
      Move(AIstPos^, AScf^, Cnt)
    else
    begin
      Bits := AScfSize[I];
      if Bits = 0 then
      begin
        FillChar(AScf^, Cnt, 0);
        FillChar(AIstPos^, Cnt, 0);
      end
      else
      begin
        if AScfsi < 0 then
          MaxScf := (1 shl Bits) - 1
        else
          MaxScf := -1;
        for K := 0 to Cnt - 1 do
        begin
          S := GetBits(ABs, Bits);
          if S = MaxScf then
            AIstPos[K] := 255
          else
            AIstPos[K] := S;
          AScf[K] := S;
        end;
      end;
    end;
    Inc(AIstPos, Cnt);
    Inc(AScf, Cnt);
    Inc(I);
    AScfsi := AScfsi * 2;
  end;
  AScf[0] := 0;
  AScf[1] := 0;
  AScf[2] := 0;
end;
{$pop}

// Y * 2^(-AExpQ2 / 4)
function L3LdexpQ2(Y: double; AExpQ2: integer): double;
var
  E: integer;
begin
  repeat
    E := Min(30 * 4, AExpQ2);
    Y := Y * (ExpFrac[E and 3] * ((1 shl 30) shr (E shr 2)));
    Dec(AExpQ2, E);
  until AExpQ2 <= 0;
  Result := Y;
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
procedure L3DecodeScalefactors(H: PByte; AIstPos: PByte; var ABs: TMp3Bits;
  AGr: PMp3GrInfo; AScf: PDouble; ACh: integer);
const
  SCFC_DECODE: array[0..15] of byte = (0,1,2,3, 12,5,6,7, 9,10,11,13, 14,15,18,19);
  G_MOD: array[0..23] of byte = (5,5,4,4,5,5,4,1,4,3,1,1,5,6,6,1,4,4,4,1,4,3,1,1);
  PREAMP: array[0..9] of byte = (1,1,1,1,2,2,3,3,3,2);
var
  ScfPartition: PByte;
  ScfSize: array[0..3] of byte;
  IScf: array[0..47] of byte;
  I, ScfShift, GainExp, Scfsi, Part, K, ModProd, Sfc, Ist, Sh, N: integer;
  Gain: double;
begin
  ScfPartition := @MP3_SCF_PARTITIONS[Ord(AGr^.NShortSfb <> 0) + Ord(AGr^.NLongSfb = 0), 0];
  ScfShift := AGr^.ScalefacScale + 1;
  Scfsi    := AGr^.Scfsi;
  FillChar(IScf, SizeOf(IScf), 0);

  if HdrTestMpeg1(H) then
  begin
    Part := SCFC_DECODE[AGr^.ScalefacCompress and 15];
    ScfSize[0] := Part shr 2;
    ScfSize[1] := Part shr 2;
    ScfSize[2] := Part and 3;
    ScfSize[3] := Part and 3;
  end
  else
  begin
    Ist := Ord(HdrIsIntensityStereo(H) and (ACh <> 0));
    Sfc := AGr^.ScalefacCompress shr Ist;
    K   := Ist * 3 * 4;
    while (Sfc >= 0) and (K <= 20) do
    begin
      ModProd := 1;
      for I := 3 downto 0 do
      begin
        ScfSize[I] := (Sfc div ModProd) mod G_MOD[K + I];
        ModProd := ModProd * G_MOD[K + I];
      end;
      Dec(Sfc, ModProd);
      Inc(K, 4);
    end;
    Inc(ScfPartition, K);
    Scfsi := -16;
  end;
  L3ReadScalefactors(@IScf[0], AIstPos, @ScfSize[0], ScfPartition, ABs, Scfsi);

  if AGr^.NShortSfb <> 0 then
  begin
    Sh := 3 - ScfShift;
    I  := 0;
    while I < AGr^.NShortSfb do
    begin
      N := AGr^.NLongSfb + I;
      IScf[N + 0] := byte(IScf[N + 0] + (AGr^.SubblockGain[0] shl Sh));
      IScf[N + 1] := byte(IScf[N + 1] + (AGr^.SubblockGain[1] shl Sh));
      IScf[N + 2] := byte(IScf[N + 2] + (AGr^.SubblockGain[2] shl Sh));
      Inc(I, 3);
    end;
  end
  else if AGr^.Preflag <> 0 then
    for I := 0 to 9 do
      IScf[11 + I] := byte(IScf[11 + I] + PREAMP[I]);

  GainExp := AGr^.GlobalGain - 4 - 210;
  if HdrIsMsStereo(H) then
    Dec(GainExp, 2);
  Gain := L3LdexpQ2(1 shl (MAX_SCFI div 4), MAX_SCFI - GainExp);
  for I := 0 to AGr^.NLongSfb + AGr^.NShortSfb - 1 do
    AScf[I] := L3LdexpQ2(Gain, IScf[I] shl ScfShift);
end;
{$pop}

{ --- Layer III: the Huffman coded values -------------------------------------- }

function L3Pow43(X: integer): double;
begin
  if X < 129 then
    Result := Pow43Tab[16 + X]
  else
    Result := Power(X, 4.0 / 3.0);
end;

{$push}{$R-}{$Q-}   // wrapping 32-bit arithmetic
procedure L3Huffman(ADst: PDouble; var ABs: TMp3Bits; AGr: PMp3GrInfo; AScf: PDouble;
  ALimit: integer);
var
  One, V: double;
  IReg, BigValCnt, TabNum, SfbCnt, LinBits, Pairs, Np, BsSh, J, W, Leaf, Lsb, N: integer;
  Sfb, BsNext, Cb1: PByte;
  Codebook: PSmallInt;
  BsCache, T: cardinal;
begin
  One       := 0.0;
  IReg      := 0;
  BigValCnt := AGr^.BigValues;
  Sfb       := AGr^.SfbTab;
  BsNext    := ABs.Buf + ABs.Pos div 8;
  BsCache   := (cardinal(BsNext[0]) shl 24) or (cardinal(BsNext[1]) shl 16) or
               (cardinal(BsNext[2]) shl 8) or BsNext[3];
  BsCache   := cardinal(BsCache shl (ABs.Pos and 7));
  BsSh      := (ABs.Pos and 7) - 8;
  Inc(BsNext, 4);

  while BigValCnt > 0 do
  begin
    if IReg > 2 then
      IReg := 2;
    TabNum   := AGr^.TableSelect[IReg];
    SfbCnt   := AGr^.RegionCount[IReg];
    Inc(IReg);
    Codebook := @MP3_HUFF_TABS[MP3_HUFF_TABINDEX[TabNum]];
    LinBits  := MP3_HUFF_LINBITS[TabNum];
    repeat
      Np := Sfb^ div 2;
      Inc(Sfb);
      // the end of the band table: nothing is left to fill (the mark stays
      // the next thing read)
      if Np = 0 then
      begin
        Dec(Sfb);
        BigValCnt := 0;
        Break;
      end;
      Pairs := Min(BigValCnt, Np);
      One   := AScf^;
      Inc(AScf);
      repeat
        W    := 5;
        Leaf := Codebook[BsCache shr 27];
        while Leaf < 0 do
        begin
          BsCache := cardinal(BsCache shl W);
          Inc(BsSh, W);
          W := Leaf and 7;
          if W = 0 then
            T := 0
          else
            T := BsCache shr (32 - W);
          Leaf := Codebook[integer(T) - SarLongint(Leaf, 3)];
        end;
        N := Leaf shr 8;
        BsCache := cardinal(BsCache shl N);
        Inc(BsSh, N);

        for J := 0 to 1 do
        begin
          Lsb := Leaf and $0F;
          if (Lsb = 15) and (LinBits <> 0) then
          begin
            Inc(Lsb, BsCache shr (32 - LinBits));
            BsCache := cardinal(BsCache shl LinBits);
            Inc(BsSh, LinBits);
            while BsSh >= 0 do
            begin
              BsCache := BsCache or cardinal(cardinal(BsNext^) shl BsSh);
              Inc(BsNext);
              Dec(BsSh, 8);
            end;
            V := One * L3Pow43(Lsb);
            if (BsCache and $80000000) <> 0 then
              V := -V;
            ADst^ := V;
          end
          else
            ADst^ := Pow43Tab[16 + Lsb - 16 * integer(BsCache shr 31)] * One;
          if Lsb <> 0 then
          begin
            BsCache := cardinal(BsCache shl 1);
            Inc(BsSh);
          end;
          Inc(ADst);
          Leaf := Leaf shr 4;
        end;
        while BsSh >= 0 do
        begin
          BsCache := BsCache or cardinal(cardinal(BsNext^) shl BsSh);
          Inc(BsNext);
          Dec(BsSh, 8);
        end;
        Dec(Pairs);
      until Pairs <= 0;
      Dec(BigValCnt, Np);
      Dec(SfbCnt);
    until (BigValCnt <= 0) or (SfbCnt < 0);
  end;

  // the values of -1, 0 and 1, four at a time
  if AGr^.Count1Table <> 0 then
    Cb1 := @MP3_HUFF_TAB33[0]
  else
    Cb1 := @MP3_HUFF_TAB32[0];
  Np := 1 - BigValCnt;
  while True do
  begin
    Leaf := Cb1[BsCache shr 28];
    if (Leaf and 8) = 0 then
    begin
      T    := cardinal(BsCache shl 4);
      Leaf := Cb1[(Leaf shr 3) + integer(T shr (32 - (Leaf and 3)))];
    end;
    N := Leaf and 7;
    BsCache := cardinal(BsCache shl N);
    Inc(BsSh, N);
    if (BsNext - ABs.Buf) * 8 - 24 + BsSh > ALimit then
      Break;

    Dec(Np);
    if Np = 0 then
    begin
      Np := Sfb^ div 2;
      Inc(Sfb);
      if Np = 0 then
        Break;
      One := AScf^;
      Inc(AScf);
    end;
    if (Leaf and 128) <> 0 then
    begin
      if (BsCache and $80000000) <> 0 then ADst[0] := -One else ADst[0] := One;
      BsCache := cardinal(BsCache shl 1);
      Inc(BsSh);
    end;
    if (Leaf and 64) <> 0 then
    begin
      if (BsCache and $80000000) <> 0 then ADst[1] := -One else ADst[1] := One;
      BsCache := cardinal(BsCache shl 1);
      Inc(BsSh);
    end;

    Dec(Np);
    if Np = 0 then
    begin
      Np := Sfb^ div 2;
      Inc(Sfb);
      if Np = 0 then
        Break;
      One := AScf^;
      Inc(AScf);
    end;
    if (Leaf and 32) <> 0 then
    begin
      if (BsCache and $80000000) <> 0 then ADst[2] := -One else ADst[2] := One;
      BsCache := cardinal(BsCache shl 1);
      Inc(BsSh);
    end;
    if (Leaf and 16) <> 0 then
    begin
      if (BsCache and $80000000) <> 0 then ADst[3] := -One else ADst[3] := One;
      BsCache := cardinal(BsCache shl 1);
      Inc(BsSh);
    end;

    while BsSh >= 0 do
    begin
      BsCache := BsCache or cardinal(cardinal(BsNext^) shl BsSh);
      Inc(BsNext);
      Dec(BsSh, 8);
    end;
    Inc(ADst, 4);
  end;

  ABs.Pos := ALimit;
end;
{$pop}

{ --- Layer III: stereo --------------------------------------------------------- }

procedure L3MidsideStereo(ALeft: PDouble; N: integer);
var
  I: integer;
  A, B: double;
  Right: PDouble;
begin
  Right := ALeft + 576;
  for I := 0 to N - 1 do
  begin
    A := ALeft[I];
    B := Right[I];
    ALeft[I] := A + B;
    Right[I] := A - B;
  end;
end;

procedure L3IntensityStereoBand(ALeft: PDouble; N: integer; Kl, Kr: double);
var
  I: integer;
begin
  for I := 0 to N - 1 do
  begin
    ALeft[I + 576] := ALeft[I] * Kr;
    ALeft[I]       := ALeft[I] * Kl;
  end;
end;

type
  TMaxBand = array[0..2] of integer;

procedure L3StereoTopBand(ARight: PDouble; ASfb: PByte; ANBands: integer; var AMaxBand: TMaxBand);
var
  I, K: integer;
begin
  AMaxBand[0] := -1;
  AMaxBand[1] := -1;
  AMaxBand[2] := -1;
  for I := 0 to ANBands - 1 do
  begin
    K := 0;
    while K < ASfb[I] do
    begin
      if (ARight[K] <> 0) or (ARight[K + 1] <> 0) then
      begin
        AMaxBand[I mod 3] := I;
        Break;
      end;
      Inc(K, 2);
    end;
    Inc(ARight, ASfb[I]);
  end;
end;

procedure L3StereoProcess(ALeft: PDouble; AIstPos, ASfb, H: PByte; const AMaxBand: TMaxBand;
  AMpeg2Sh: integer);
const
  PAN: array[0..13] of double = (0, 1, 0.21132487, 0.78867513, 0.36602540, 0.63397460,
    0.5, 0.5, 0.63397460, 0.36602540, 0.78867513, 0.21132487, 1, 0);
var
  I, IPos, MaxPos: integer;
  Kl, Kr, S: double;
  Mpeg1: boolean;
begin
  Mpeg1 := HdrTestMpeg1(H);
  if Mpeg1 then MaxPos := 7 else MaxPos := 64;
  I := 0;
  while ASfb[I] <> 0 do
  begin
    IPos := AIstPos[I];
    if (I > AMaxBand[I mod 3]) and (IPos < MaxPos) then
    begin
      if HdrTestMsStereo(H) then S := Sqrt(2.0) else S := 1.0;
      if Mpeg1 then
      begin
        Kl := PAN[2 * IPos];
        Kr := PAN[2 * IPos + 1];
      end
      else
      begin
        Kl := 1.0;
        Kr := L3LdexpQ2(1.0, ((IPos + 1) shr 1) shl AMpeg2Sh);
        if (IPos and 1) <> 0 then
        begin
          Kl := Kr;
          Kr := 1.0;
        end;
      end;
      L3IntensityStereoBand(ALeft, ASfb[I], Kl * S, Kr * S);
    end
    else if HdrTestMsStereo(H) then
      L3MidsideStereo(ALeft, ASfb[I]);
    Inc(ALeft, ASfb[I]);
    Inc(I);
  end;
end;

procedure L3IntensityStereo(ALeft: PDouble; AIstPos: PByte; AGr: PMp3GrInfo; H: PByte);
var
  MaxBand: TMaxBand;
  NSfb, I, MaxBlocks, DefaultPos, ITop, Prev, M: integer;
  Next: PMp3GrInfo;
begin
  NSfb := AGr^.NLongSfb + AGr^.NShortSfb;
  if AGr^.NShortSfb <> 0 then MaxBlocks := 3 else MaxBlocks := 1;

  L3StereoTopBand(ALeft + 576, AGr^.SfbTab, NSfb, MaxBand);
  if AGr^.NLongSfb <> 0 then
  begin
    M := Max(Max(MaxBand[0], MaxBand[1]), MaxBand[2]);
    MaxBand[0] := M;
    MaxBand[1] := M;
    MaxBand[2] := M;
  end;
  if HdrTestMpeg1(H) then DefaultPos := 3 else DefaultPos := 0;
  for I := 0 to MaxBlocks - 1 do
  begin
    ITop := NSfb - MaxBlocks + I;
    Prev := ITop - MaxBlocks;
    if (Prev < 0) or (MaxBand[I] >= Prev) then
      AIstPos[ITop] := DefaultPos
    else
      AIstPos[ITop] := AIstPos[Prev];
  end;
  Next := AGr;
  Inc(Next);
  L3StereoProcess(ALeft, AIstPos, AGr^.SfbTab, H, MaxBand, Next^.ScalefacCompress and 1);
end;

{ --- Layer III: from frequency lines to subbands ------------------------------- }

// AMax: the lines from AGrBuf to the end of the granule
procedure L3Reorder(AGrBuf, AScratch: PDouble; ASfb: PByte; AMax: integer);
var
  I, Len, Count: integer;
  Src, Dst: PDouble;
begin
  Src   := AGrBuf;
  Dst   := AScratch;
  Count := 0;
  while ASfb^ <> 0 do
  begin
    Len := ASfb^;
    if Count + 3 * Len > AMax then
      Break;
    for I := 0 to Len - 1 do
    begin
      Dst[0] := Src[0];
      Dst[1] := Src[Len];
      Dst[2] := Src[2 * Len];
      Inc(Dst, 3);
      Inc(Count, 3);
      Inc(Src);
    end;
    Inc(ASfb, 3);
    Inc(Src, 2 * Len);
  end;
  if Count > 0 then
    Move(AScratch^, AGrBuf^, Count * SizeOf(double));
end;

procedure L3Antialias(AGrBuf: PDouble; ANBands: integer);
const
  AA: array[0..1, 0..7] of double = (
    (0.85749293, 0.88174200, 0.94962865, 0.98331459, 0.99551782, 0.99916056, 0.99989920, 0.99999316),
    (0.51449576, 0.47173197, 0.31337745, 0.18191320, 0.09457419, 0.04096558, 0.01419856, 0.00369997));
var
  I: integer;
  U, D: double;
begin
  while ANBands > 0 do
  begin
    for I := 0 to 7 do
    begin
      U := AGrBuf[18 + I];
      D := AGrBuf[17 - I];
      AGrBuf[18 + I] := U * AA[0, I] - D * AA[1, I];
      AGrBuf[17 - I] := U * AA[1, I] + D * AA[0, I];
    end;
    Dec(ANBands);
    Inc(AGrBuf, 18);
  end;
end;

procedure L3Dct3_9(Y: PDouble);
var
  S0, S1, S2, S3, S4, S5, S6, S7, S8, T0, T2, T4: double;
begin
  S0 := Y[0]; S2 := Y[2]; S4 := Y[4]; S6 := Y[6]; S8 := Y[8];
  T0 := S0 + S6 * 0.5;
  S0 := S0 - S6;
  T4 := (S4 + S2) * 0.93969262;
  T2 := (S8 + S2) * 0.76604444;
  S6 := (S4 - S8) * 0.17364818;
  S4 := S4 + (S8 - S2);

  S2 := S0 - S4 * 0.5;
  Y[4] := S4 + S0;
  S8 := T0 - T2 + S6;
  S0 := T0 - T4 + T2;
  S4 := T0 + T4 - S6;

  S1 := Y[1]; S3 := Y[3]; S5 := Y[5]; S7 := Y[7];

  S3 := S3 * 0.86602540;
  T0 := (S5 + S1) * 0.98480775;
  T4 := (S5 - S7) * 0.34202014;
  T2 := (S1 + S7) * 0.64278761;
  S1 := (S1 - S5 - S7) * 0.86602540;

  S5 := T0 - S3 - T2;
  S7 := T4 - S3 - T0;
  S3 := T4 + S3 - T2;

  Y[0] := S4 - S7;
  Y[1] := S2 + S1;
  Y[2] := S0 - S3;
  Y[3] := S8 + S5;
  Y[5] := S8 - S5;
  Y[6] := S0 + S3;
  Y[7] := S2 - S1;
  Y[8] := S4 + S7;
end;

type
  TWindow18 = array[0..17] of double;
  PWindow18 = ^TWindow18;

procedure L3Imdct36(AGrBuf, AOverlap: PDouble; AWindow: PWindow18; ANBands: integer);
const
  TWID9: array[0..17] of double = (
    0.73727734, 0.79335334, 0.84339145, 0.88701083, 0.92387953, 0.95371695, 0.97629601,
    0.99144486, 0.99904822, 0.67559021, 0.60876143, 0.53729961, 0.46174861, 0.38268343,
    0.30070580, 0.21643961, 0.13052619, 0.04361938);
var
  I, J: integer;
  Co, Si: array[0..8] of double;
  Ovl, Sum: double;
begin
  for J := 0 to ANBands - 1 do
  begin
    Co[0] := -AGrBuf[0];
    Si[0] := AGrBuf[17];
    for I := 0 to 3 do
    begin
      Si[8 - 2 * I] := AGrBuf[4 * I + 1] - AGrBuf[4 * I + 2];
      Co[1 + 2 * I] := AGrBuf[4 * I + 1] + AGrBuf[4 * I + 2];
      Si[7 - 2 * I] := AGrBuf[4 * I + 4] - AGrBuf[4 * I + 3];
      Co[2 + 2 * I] := -(AGrBuf[4 * I + 3] + AGrBuf[4 * I + 4]);
    end;
    L3Dct3_9(@Co[0]);
    L3Dct3_9(@Si[0]);

    Si[1] := -Si[1];
    Si[3] := -Si[3];
    Si[5] := -Si[5];
    Si[7] := -Si[7];

    for I := 0 to 8 do
    begin
      Ovl := AOverlap[I];
      Sum := Co[I] * TWID9[9 + I] + Si[I] * TWID9[I];
      AOverlap[I]    := Co[I] * TWID9[I] - Si[I] * TWID9[9 + I];
      AGrBuf[I]      := Ovl * AWindow^[I] - Sum * AWindow^[9 + I];
      AGrBuf[17 - I] := Ovl * AWindow^[9 + I] + Sum * AWindow^[I];
    end;
    Inc(AGrBuf, 18);
    Inc(AOverlap, 9);
  end;
end;

procedure L3Idct3(X0, X1, X2: double; ADst: PDouble);
var
  M1, A1: double;
begin
  M1 := X1 * 0.86602540;
  A1 := X0 - X2 * 0.5;
  ADst[1] := X0 + X2;
  ADst[0] := A1 + M1;
  ADst[2] := A1 - M1;
end;

procedure L3Imdct12(X, ADst, AOverlap: PDouble);
const
  TWID3: array[0..5] of double = (0.79335334, 0.92387953, 0.99144486, 0.60876143, 0.38268343, 0.13052619);
var
  Co, Si: array[0..2] of double;
  I: integer;
  Ovl, Sum: double;
begin
  L3Idct3(-X[0], X[6] + X[3], X[12] + X[9], @Co[0]);
  L3Idct3(X[15], X[12] - X[9], X[6] - X[3], @Si[0]);
  Si[1] := -Si[1];

  for I := 0 to 2 do
  begin
    Ovl := AOverlap[I];
    Sum := Co[I] * TWID3[3 + I] + Si[I] * TWID3[I];
    AOverlap[I] := Co[I] * TWID3[I] - Si[I] * TWID3[3 + I];
    ADst[I]     := Ovl * TWID3[2 - I] - Sum * TWID3[5 - I];
    ADst[5 - I] := Ovl * TWID3[5 - I] + Sum * TWID3[2 - I];
  end;
end;

procedure L3ImdctShort(AGrBuf, AOverlap: PDouble; ANBands: integer);
var
  Tmp: array[0..17] of double;
begin
  while ANBands > 0 do
  begin
    Move(AGrBuf^, Tmp[0], SizeOf(Tmp));
    Move(AOverlap^, AGrBuf^, 6 * SizeOf(double));
    L3Imdct12(@Tmp[0], AGrBuf + 6, AOverlap + 6);
    L3Imdct12(@Tmp[1], AGrBuf + 12, AOverlap + 6);
    L3Imdct12(@Tmp[2], AOverlap, AOverlap + 6);
    Dec(ANBands);
    Inc(AOverlap, 9);
    Inc(AGrBuf, 18);
  end;
end;

procedure L3ChangeSign(AGrBuf: PDouble);
var
  B, I: integer;
begin
  Inc(AGrBuf, 18);
  B := 0;
  while B < 32 do
  begin
    I := 1;
    while I < 18 do
    begin
      AGrBuf[I] := -AGrBuf[I];
      Inc(I, 2);
    end;
    Inc(B, 2);
    Inc(AGrBuf, 36);
  end;
end;

procedure L3ImdctGr(AGrBuf, AOverlap: PDouble; ABlockType, ANLongBands: integer);
const
  MDCT_WINDOW: array[0..1] of TWindow18 = (
    (0.99904822, 0.99144486, 0.97629601, 0.95371695, 0.92387953, 0.88701083, 0.84339145,
     0.79335334, 0.73727734, 0.04361938, 0.13052619, 0.21643961, 0.30070580, 0.38268343,
     0.46174861, 0.53729961, 0.60876143, 0.67559021),
    (1, 1, 1, 1, 1, 1, 0.99144486, 0.92387953, 0.79335334, 0, 0, 0, 0, 0, 0, 0.13052619,
     0.38268343, 0.60876143));
begin
  if ANLongBands > 0 then
  begin
    L3Imdct36(AGrBuf, AOverlap, @MDCT_WINDOW[0], ANLongBands);
    Inc(AGrBuf, 18 * ANLongBands);
    Inc(AOverlap, 9 * ANLongBands);
  end;
  if ABlockType = SHORT_BLOCK_TYPE then
    L3ImdctShort(AGrBuf, AOverlap, 32 - ANLongBands)
  else
    L3Imdct36(AGrBuf, AOverlap, @MDCT_WINDOW[Ord(ABlockType = STOP_BLOCK_TYPE)], 32 - ANLongBands);
end;

{ --- the synthesis filter: from subbands to samples ----------------------------- }

procedure Mp3dDctII(AGrBuf: PDouble; N: integer);
const
  SEC: array[0..23] of double = (
    10.19000816, 0.50060302, 0.50241929, 3.40760851, 0.50547093, 0.52249861, 2.05778098,
    0.51544732, 0.56694406, 1.48416460, 0.53104258, 0.64682180, 1.16943991, 0.55310392,
    0.78815460, 0.97256821, 0.58293498, 1.06067765, 0.83934963, 0.62250412, 1.72244716,
    0.74453628, 0.67480832, 5.10114861);
var
  I, K, B: integer;
  T: array[0..31] of double;
  Y: PDouble;
  X0, X1, X2, X3, X4, X5, X6, X7, Xt, T0, T1, T2, T3: double;
begin
  for K := 0 to N - 1 do
  begin
    Y := AGrBuf + K;

    for I := 0 to 7 do
    begin
      X0 := Y[I * 18];
      X1 := Y[(15 - I) * 18];
      X2 := Y[(16 + I) * 18];
      X3 := Y[(31 - I) * 18];
      T0 := X0 + X3;
      T1 := X1 + X2;
      T2 := (X1 - X2) * SEC[3 * I + 0];
      T3 := (X0 - X3) * SEC[3 * I + 1];
      T[I]      := T0 + T1;
      T[I + 8]  := (T0 - T1) * SEC[3 * I + 2];
      T[I + 16] := T3 + T2;
      T[I + 24] := (T3 - T2) * SEC[3 * I + 2];
    end;

    for I := 0 to 3 do
    begin
      B  := I * 8;
      X0 := T[B]; X1 := T[B + 1]; X2 := T[B + 2]; X3 := T[B + 3];
      X4 := T[B + 4]; X5 := T[B + 5]; X6 := T[B + 6]; X7 := T[B + 7];
      Xt := X0 - X7; X0 := X0 + X7;
      X7 := X1 - X6; X1 := X1 + X6;
      X6 := X2 - X5; X2 := X2 + X5;
      X5 := X3 - X4; X3 := X3 + X4;
      X4 := X0 - X3; X0 := X0 + X3;
      X3 := X1 - X2; X1 := X1 + X2;
      T[B]     := X0 + X1;
      T[B + 4] := (X0 - X1) * 0.70710677;
      X5 := X5 + X6;
      X6 := (X6 + X7) * 0.70710677;
      X7 := X7 + Xt;
      X3 := (X3 + X4) * 0.70710677;
      X5 := X5 - X7 * 0.198912367;   // a turn by pi / 8
      X7 := X7 + X5 * 0.382683432;
      X5 := X5 - X7 * 0.198912367;
      X0 := Xt - X6; Xt := Xt + X6;
      T[B + 1] := (Xt + X7) * 0.50979561;
      T[B + 2] := (X4 + X3) * 0.54119611;
      T[B + 3] := (X0 - X5) * 0.60134488;
      T[B + 5] := (X0 + X5) * 0.89997619;
      T[B + 6] := (X4 - X3) * 1.30656302;
      T[B + 7] := (Xt - X7) * 2.56291556;
    end;

    for I := 0 to 6 do
    begin
      Y[0 * 18] := T[I];
      Y[1 * 18] := T[16 + I] + T[24 + I] + T[24 + I + 1];
      Y[2 * 18] := T[8 + I] + T[8 + I + 1];
      Y[3 * 18] := T[16 + I + 1] + T[24 + I] + T[24 + I + 1];
      Inc(Y, 4 * 18);
    end;
    Y[0 * 18] := T[7];
    Y[1 * 18] := T[16 + 7] + T[24 + 7];
    Y[2 * 18] := T[8 + 7];
    Y[3 * 18] := T[24 + 7];
  end;
end;

procedure Mp3dSynthPair(APcm: PDouble; ANch: integer; Z: PDouble);
var
  A: double;
begin
  A := (Z[14 * 64] - Z[0]) * 29;
  A := A + (Z[1 * 64] + Z[13 * 64]) * 213;
  A := A + (Z[12 * 64] - Z[2 * 64]) * 459;
  A := A + (Z[3 * 64] + Z[11 * 64]) * 2037;
  A := A + (Z[10 * 64] - Z[4 * 64]) * 5153;
  A := A + (Z[5 * 64] + Z[9 * 64]) * 6574;
  A := A + (Z[8 * 64] - Z[6 * 64]) * 37489;
  A := A + Z[7 * 64] * 75038;
  APcm[0] := A;

  Inc(Z, 2);
  A := Z[14 * 64] * 104;
  A := A + Z[12 * 64] * 1567;
  A := A + Z[10 * 64] * 9727;
  A := A + Z[8 * 64] * 64019;
  A := A + Z[6 * 64] * (-9975);
  A := A + Z[4 * 64] * (-45);
  A := A + Z[2 * 64] * 146;
  A := A + Z[0 * 64] * (-5);
  APcm[16 * ANch] := A;
end;

procedure Mp3dSynth(Xl: PDouble; ADstL: PDouble; ANch: integer; ALins: PDouble);
var
  I, J, K: integer;
  Xr, DstR, ZLin, Vz, Vy: PDouble;
  W: PDouble;
  W0, W1: double;
  A, B: array[0..3] of double;
begin
  Xr   := Xl + 576 * (ANch - 1);
  DstR := ADstL + (ANch - 1);
  ZLin := ALins + 15 * 64;
  W    := @MP3_SYNTH_WIN[0];

  ZLin[4 * 15]     := Xl[18 * 16];
  ZLin[4 * 15 + 1] := Xr[18 * 16];
  ZLin[4 * 15 + 2] := Xl[0];
  ZLin[4 * 15 + 3] := Xr[0];

  ZLin[4 * 31]     := Xl[1 + 18 * 16];
  ZLin[4 * 31 + 1] := Xr[1 + 18 * 16];
  ZLin[4 * 31 + 2] := Xl[1];
  ZLin[4 * 31 + 3] := Xr[1];

  Mp3dSynthPair(DstR, ANch, ALins + 4 * 15 + 1);
  Mp3dSynthPair(DstR + 32 * ANch, ANch, ALins + 4 * 15 + 64 + 1);
  Mp3dSynthPair(ADstL, ANch, ALins + 4 * 15);
  Mp3dSynthPair(ADstL + 32 * ANch, ANch, ALins + 4 * 15 + 64);

  for I := 14 downto 0 do
  begin
    ZLin[4 * I]     := Xl[18 * (31 - I)];
    ZLin[4 * I + 1] := Xr[18 * (31 - I)];
    ZLin[4 * I + 2] := Xl[1 + 18 * (31 - I)];
    ZLin[4 * I + 3] := Xr[1 + 18 * (31 - I)];
    ZLin[4 * (I + 16)]     := Xl[1 + 18 * (1 + I)];
    ZLin[4 * (I + 16) + 1] := Xr[1 + 18 * (1 + I)];
    ZLin[4 * (I - 16) + 2] := Xl[18 * (1 + I)];
    ZLin[4 * (I - 16) + 3] := Xr[18 * (1 + I)];

    W0 := W^; Inc(W);
    W1 := W^; Inc(W);
    Vz := ZLin + 4 * I;
    Vy := ZLin + (4 * I - 15 * 64);
    for J := 0 to 3 do
    begin
      B[J] := Vz[J] * W1 + Vy[J] * W0;
      A[J] := Vz[J] * W0 - Vy[J] * W1;
    end;
    for K := 1 to 7 do
    begin
      W0 := W^; Inc(W);
      W1 := W^; Inc(W);
      Vz := ZLin + (4 * I - K * 64);
      Vy := ZLin + (4 * I - (15 - K) * 64);
      if (K and 1) <> 0 then
        for J := 0 to 3 do
        begin
          B[J] := B[J] + (Vz[J] * W1 + Vy[J] * W0);
          A[J] := A[J] + (Vy[J] * W1 - Vz[J] * W0);
        end
      else
        for J := 0 to 3 do
        begin
          B[J] := B[J] + (Vz[J] * W1 + Vy[J] * W0);
          A[J] := A[J] + (Vz[J] * W0 - Vy[J] * W1);
        end;
    end;

    DstR[(15 - I) * ANch]  := A[1];
    DstR[(17 + I) * ANch]  := B[1];
    ADstL[(15 - I) * ANch] := A[0];
    ADstL[(17 + I) * ANch] := B[0];
    DstR[(47 - I) * ANch]  := A[3];
    DstR[(49 + I) * ANch]  := B[3];
    ADstL[(47 - I) * ANch] := A[2];
    ADstL[(49 + I) * ANch] := B[2];
  end;
end;

procedure Mp3dSynthGranule(AQmf, AGrBuf: PDouble; ANBands, ANch: integer; APcm, ALins: PDouble);
var
  I: integer;
begin
  for I := 0 to ANch - 1 do
    Mp3dDctII(AGrBuf + 576 * I, ANBands);

  Move(AQmf^, ALins^, SizeOf(double) * 15 * 64);
  FillChar((ALins + 15 * 64)^, SizeOf(double) * 64 * ANBands, 0);

  I := 0;
  while I < ANBands do
  begin
    Mp3dSynth(AGrBuf + I, APcm + 32 * ANch * I, ANch, ALins + I * 64);
    Inc(I, 2);
  end;

  if ANch = 1 then
  begin
    I := 0;
    while I < 15 * 64 do
    begin
      AQmf[I] := ALins[ANBands * 64 + I];
      Inc(I, 2);
    end;
  end
  else
    Move((ALins + ANBands * 64)^, AQmf^, SizeOf(double) * 15 * 64);
end;

{ --- the header frame of an encoder ------------------------------------------------ }

function Mp3ReadVbrTag(AFrame: PByte; ASize: integer): TMp3VbrTag;
const
  FRAMES_FLAG    = 1;
  BYTES_FLAG     = 2;
  TOC_FLAG       = 4;
  VBR_SCALE_FLAG = 8;
var
  Offset, Flags, Left: integer;
  Tag: PByte;

  function IsTag(P: PByte; const S: string): boolean;
  begin
    Result := (P[0] = Ord(S[1])) and (P[1] = Ord(S[2])) and (P[2] = Ord(S[3])) and (P[3] = Ord(S[4]));
  end;

begin
  Result := Default(TMp3VbrTag);
  if (ASize < MP3_HDR_SIZE + 4) or (Mp3HdrLayer(AFrame) <> 3) then
    Exit;

  // 'VBRI' stands 32 bytes behind the header
  if (ASize >= MP3_HDR_SIZE + 32 + 26) and IsTag(AFrame + MP3_HDR_SIZE + 32, 'VBRI') then
  begin
    Result.Found := True;
    Tag := AFrame + MP3_HDR_SIZE + 32;
    Result.Frames := (cardinal(Tag[14]) shl 24) or (cardinal(Tag[15]) shl 16) or
                     (cardinal(Tag[16]) shl 8) or Tag[17];
    Exit;
  end;

  // 'Xing' / 'Info' stands behind the side information
  if HdrTestMpeg1(AFrame) then
  begin
    if HdrIsMono(AFrame) then Offset := 17 else Offset := 32;
  end
  else
  begin
    if HdrIsMono(AFrame) then Offset := 9 else Offset := 17;
  end;
  Inc(Offset, MP3_HDR_SIZE);
  if Offset + 8 > ASize then
    Exit;
  Tag := AFrame + Offset;
  if not (IsTag(Tag, 'Xing') or IsTag(Tag, 'Info')) then
  begin
    // In a frame with error protection the two bytes of the checksum follow
    // the header. Encoders differ in whether they count them: the usual one
    // puts the tag at the same place as without protection, so that place
    // is looked at first, and the place two bytes further only then.
    if not HdrIsCrc(AFrame) then
      Exit;
    Inc(Offset, 2);
    if Offset + 8 > ASize then
      Exit;
    Tag := AFrame + Offset;
    if not (IsTag(Tag, 'Xing') or IsTag(Tag, 'Info')) then
      Exit;
  end;

  Result.Found := True;
  Flags := Tag[7];
  Left  := ASize - Offset - 8;
  Inc(Tag, 8);
  if (Flags and FRAMES_FLAG) <> 0 then
  begin
    if Left < 4 then Exit;
    Result.Frames := (cardinal(Tag[0]) shl 24) or (cardinal(Tag[1]) shl 16) or
                     (cardinal(Tag[2]) shl 8) or Tag[3];
    Inc(Tag, 4);
    Dec(Left, 4);
  end;
  if (Flags and BYTES_FLAG) <> 0 then
  begin
    Inc(Tag, 4);
    Dec(Left, 4);
  end;
  if (Flags and TOC_FLAG) <> 0 then
  begin
    Inc(Tag, 100);
    Dec(Left, 100);
  end;
  if (Flags and VBR_SCALE_FLAG) <> 0 then
  begin
    Inc(Tag, 4);
    Dec(Left, 4);
  end;
  // the encoder's own part: its name, then 12 bytes, then delay and padding
  // as two numbers of 12 bits
  if (Left >= 24) and (Tag[0] <> 0) then
  begin
    Inc(Tag, 21);
    Result.HasDelay := True;
    Result.Delay    := (integer(Tag[0]) shl 4) or (Tag[1] shr 4);
    Result.Padding  := ((integer(Tag[1]) and $0F) shl 8) or Tag[2];
  end;
end;

{ --- TMp3Decoder ---------------------------------------------------------------------- }

constructor TMp3Decoder.Create;
begin
  inherited Create;
  FGuard0 := AU_GUARD;
  FGuard1 := AU_GUARD;
  FGuard2 := AU_GUARD;
  FGuard3 := AU_GUARD;
  FGuard4 := AU_GUARD;
  FGuard5 := AU_GUARD;
  FGuard6 := AU_GUARD;
  FGuard7 := AU_GUARD;
  Reset;
end;

// A buffer written past its end has changed the value behind it. The values
// are put back, so one fault is reported once.
procedure TMp3Decoder.CheckGuards;
var
  Which: integer;
begin
  Which := -1;
  if FGuard7 <> AU_GUARD then Which := 7;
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
  FGuard7 := AU_GUARD;
  Reset;
  raise EAuGuard.CreateFmt('MP3 decoder: buffer %d was written past its end', [Which]);
end;

procedure TMp3Decoder.Reset;
begin
  FillChar(FOverlap, SizeOf(FOverlap), 0);
  FillChar(FQmf, SizeOf(FQmf), 0);
  FillChar(FReservBuf, SizeOf(FReservBuf), 0);
  FillChar(FHeader, SizeOf(FHeader), 0);
  FillChar(FMainData, SizeOf(FMainData), 0);
  FReserv := 0;
end;

function TMp3Decoder.RestoreReservoir(const AFrame: TMp3Bits; AMainDataBegin: integer): boolean;
var
  FrameBytes, BytesHave: integer;
begin
  FrameBytes := (AFrame.Limit - AFrame.Pos) div 8;
  BytesHave  := Min(FReserv, AMainDataBegin);
  if BytesHave > 0 then
    Move(FReservBuf[Max(0, FReserv - AMainDataBegin)], FMainData[0], BytesHave);
  if FrameBytes > 0 then
    Move((AFrame.Buf + AFrame.Pos div 8)^, FMainData[BytesHave], FrameBytes);
  BsInit(FBs, @FMainData[0], BytesHave + FrameBytes);
  Result := FReserv >= AMainDataBegin;
end;

procedure TMp3Decoder.SaveReservoir;
var
  Pos, Remains: integer;
begin
  Pos     := (FBs.Pos + 7) div 8;
  Remains := FBs.Limit div 8 - Pos;
  if Remains > MAX_BITRESERVOIR_BYTES then
  begin
    Inc(Pos, Remains - MAX_BITRESERVOIR_BYTES);
    Remains := MAX_BITRESERVOIR_BYTES;
  end;
  if Remains > 0 then
    Move(FMainData[Pos], FReservBuf[0], Remains)
  else
    Remains := 0;
  FReserv := Remains;
end;

procedure TMp3Decoder.DecodeGranule(AGr: PMp3GrInfo; ANch: integer);
var
  Ch, Limit, AaBands, NLongBands: integer;
  G: PMp3GrInfo;
begin
  G := AGr;
  for Ch := 0 to ANch - 1 do
  begin
    Limit := FBs.Pos + G^.Part23Length;
    L3DecodeScalefactors(@FHeader[0], @FIstPos[Ch, 0], FBs, G, @FScf[0], Ch);
    L3Huffman(@FGrBuf[Ch, 0], FBs, G, @FScf[0], Limit);
    Inc(G);
  end;

  if ANch = 2 then
  begin
    if HdrIsIntensityStereo(@FHeader[0]) then
      L3IntensityStereo(@FGrBuf[0, 0], @FIstPos[1, 0], AGr, @FHeader[0])
    else if HdrIsMsStereo(@FHeader[0]) then
      L3MidsideStereo(@FGrBuf[0, 0], 576);
  end;

  G := AGr;
  for Ch := 0 to ANch - 1 do
  begin
    AaBands := 31;
    if G^.MixedBlockFlag <> 0 then NLongBands := 2 else NLongBands := 0;
    if HdrGetMySampleRate(@FHeader[0]) = 2 then
      NLongBands := NLongBands shl 1;

    if G^.NShortSfb <> 0 then
    begin
      AaBands := NLongBands - 1;
      L3Reorder(@FGrBuf[Ch, NLongBands * 18], @FSyn[0], G^.SfbTab + G^.NLongSfb, 576 - NLongBands * 18);
    end;

    L3Antialias(@FGrBuf[Ch, 0], AaBands);
    L3ImdctGr(@FGrBuf[Ch, 0], @FOverlap[Ch, 0], G^.BlockType, NLongBands);
    L3ChangeSign(@FGrBuf[Ch, 0]);
    Inc(G);
  end;
end;

function TMp3Decoder.DecodeFrame(AFrame: PByte; ASize: integer; APcm: PDouble): integer;
begin
  Result := DecodeOne(AFrame, ASize, APcm);
  CheckGuards;
end;

function TMp3Decoder.DecodeOne(AFrame: PByte; ASize: integer; APcm: PDouble): integer;
var
  BsFrame: TMp3Bits;
  MainDataBegin, Nch, IGr, Granules: integer;
  Success: boolean;
begin
  Result := 0;
  if (ASize <= MP3_HDR_SIZE) or (ASize > MP3_MAX_FRAME_BYTES) then
    Exit;
  if (not Mp3HdrValid(AFrame)) or (Mp3HdrLayer(AFrame) <> 3) then
    Exit;

  Move(AFrame^, FHeader[0], MP3_HDR_SIZE);
  Nch := Mp3HdrChannels(AFrame);
  FillChar(FIstPos, SizeOf(FIstPos), 0);

  BsInit(BsFrame, AFrame + MP3_HDR_SIZE, ASize - MP3_HDR_SIZE);
  if HdrIsCrc(AFrame) then
    GetBits(BsFrame, 16);

  MainDataBegin := L3ReadSideInfo(BsFrame, @FGr[0], AFrame);
  if (MainDataBegin < 0) or (BsFrame.Pos > BsFrame.Limit) then
  begin
    // the bits of this frame are lost to the frames behind it: they must
    // not decode with what the frames before left over
    Reset;
    Exit;
  end;

  Success := RestoreReservoir(BsFrame, MainDataBegin);
  if Success then
  begin
    if HdrTestMpeg1(AFrame) then Granules := 2 else Granules := 1;
    for IGr := 0 to Granules - 1 do
    begin
      FillChar(FGrBuf, SizeOf(FGrBuf), 0);
      DecodeGranule(@FGr[IGr * Nch], Nch);
      Mp3dSynthGranule(@FQmf[0], @FGrBuf[0, 0], 18, Nch, APcm, @FSyn[0]);
      Inc(APcm, 576 * Nch);
    end;
  end;
  SaveReservoir;

  if Success then
    Result := Mp3HdrFrameSamples(AFrame);
end;

procedure InitTables;
var
  I: integer;
begin
  for I := 0 to 128 do
    Pow43Tab[16 + I] := Power(I, 4.0 / 3.0);
  Pow43Tab[16] := 0.0;
  for I := 0 to 15 do
    Pow43Tab[I] := -Pow43Tab[16 + I];
  for I := 0 to 3 do
    ExpFrac[I] := Power(2.0, -30.0 - I / 4.0);
end;

initialization
  InitTables;

end.
