unit AuParamEq;

{$mode objfpc}{$H+}
{$ASMMODE INTEL}

{ ==============================================================================
  AulumicNS - AuParamEq
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The parametric equalizer: up to EQ_MAX_FILTERS filters for the left and for
  the right channel, in series, and a preamp. A filter is a peak, a low or
  high shelf, a low or high pass or a notch, given by its frequency, its gain
  and its Q. The coefficients are those of the Audio EQ Cookbook (R.
  Bristow-Johnson) with alpha = sin(w0) / (2 Q), calculated for the stream's
  sample rate, in double precision.

  What is left out. A filter that is switched off, a peak or shelf of 0 dB,
  and a filter whose frequency lies at or above 49 % of the sample rate are
  not in the chain at that rate: such a filter cannot be made there, and
  moving it down would correct the wrong frequencies.

  A change while music plays. The filters in use go on, the new ones start
  beside them on the same samples, and over EQ_FADE_MS the output moves from
  the old set to the new one along an eased line - whatever the two sets
  hold, so one profile may follow a quite different one, and "off" is a set
  that does nothing. A change that comes during such a move waits for its
  end and then moves in its turn. A change made before any sample went
  through, or after Reset, arrives at once.

  Crossfeed, for headphones. A profile may ask for it in one of three
  strengths. Part of the difference between the channels, low-passed, goes
  from each channel into the other:  d = lowpass(R - L) x g,  L' = L + d,
  R' = R - d  (one first-order low-pass at the strength's frequency, g from
  its level: the crossed part of a sound that is on one side only lies that
  many dB below its direct part at low frequencies). What both channels
  share is not touched - a sound in the middle, and a file of one channel,
  come out as they went in, and L' + R' is always L + R. It works behind
  the filters, on both channels of a frame; a caller that hands over one
  channel alone (SampleL, SampleR, ProcessMono) gets none. A sound that
  jumps from one side to the other can come out up to 2 g above the input
  for a moment (at most +4.9 dB with the strongest setting).

  With a profile that does nothing and no move in work, IsActive is False and
  the samples are not touched: bit for bit what came in.
  =============================================================================}

interface

uses
  Classes, SysUtils, Math;

const
  EQ_MAX_FILTERS = 20;
  EQ_FADE_MS     = 40;

  EQ_MIN_HZ      = 10.0;
  EQ_MAX_HZ      = 40000.0;
  EQ_MAX_GAIN_DB = 30.0;
  EQ_MIN_Q       = 0.05;
  EQ_MAX_Q       = 100.0;
  EQ_MIN_PREAMP_DB = -30.0;
  EQ_MAX_PREAMP_DB = 12.0;
  { the share of the sample rate a filter's frequency must stay below }
  EQ_RATE_SHARE  = 0.49;
  { the Q a shelf and a low or high pass may have: above it they ring far
    above their own gain }
  EQ_MAX_SHELF_Q = 3.0;
  EQ_MAX_PASS_Q  = 10.0;
  { the most a profile may raise the level anywhere, preamp and what its
    crossfeed can add included: what the automatic headroom can take off
    again }
  EQ_MAX_BOOST_DB = 24.0;
  { Q of a filter that names none: 1 / sqrt 2 }
  EQ_DEFAULT_Q   = 0.7071067811865475;

  { crossfeed: the strengths a profile may ask for }
  EQ_XFEED_OFF    = 0;
  EQ_XFEED_LIGHT  = 1;
  EQ_XFEED_MEDIUM = 2;
  EQ_XFEED_STRONG = 3;
  { the low-pass frequency of each strength, and how far the crossed part
    lies below the direct part at low frequencies }
  EQ_XFEED_HZ: array[EQ_XFEED_OFF..EQ_XFEED_STRONG] of Double = (0.0, 650.0, 700.0, 700.0);
  EQ_XFEED_DB: array[EQ_XFEED_OFF..EQ_XFEED_STRONG] of Double = (0.0, 9.5, 6.0, 4.5);

type
  TEqKind = (ekPeak, ekLowShelf, ekHighShelf, ekLowPass, ekHighPass, ekNotch);

  TEqFilter = record
    Kind: TEqKind;
    Enabled: Boolean;
    Hz, GainDB, Q: Double;
  end;

  TEqSide = record
    Count: Integer;
    Filters: array[0..EQ_MAX_FILTERS - 1] of TEqFilter;
  end;

  { A cleared record is a profile that does nothing. With Split off, Left
    holds the filters of both channels and Right is not looked at. }
  TEqProfile = record
    PreampDB: Double;
    Split: Boolean;
    Left, Right: TEqSide;
    Crossfeed: Integer;   // EQ_XFEED_*
  end;

  TEqBiquad = record
    b0, b1, b2, a1, a2: Double;
    s1, s2: Double;
  end;

  TEqBiquads = array[0..EQ_MAX_FILTERS - 1] of TEqBiquad;

  { the filters of a profile as they run at one sample rate }
  TEqFilters = array[0..EQ_MAX_FILTERS - 1] of TEqFilter;

  TEqBank = record
    NL, NR: Integer;
    L, R: TEqBiquads;
    FL, FR: TEqFilters;   // the filter each biquad was made from
    Gain: Double;
    Unity: Boolean;       // no filter, a gain of 1 and no crossfeed
    Flat: Boolean;        // no filter and a gain of 1 (the crossfeed aside)
    { crossfeed: y = Xb d + Xs,  Xs = Xb d + Xa y  for d = R - L }
    XOn: Boolean;
    Xb, Xa, Xs: Double;
  end;

  { everything that changes while samples run through (SaveState) }
  TEqSnapshot = record
    Cur, Old: TEqBank;
    FadeLen, FadePos: Integer;
    Waiting: Boolean;
    Built: TEqProfile;
    BuiltOn: Boolean;
  end;

  { TParamEq }
  TParamEq = class
  private
    FRate: Integer;
    FWant: TEqProfile;      // the profile asked for
    FWantOn: Boolean;
    FBuilt: TEqProfile;     // the profile FCur was made from
    FBuiltOn: Boolean;
    FCur, FOld: TEqBank;
    FFadeLen, FFadePos: Integer;
    FWaiting: Boolean;      // FWant differs from FBuilt and waits for the move's end
    FHot: Boolean;
    FNotTwo: Boolean;       // the caller hands over other than two channels
    procedure Snap;
    procedure StartMove;
    procedure MoveEnded;
  public
    constructor Create;
    { the stream's rate: the filters are made anew, their memory is empty }
    procedure SetSampleRate(ARate: Integer);
    { the profile to play, and whether the equalizer is on at all }
    procedure SetProfile(const AProfile: TEqProfile; AOn: Boolean);
    { empty memory, no move in work: after a seek }
    procedure Reset;
    { after a block of samples: from now on a change moves in }
    procedure MarkPlayed; inline;
    { the number of channels the caller hands over: with any other number
      than two the crossfeed has nothing to cross, and a profile that has
      only crossfeed is not active (two until told otherwise) }
    procedure SetChannels(AChannels: Integer); inline;
    { False: the samples need not be handed over }
    function IsActive: Boolean; inline;
    function Moving: Boolean; inline;
    procedure ProcessStereo(var L, R: Double);
    procedure ProcessMono(var V: Double);
    { For a caller that hands the channels over one sample at a time and
      counts the frames itself: SampleL / SampleR leave a move where it is,
      Advance takes it on by the frames that went through. While Moving at
      most MoveChunk frames may go through before Advance is called. (The
      scale of the samples does not matter.) }
    { Both channels of one frame at once: the filters as SampleL and SampleR
      run them (the two channels side by side in one register where the CPU
      code is in use, SetEqSimd), then the crossfeed. SampleL, SampleR and
      ProcessMono hand over one channel and get no crossfeed: a loop of two
      channels must use SamplePair (or ProcessStereo). }
    procedure SamplePair(var L, R: Double);
    function SampleL(V: Double): Double;
    function SampleR(V: Double): Double;
    function MoveChunk: Integer; inline;
    procedure Advance(AFrames: Integer);
    { ends a move at once, for a caller that cannot count frames }
    procedure FinishMove;
    { interleaved doubles, one or two channels }
    procedure ProcessBlock(ABuf: PDouble; AFrames, AChannels: Integer);
    { The filters' memory and a move in work, to run samples through and
      then put everything back as if nothing had been processed. The profile
      asked for is not part of it. }
    procedure SaveState(out AState: TEqSnapshot);
    procedure RestoreState(const AState: TEqSnapshot);
    property SampleRate: Integer read FRate;
  end;

{ a profile that does nothing }
{ The inner loop of two channels: 'sse2' (both channels in one register),
  'pascal', or 'auto' (sse2 where the program is built for it). Both give
  the same samples, bit for bit. For tests and measurements. }
procedure SetEqSimd(const AName: string);
function EqSimdName: string;

function EqFlatProfile: TEqProfile;
{ one filter with the usual Q }
function EqFilter(AKind: TEqKind; AHz, AGainDB: Double; AQ: Double = EQ_DEFAULT_Q): TEqFilter;
{ adds a filter to a side; False when the side is full }
function EqAdd(var ASide: TEqSide; const AFilter: TEqFilter): Boolean;
{ the filters of one channel (the left ones for both without Split) }
function EqSideOf(const AProfile: TEqProfile; ARight: Boolean): TEqSide;
{ Brings every value into its range (a count, a frequency, a gain, a Q, the
  preamp; a number that is none becomes the plain value). True when
  something had to be changed. }
function EqSanitize(var AProfile: TEqProfile): Boolean;
{ the most Q a filter of this kind may have }
function EqMaxQ(AKind: TEqKind): Double;
function EqSameProfile(const A, B: TEqProfile): Boolean;
function EqSameSide(const A, B: TEqSide): Boolean;
{ whether this filter is in the chain at this sample rate }
function EqFilterWorks(const AFilter: TEqFilter; ARate: Integer): Boolean;
{ how many filters of the profile change the sound at this rate (both
  sides with Split): switched on, not at 0 dB, within the rate's reach }
function EqWorkingFilters(const AProfile: TEqProfile; ARate: Integer): Integer;
{ how many filters of the profile are switched on (both sides with Split) }
function EqFilterCount(const AProfile: TEqProfile): Integer;
{ the highest point of the profile's curve on either channel, the preamp
  included, in dB (at 48 kHz, 10 Hz .. 20 kHz and at every filter's own
  frequency) }
function EqMaxBoostDB(const AProfile: TEqProfile): Double;
{ True when the profile changes nothing at this rate }
function EqDoesNothing(const AProfile: TEqProfile; ARate: Integer): Boolean;
{ What the equalizer does to a tone of AFreq Hz on that channel, in dB, from
  the coefficients it uses at that rate; the preamp counts when asked for. }
function EqResponseDB(const AProfile: TEqProfile; ARight: Boolean; ARate: Integer; AFreq: Double;
  AWithPreamp: Boolean = True): Double;
{ What crossfeed of that strength does to a tone of AFreq Hz that is on one
  channel only, in dB, from the coefficients used at that rate: its level
  on the other channel (ACrossed) or on its own. 0 where there is none. }
function EqCrossfeedDB(ALevel, ARate: Integer; AFreq: Double; ACrossed: Boolean): Double;
{ whether crossfeed of that strength works at that rate }
function EqCrossfeedWorks(ALevel, ARate: Integer): Boolean;
{ The most crossfeed of that strength can raise a peak, in dB: a sound that
  jumps from one side to the other, 20 log10 (1 + 2 g). EqSanitize counts it
  against EQ_MAX_BOOST_DB. 0 for none. }
function EqCrossfeedRiseDB(ALevel: Integer): Double;
{ The strength that changes the sound of a stream of AChannels channels at
  ARate (0 = not known yet): none for other than two channels or where the
  strength does not work. For what a display names. }
function EqCrossfeedFor(ALevel, ARate, AChannels: Integer): Integer;

implementation

const
  ANTI_DENORMAL = 1.0e-20;

function EqFlatProfile: TEqProfile;
begin
  Result := Default(TEqProfile);
end;

function EqFilter(AKind: TEqKind; AHz, AGainDB: Double; AQ: Double): TEqFilter;
begin
  Result := Default(TEqFilter);
  Result.Kind := AKind;
  Result.Enabled := True;
  Result.Hz := AHz;
  Result.GainDB := AGainDB;
  Result.Q := AQ;
end;

function EqAdd(var ASide: TEqSide; const AFilter: TEqFilter): Boolean;
begin
  Result := (ASide.Count >= 0) and (ASide.Count < EQ_MAX_FILTERS);
  if not Result then Exit;
  ASide.Filters[ASide.Count] := AFilter;
  Inc(ASide.Count);
end;

function EqSideOf(const AProfile: TEqProfile; ARight: Boolean): TEqSide;
begin
  if ARight and AProfile.Split then Result := AProfile.Right
  else Result := AProfile.Left;
end;

function IsNumber(V: Double): Boolean; inline;
begin
  Result := not (IsNan(V) or IsInfinite(V));
end;

function Fit(var V: Double; ALow, AHigh, APlain: Double): Boolean;
var
  N: Double;
begin
  { no comparison with a value that is no number: it raises }
  if not IsNumber(V) then
  begin
    V := APlain;
    Exit(True);
  end;
  if V < ALow then N := ALow
  else if V > AHigh then N := AHigh
  else N := V;
  Result := not (N = V);
  V := N;
end;

function SanitizeSide(var ASide: TEqSide): Boolean;
var
  I: Integer;
begin
  Result := False;
  if ASide.Count < 0 then begin ASide.Count := 0; Result := True; end;
  if ASide.Count > EQ_MAX_FILTERS then begin ASide.Count := EQ_MAX_FILTERS; Result := True; end;
  for I := 0 to ASide.Count - 1 do
  begin
    if (Ord(ASide.Filters[I].Kind) < Ord(Low(TEqKind))) or (Ord(ASide.Filters[I].Kind) > Ord(High(TEqKind))) then
    begin
      ASide.Filters[I].Kind := ekPeak;
      ASide.Filters[I].Enabled := False;
      Result := True;
    end;
    if Fit(ASide.Filters[I].Hz, EQ_MIN_HZ, EQ_MAX_HZ, 1000.0) then Result := True;
    if Fit(ASide.Filters[I].GainDB, -EQ_MAX_GAIN_DB, EQ_MAX_GAIN_DB, 0.0) then Result := True;
    if Fit(ASide.Filters[I].Q, EQ_MIN_Q, EqMaxQ(ASide.Filters[I].Kind), EQ_DEFAULT_Q) then Result := True;
  end;
end;

{ every value in its range (cheap: what the play thread may call) }
function SanitizeRanges(var AProfile: TEqProfile): Boolean;
begin
  Result := Fit(AProfile.PreampDB, EQ_MIN_PREAMP_DB, EQ_MAX_PREAMP_DB, 0.0);
  if (AProfile.Crossfeed < EQ_XFEED_OFF) or (AProfile.Crossfeed > EQ_XFEED_STRONG) then
  begin
    AProfile.Crossfeed := EQ_XFEED_OFF;
    Result := True;
  end;
  if SanitizeSide(AProfile.Left) then Result := True;
  if SanitizeSide(AProfile.Right) then Result := True;
end;

function EqCrossfeedRiseDB(ALevel: Integer): Double;
var
  X: Double;
begin
  if (ALevel <= EQ_XFEED_OFF) or (ALevel > EQ_XFEED_STRONG) then Exit(0.0);
  X := Power(10.0, -EQ_XFEED_DB[ALevel] / 20.0);
  Result := 20.0 * Log10(1.0 + 2.0 * X / (1.0 + X));
end;

function EqSanitize(var AProfile: TEqProfile): Boolean;
var
  B, K, Rise, Limit: Double;
  I, N: Integer;
begin
  Result := SanitizeRanges(AProfile);
  { more than the automatic headroom can take off: the preamp comes down.
    What the crossfeed can add to a peak counts too. }
  Rise := EqCrossfeedRiseDB(AProfile.Crossfeed);
  Limit := EQ_MAX_BOOST_DB - Rise;
  B := EqMaxBoostDB(AProfile);
  if B > Limit + 0.005 then
  begin
    AProfile.PreampDB := Max(EQ_MIN_PREAMP_DB, AProfile.PreampDB - (B - Limit));
    Result := True;
    { the preamp at its lowest and still too much: the gains come down too,
      all by the same share (the curve keeps its shape) }
    for N := 1 to 20 do
    begin
      B := EqMaxBoostDB(AProfile);
      if B <= Limit + 0.005 then Break;
      K := (Limit - AProfile.PreampDB) / (B - AProfile.PreampDB);
      for I := 0 to AProfile.Left.Count - 1 do
        AProfile.Left.Filters[I].GainDB := AProfile.Left.Filters[I].GainDB * K;
      for I := 0 to AProfile.Right.Count - 1 do
        AProfile.Right.Filters[I].GainDB := AProfile.Right.Filters[I].GainDB * K;
    end;
  end;
end;

function EqMaxQ(AKind: TEqKind): Double;
begin
  case AKind of
    ekLowShelf, ekHighShelf: Result := EQ_MAX_SHELF_Q;
    ekLowPass, ekHighPass: Result := EQ_MAX_PASS_Q;
  else
    Result := EQ_MAX_Q;
  end;
end;

function SameFilter(const A, B: TEqFilter): Boolean;
begin
  Result := (A.Kind = B.Kind) and (A.Enabled = B.Enabled) and (A.Hz = B.Hz) and
    (A.GainDB = B.GainDB) and (A.Q = B.Q);
end;

function EqSameSide(const A, B: TEqSide): Boolean;
var
  I: Integer;
begin
  if A.Count <> B.Count then Exit(False);
  for I := 0 to Min(A.Count, EQ_MAX_FILTERS) - 1 do
    if not SameFilter(A.Filters[I], B.Filters[I]) then Exit(False);
  Result := True;
end;

function EqSameProfile(const A, B: TEqProfile): Boolean;
begin
  Result := (A.PreampDB = B.PreampDB) and (A.Split = B.Split) and (A.Crossfeed = B.Crossfeed) and
    EqSameSide(A.Left, B.Left);
  if Result and A.Split then Result := EqSameSide(A.Right, B.Right);
end;

function EqFilterWorks(const AFilter: TEqFilter; ARate: Integer): Boolean;
begin
  Result := False;
  if (ARate <= 0) or (not AFilter.Enabled) then Exit;
  if not (IsNumber(AFilter.Hz) and IsNumber(AFilter.GainDB) and IsNumber(AFilter.Q)) then Exit;
  if (AFilter.Hz < EQ_MIN_HZ) or (AFilter.Q < EQ_MIN_Q) then Exit;
  if AFilter.Hz >= ARate * EQ_RATE_SHARE then Exit;
  if (AFilter.Kind in [ekPeak, ekLowShelf, ekHighShelf]) and (AFilter.GainDB = 0.0) then Exit;
  Result := True;
end;

{ the coefficients of one filter that works at this rate }
procedure MakeBiquad(out B: TEqBiquad; const F: TEqFilter; ARate: Integer);
var
  A, W0, SinW, CosW, Alpha, Root, Ap1, Am1: Double;
  b0, b1, b2, a0, a1, a2, Inv, G, Q: Double;
begin
  G := F.GainDB;
  if G > EQ_MAX_GAIN_DB then G := EQ_MAX_GAIN_DB
  else if G < -EQ_MAX_GAIN_DB then G := -EQ_MAX_GAIN_DB;
  Q := F.Q;
  if Q > EQ_MAX_Q then Q := EQ_MAX_Q;
  A := Power(10.0, G / 40.0);
  W0 := 2.0 * Pi * F.Hz / ARate;
  SinCos(W0, SinW, CosW);
  Alpha := SinW / (2.0 * Q);
  b0 := 1.0; b1 := 0.0; b2 := 0.0;
  a0 := 1.0; a1 := 0.0; a2 := 0.0;
  case F.Kind of
    ekPeak:
      begin
        b0 := 1.0 + Alpha * A;
        b1 := -2.0 * CosW;
        b2 := 1.0 - Alpha * A;
        a0 := 1.0 + Alpha / A;
        a1 := b1;
        a2 := 1.0 - Alpha / A;
      end;
    ekLowShelf:
      begin
        Root := 2.0 * Sqrt(A) * Alpha;
        Ap1 := A + 1.0;
        Am1 := A - 1.0;
        b0 := A * (Ap1 - Am1 * CosW + Root);
        b1 := 2.0 * A * (Am1 - Ap1 * CosW);
        b2 := A * (Ap1 - Am1 * CosW - Root);
        a0 := Ap1 + Am1 * CosW + Root;
        a1 := -2.0 * (Am1 + Ap1 * CosW);
        a2 := Ap1 + Am1 * CosW - Root;
      end;
    ekHighShelf:
      begin
        Root := 2.0 * Sqrt(A) * Alpha;
        Ap1 := A + 1.0;
        Am1 := A - 1.0;
        b0 := A * (Ap1 + Am1 * CosW + Root);
        b1 := -2.0 * A * (Am1 + Ap1 * CosW);
        b2 := A * (Ap1 + Am1 * CosW - Root);
        a0 := Ap1 - Am1 * CosW + Root;
        a1 := 2.0 * (Am1 - Ap1 * CosW);
        a2 := Ap1 - Am1 * CosW - Root;
      end;
    ekLowPass:
      begin
        b1 := 1.0 - CosW;
        b0 := b1 * 0.5;
        b2 := b0;
        a0 := 1.0 + Alpha;
        a1 := -2.0 * CosW;
        a2 := 1.0 - Alpha;
      end;
    ekHighPass:
      begin
        b0 := (1.0 + CosW) * 0.5;
        b1 := -(1.0 + CosW);
        b2 := b0;
        a0 := 1.0 + Alpha;
        a1 := -2.0 * CosW;
        a2 := 1.0 - Alpha;
      end;
    ekNotch:
      begin
        b0 := 1.0;
        b1 := -2.0 * CosW;
        b2 := 1.0;
        a0 := 1.0 + Alpha;
        a1 := b1;
        a2 := 1.0 - Alpha;
      end;
  end;
  Inv := 1.0 / a0;
  B.b0 := b0 * Inv;
  B.b1 := b1 * Inv;
  B.b2 := b2 * Inv;
  B.a1 := a1 * Inv;
  B.a2 := a2 * Inv;
  B.s1 := 0.0;
  B.s2 := 0.0;
end;

function EqCrossfeedFor(ALevel, ARate, AChannels: Integer): Integer;
begin
  Result := EQ_XFEED_OFF;
  if (ALevel <= EQ_XFEED_OFF) or (ALevel > EQ_XFEED_STRONG) then Exit;
  if (AChannels > 0) and (AChannels <> 2) then Exit;
  if (ARate > 0) and not EqCrossfeedWorks(ALevel, ARate) then Exit;
  Result := ALevel;
end;

function EqCrossfeedWorks(ALevel, ARate: Integer): Boolean;
begin
  Result := (ALevel > EQ_XFEED_OFF) and (ALevel <= EQ_XFEED_STRONG) and (ARate > 0) and
    (EQ_XFEED_HZ[ALevel] < ARate * EQ_RATE_SHARE);
end;

{ The crossfeed low-pass of a strength at a rate: a first-order low-pass
  (bilinear), times the share g of the difference that crosses. With x = the
  level of the crossed part against the direct part, g = x / (1 + x). }
procedure MakeCrossfeed(ALevel, ARate: Integer; out Xb, Xa: Double);
var
  K, X: Double;
begin
  K := Tan(Pi * EQ_XFEED_HZ[ALevel] / ARate);
  X := Power(10.0, -EQ_XFEED_DB[ALevel] / 20.0);
  Xb := (X / (1.0 + X)) * (K / (1.0 + K));
  Xa := (1.0 - K) / (1.0 + K);
end;

{ the filters of a profile at a rate, with empty memory }
procedure MakeBank(out ABank: TEqBank; const AProfile: TEqProfile; AOn: Boolean; ARate: Integer);
var
  Side: TEqSide;
  I: Integer;
  P: Double;
begin
  ABank := Default(TEqBank);
  ABank.Gain := 1.0;
  ABank.Unity := True;
  ABank.Flat := True;
  if (not AOn) or (ARate <= 0) then Exit;
  Side := AProfile.Left;
  for I := 0 to Min(Side.Count, EQ_MAX_FILTERS) - 1 do
    if EqFilterWorks(Side.Filters[I], ARate) then
    begin
      MakeBiquad(ABank.L[ABank.NL], Side.Filters[I], ARate);
      ABank.FL[ABank.NL] := Side.Filters[I];
      Inc(ABank.NL);
    end;
  Side := EqSideOf(AProfile, True);
  for I := 0 to Min(Side.Count, EQ_MAX_FILTERS) - 1 do
    if EqFilterWorks(Side.Filters[I], ARate) then
    begin
      MakeBiquad(ABank.R[ABank.NR], Side.Filters[I], ARate);
      ABank.FR[ABank.NR] := Side.Filters[I];
      Inc(ABank.NR);
    end;
  P := AProfile.PreampDB;
  if not IsNumber(P) then P := 0.0;
  if P > EQ_MAX_PREAMP_DB then P := EQ_MAX_PREAMP_DB
  else if P < EQ_MIN_PREAMP_DB then P := EQ_MIN_PREAMP_DB;
  if P <> 0.0 then ABank.Gain := Power(10.0, P / 20.0);
  if EqCrossfeedWorks(AProfile.Crossfeed, ARate) then
  begin
    ABank.XOn := True;
    MakeCrossfeed(AProfile.Crossfeed, ARate, ABank.Xb, ABank.Xa);
  end;
  ABank.Flat := (ABank.NL = 0) and (ABank.NR = 0) and (ABank.Gain = 1.0);
  ABank.Unity := ABank.Flat and not ABank.XOn;
end;

function BiquadDB(const F: TEqBiquad; W: Double): Double; forward;

function EqMaxBoostDB(const AProfile: TEqProfile): Double;
const
  RATE = 48000;
  POINTS = 600;

  function SideMax(const ABank: TEqBank; ARight: Boolean): Double;
  var
    I, J, N: Integer;
    F, W, V: Double;
    Side: TEqSide;
  begin
    Result := -1.0e9;
    if ARight then N := ABank.NR else N := ABank.NL;
    Side := EqSideOf(AProfile, ARight);
    for I := 0 to POINTS + Side.Count - 1 do
    begin
      if I < POINTS then F := 10.0 * Power(2000.0, I / (POINTS - 1))
      else F := Side.Filters[I - POINTS].Hz;
      if (F < 10.0) or (F >= RATE * 0.5) then Continue;
      W := 2.0 * Pi * F / RATE;
      V := 0.0;
      for J := 0 to N - 1 do
        if ARight then V := V + BiquadDB(ABank.R[J], W) else V := V + BiquadDB(ABank.L[J], W);
      if V > Result then Result := V;
    end;
    Result := Result + 20.0 * Log10(ABank.Gain);
  end;

var
  P: TEqProfile;
  B: TEqBank;
begin
  P := AProfile;
  SanitizeRanges(P);
  MakeBank(B, P, True, RATE);
  Result := SideMax(B, False);
  if P.Split then Result := Max(Result, SideMax(B, True));
end;

function EqWorkingFilters(const AProfile: TEqProfile; ARate: Integer): Integer;
var
  P: TEqProfile;
  I: Integer;
begin
  Result := 0;
  P := AProfile;
  SanitizeRanges(P);
  for I := 0 to P.Left.Count - 1 do
    if EqFilterWorks(P.Left.Filters[I], ARate) then Inc(Result);
  if P.Split then
    for I := 0 to P.Right.Count - 1 do
      if EqFilterWorks(P.Right.Filters[I], ARate) then Inc(Result);
end;

function EqFilterCount(const AProfile: TEqProfile): Integer;

  function OfSide(const S: TEqSide): Integer;
  var
    I: Integer;
  begin
    Result := 0;
    for I := 0 to Min(S.Count, EQ_MAX_FILTERS) - 1 do
      if S.Filters[I].Enabled then Inc(Result);
  end;

begin
  Result := OfSide(AProfile.Left);
  if AProfile.Split then Inc(Result, OfSide(AProfile.Right));
end;

function EqDoesNothing(const AProfile: TEqProfile; ARate: Integer): Boolean;
var
  B: TEqBank;
begin
  MakeBank(B, AProfile, True, ARate);
  Result := B.Unity;
end;

{ |H| of one filter at the angle W (radians per sample), in dB }
function BiquadDB(const F: TEqBiquad; W: Double): Double;
var
  C1, S1, C2, S2, NumRe, NumIm, DenRe, DenIm, Num, Den: Double;
begin
  SinCos(W, S1, C1);
  SinCos(2.0 * W, S2, C2);
  NumRe := F.b0 + F.b1 * C1 + F.b2 * C2;
  NumIm := -(F.b1 * S1 + F.b2 * S2);
  DenRe := 1.0 + F.a1 * C1 + F.a2 * C2;
  DenIm := -(F.a1 * S1 + F.a2 * S2);
  Num := NumRe * NumRe + NumIm * NumIm;
  Den := DenRe * DenRe + DenIm * DenIm;
  if Den <= 0.0 then Exit(0.0);
  { a notch at its own frequency: nothing comes through }
  if Num <= 1.0e-30 then Exit(-300.0);
  Result := 10.0 * Log10(Num / Den);
end;

function EqResponseDB(const AProfile: TEqProfile; ARight: Boolean; ARate: Integer; AFreq: Double;
  AWithPreamp: Boolean): Double;
var
  B: TEqBank;
  P: TEqProfile;
  W: Double;
  I: Integer;
begin
  Result := 0.0;
  if (ARate <= 0) or (AFreq <= 0.0) or (AFreq >= ARate * 0.5) then Exit;
  { (a value out of range as the equalizer brings it in) }
  P := AProfile;
  SanitizeRanges(P);
  MakeBank(B, P, True, ARate);
  W := 2.0 * Pi * AFreq / ARate;
  if ARight then
    for I := 0 to B.NR - 1 do Result := Result + BiquadDB(B.R[I], W)
  else
    for I := 0 to B.NL - 1 do Result := Result + BiquadDB(B.L[I], W);
  if AWithPreamp then Result := Result + 20.0 * Log10(B.Gain);
end;

function EqCrossfeedDB(ALevel, ARate: Integer; AFreq: Double; ACrossed: Boolean): Double;
var
  Xb, Xa, W, C1, S1, NumRe, NumIm, DenRe, DenIm, Den, Re, Im, M: Double;
begin
  Result := 0.0;
  if (AFreq <= 0.0) or (AFreq >= ARate * 0.5) then Exit;
  if not EqCrossfeedWorks(ALevel, ARate) then
  begin
    if ACrossed then Result := -300.0;
    Exit;
  end;
  MakeCrossfeed(ALevel, ARate, Xb, Xa);
  W := 2.0 * Pi * AFreq / ARate;
  SinCos(W, S1, C1);
  { C = Xb (1 + z^-1) / (1 - Xa z^-1) at z = e^jW }
  NumRe := Xb * (1.0 + C1);
  NumIm := -Xb * S1;
  DenRe := 1.0 - Xa * C1;
  DenIm := Xa * S1;
  Den := DenRe * DenRe + DenIm * DenIm;
  Re := (NumRe * DenRe + NumIm * DenIm) / Den;
  Im := (NumIm * DenRe - NumRe * DenIm) / Den;
  { the channel itself keeps 1 - C }
  if not ACrossed then
  begin
    Re := 1.0 - Re;
    Im := -Im;
  end;
  M := Re * Re + Im * Im;
  if M <= 1.0e-30 then Exit(-300.0);
  Result := 10.0 * Log10(M);
end;

{ ---- the samples ---- }

{ one sample through the filters of one channel (Direct Form II Transposed) }
function RunSide(var AFilters: TEqBiquads; ACount: Integer; AIn: Double): Double; inline;
var
  I: Integer;
  V, Y: Double;
begin
  V := AIn;
  for I := 0 to ACount - 1 do
  begin
    Y := AFilters[I].b0 * V + AFilters[I].s1;
    AFilters[I].s1 := AFilters[I].b1 * V - AFilters[I].a1 * Y + AFilters[I].s2;
    AFilters[I].s2 := AFilters[I].b2 * V - AFilters[I].a2 * Y + ANTI_DENORMAL;
    V := Y;
  end;
  Result := V;
end;

{ the filters AFrom .. ACount - 1 of one channel }
function RunSideFrom(var AFilters: TEqBiquads; AFrom, ACount: Integer; AIn: Double): Double; inline;
var
  I: Integer;
  V, Y: Double;
begin
  V := AIn;
  for I := AFrom to ACount - 1 do
  begin
    Y := AFilters[I].b0 * V + AFilters[I].s1;
    AFilters[I].s1 := AFilters[I].b1 * V - AFilters[I].a1 * Y + AFilters[I].s2;
    AFilters[I].s2 := AFilters[I].b2 * V - AFilters[I].a2 * Y + ANTI_DENORMAL;
    V := Y;
  end;
  Result := V;
end;

{$IFDEF CPUX86_64}
{$IF SizeOf(TEqBiquad) <> 56}{$ERROR RunTwoSse2 is written for the seven doubles of TEqBiquad}{$ENDIF}
type
  TEqPair = array[0..1] of Double;

const
  ANTI_PAIR: TEqPair = (ANTI_DENORMAL, ANTI_DENORMAL);

{ ACount filters of the left channel (APL) and of the right one (APR) for
  one frame, AV = its two samples: left in the low half of each register,
  right in the high half. Every operation is the Pascal loop's, in its
  order (no fused multiply-add), so the samples are the same bits.
  rcx = APL, rdx = APR, r8 = ACount, r9 = AV. }
procedure RunTwoSse2(APL, APR: Pointer; ACount: PtrInt; AV: Pointer); assembler; nostackframe;
asm
  movupd xmm0, [r9]
  movupd xmm4, [rip + ANTI_PAIR]
  test r8, r8
  jle @done
@next:
  movsd xmm1, [rcx]            // b0
  movhpd xmm1, [rdx]
  mulpd xmm1, xmm0
  movsd xmm5, [rcx + 40]       // s1
  movhpd xmm5, [rdx + 40]
  addpd xmm1, xmm5             // Y
  movsd xmm2, [rcx + 8]        // b1
  movhpd xmm2, [rdx + 8]
  mulpd xmm2, xmm0
  movsd xmm3, [rcx + 24]       // a1
  movhpd xmm3, [rdx + 24]
  mulpd xmm3, xmm1
  subpd xmm2, xmm3
  movsd xmm5, [rcx + 48]       // s2
  movhpd xmm5, [rdx + 48]
  addpd xmm2, xmm5
  movsd [rcx + 40], xmm2       // s1
  movhpd [rdx + 40], xmm2
  movsd xmm2, [rcx + 16]       // b2
  movhpd xmm2, [rdx + 16]
  mulpd xmm2, xmm0
  movsd xmm3, [rcx + 32]       // a2
  movhpd xmm3, [rdx + 32]
  mulpd xmm3, xmm1
  subpd xmm2, xmm3
  addpd xmm2, xmm4
  movsd [rcx + 48], xmm2       // s2
  movhpd [rdx + 48], xmm2
  movapd xmm0, xmm1
  add rcx, 56
  add rdx, 56
  dec r8
  jnz @next
@done:
  movupd [r9], xmm0
end;
{$ENDIF}

var
  GEqSse2: Boolean = {$IFDEF CPUX86_64}True{$ELSE}False{$ENDIF};

procedure SetEqSimd(const AName: string);
begin
  {$IFDEF CPUX86_64}
  GEqSse2 := not SameText(AName, 'pascal');
  {$ELSE}
  GEqSse2 := False;
  {$ENDIF}
end;

function EqSimdName: string;
begin
  if GEqSse2 then Result := 'sse2' else Result := 'pascal';
end;

{ Crossfeed for one frame. One sum per value, in this order, in Pascal for
  both inner loops: the samples are the same whichever loop ran the filters.
  Memory that has all but died away is set to nothing, so that two equal
  channels then come out bit for bit. }
procedure RunCrossfeed(var ABank: TEqBank; var L, R: Double); inline;
const
  SILENT = 1.0e-30;
var
  D, Y, S: Double;
begin
  D := R - L;
  Y := ABank.Xb * D + ABank.Xs;
  S := ABank.Xb * D + ABank.Xa * Y;
  if Abs(S) < SILENT then S := 0.0;
  ABank.Xs := S;
  L := L + Y;
  R := R - Y;
end;

{ one frame through both channels of a bank: the filters both channels have
  side by side, what one channel has more after them, then the crossfeed }
procedure RunFilters(var ABank: TEqBank; var L, R: Double); inline;
{$IFDEF CPUX86_64}
var
  N: Integer;
  V: TEqPair;
{$ENDIF}
begin
  {$IFDEF CPUX86_64}
  if GEqSse2 then
  begin
    N := ABank.NL;
    if ABank.NR < N then N := ABank.NR;
    V[0] := L;
    V[1] := R;
    if N > 0 then RunTwoSse2(@ABank.L[0], @ABank.R[0], N, @V[0]);
    L := RunSideFrom(ABank.L, N, ABank.NL, V[0]);
    R := RunSideFrom(ABank.R, N, ABank.NR, V[1]);
    Exit;
  end;
  {$ENDIF}
  L := RunSide(ABank.L, ABank.NL, L);
  R := RunSide(ABank.R, ABank.NR, R);
end;

procedure RunBank(var ABank: TEqBank; var L, R: Double); inline;
begin
  RunFilters(ABank, L, R);
  if ABank.XOn then RunCrossfeed(ABank, L, R);
end;

{ ---- TParamEq ---- }

constructor TParamEq.Create;
begin
  inherited Create;
  FWant := EqFlatProfile;
  FBuilt := EqFlatProfile;
  MakeBank(FCur, FBuilt, False, 0);
  FOld := FCur;
end;

procedure TParamEq.MarkPlayed; inline;
begin
  FHot := True;
end;

function TParamEq.Moving: Boolean; inline;
begin
  Result := FFadePos < FFadeLen;
end;

procedure TParamEq.SetChannels(AChannels: Integer); inline;
begin
  FNotTwo := AChannels <> 2;
end;

function TParamEq.IsActive: Boolean; inline;
begin
  Result := (FFadePos < FFadeLen) or (not FCur.Unity and not (FNotTwo and FCur.Flat));
end;

{ what is asked for, at once: no move (in work or waiting) }
procedure TParamEq.Snap;
begin
  FBuilt := FWant;
  FBuiltOn := FWantOn;
  MakeBank(FCur, FBuilt, FBuiltOn, FRate);
  FFadeLen := 0;
  FFadePos := 0;
  FWaiting := False;
end;

{ from the filters in use to those asked for }
{ A filter of the new set goes on with the memory of the same filter in the
  set in use - the very same one, or else the one of that kind at that
  frequency with that Q (its gain changed) - so a filter that needs long to
  settle (low and narrow) does not start again from nothing at every edit.
  Each filter of the set in use gives its memory once. }
procedure CarryMemory(var ANew: TEqBiquads; const ANewF: TEqFilters; ANewN: Integer;
  const AOld: TEqBiquads; const AOldF: TEqFilters; AOldN: Integer);
var
  Used: array[0..EQ_MAX_FILTERS - 1] of Boolean;
  I, J: Integer;

  function SameCoeffs(const A, B: TEqBiquad): Boolean;
  begin
    Result := (A.b0 = B.b0) and (A.b1 = B.b1) and (A.b2 = B.b2) and (A.a1 = B.a1) and (A.a2 = B.a2);
  end;

  function SameShape(const A, B: TEqFilter): Boolean;
  begin
    Result := (A.Kind = B.Kind) and (A.Hz = B.Hz) and (A.Q = B.Q);
  end;

begin
  FillChar(Used, SizeOf(Used), 0);
  for I := 0 to ANewN - 1 do
    for J := 0 to AOldN - 1 do
      if not Used[J] and SameCoeffs(ANew[I], AOld[J]) then
      begin
        ANew[I].s1 := AOld[J].s1;
        ANew[I].s2 := AOld[J].s2;
        Used[J] := True;
        Break;
      end;
  for I := 0 to ANewN - 1 do
    if (ANew[I].s1 = 0.0) and (ANew[I].s2 = 0.0) then
      for J := 0 to AOldN - 1 do
        if not Used[J] and SameShape(ANewF[I], AOldF[J]) then
        begin
          ANew[I].s1 := AOld[J].s1;
          ANew[I].s2 := AOld[J].s2;
          Used[J] := True;
          Break;
        end;
end;

procedure TParamEq.StartMove;
begin
  FOld := FCur;
  FBuilt := FWant;
  FBuiltOn := FWantOn;
  MakeBank(FCur, FBuilt, FBuiltOn, FRate);
  CarryMemory(FCur.L, FCur.FL, FCur.NL, FOld.L, FOld.FL, FOld.NL);
  CarryMemory(FCur.R, FCur.FR, FCur.NR, FOld.R, FOld.FR, FOld.NR);
  { (the crossfeed's low-pass starts empty: it has settled within a
    millisecond, long before the move ends) }
  FWaiting := False;
  FFadeLen := (Int64(FRate) * EQ_FADE_MS) div 1000;
  if FFadeLen < 1 then FFadeLen := 1;
  FFadePos := 0;
  { two sets that do nothing: there is nothing to move }
  if FOld.Unity and FCur.Unity then
  begin
    FFadeLen := 0;
    FFadePos := 0;
  end;
end;

procedure TParamEq.MoveEnded;
begin
  FFadeLen := 0;
  FFadePos := 0;
  if FWaiting then StartMove;
end;

procedure TParamEq.SetSampleRate(ARate: Integer);
begin
  if ARate < 0 then ARate := 0;
  FRate := ARate;
  FHot := False;
  Snap;
end;

procedure TParamEq.SetProfile(const AProfile: TEqProfile; AOn: Boolean);
begin
  { every value in its range: nothing below has to doubt a number }
  FWant := AProfile;
  SanitizeRanges(FWant);
  FWantOn := AOn;
  if (not FHot) or (FRate <= 0) then
  begin
    Snap;
    Exit;
  end;
  if Moving then
  begin
    { the move in work ends first; what is asked for last is what follows }
    FWaiting := not ((FWantOn = FBuiltOn) and EqSameProfile(FWant, FBuilt));
    Exit;
  end;
  if (FWantOn = FBuiltOn) and EqSameProfile(FWant, FBuilt) then Exit;
  StartMove;
end;

procedure TParamEq.Reset;
begin
  FHot := False;
  Snap;
end;

function TParamEq.MoveChunk: Integer; inline;
begin
  Result := 1;
end;

function TParamEq.SampleL(V: Double): Double;
var
  N, O, X, T: Double;
begin
  if FFadePos < FFadeLen then
  begin
    O := RunSide(FOld.L, FOld.NL, V) * FOld.Gain;
    N := RunSide(FCur.L, FCur.NL, V) * FCur.Gain;
    { eased: the move begins and ends without a bend }
    X := (FFadePos + 1) / FFadeLen;
    T := X * X * (3.0 - 2.0 * X);
    Exit(O + (N - O) * T);
  end;
  if FCur.Unity then Exit(V);
  Result := RunSide(FCur.L, FCur.NL, V) * FCur.Gain;
end;

function TParamEq.SampleR(V: Double): Double;
var
  N, O, X, T: Double;
begin
  if FFadePos < FFadeLen then
  begin
    O := RunSide(FOld.R, FOld.NR, V) * FOld.Gain;
    N := RunSide(FCur.R, FCur.NR, V) * FCur.Gain;
    X := (FFadePos + 1) / FFadeLen;
    T := X * X * (3.0 - 2.0 * X);
    Exit(O + (N - O) * T);
  end;
  if FCur.Unity then Exit(V);
  Result := RunSide(FCur.R, FCur.NR, V) * FCur.Gain;
end;

procedure TParamEq.SamplePair(var L, R: Double);
var
  OL, OR_, X, T: Double;
begin
  if FFadePos < FFadeLen then
  begin
    OL := L;
    OR_ := R;
    RunBank(FOld, OL, OR_);
    RunBank(FCur, L, R);
    OL := OL * FOld.Gain;
    OR_ := OR_ * FOld.Gain;
    L := L * FCur.Gain;
    R := R * FCur.Gain;
    X := (FFadePos + 1) / FFadeLen;
    T := X * X * (3.0 - 2.0 * X);
    L := OL + (L - OL) * T;
    R := OR_ + (R - OR_) * T;
    Exit;
  end;
  if FCur.Unity then Exit;
  RunBank(FCur, L, R);
  L := L * FCur.Gain;
  R := R * FCur.Gain;
end;

procedure TParamEq.Advance(AFrames: Integer);
begin
  if (AFrames <= 0) or (FFadePos >= FFadeLen) then Exit;
  Inc(FFadePos, AFrames);
  if FFadePos >= FFadeLen then MoveEnded;
end;

procedure TParamEq.FinishMove;
begin
  if FFadePos < FFadeLen then Snap;
end;

procedure TParamEq.ProcessStereo(var L, R: Double);
begin
  SamplePair(L, R);
  if FFadePos < FFadeLen then Advance(1);
end;

procedure TParamEq.ProcessMono(var V: Double);
begin
  V := SampleL(V);
  if FFadePos < FFadeLen then Advance(1);
end;

procedure TParamEq.ProcessBlock(ABuf: PDouble; AFrames, AChannels: Integer);
var
  I: Integer;
begin
  if (ABuf = nil) or (AFrames <= 0) then Exit;
  if AChannels = 1 then
    for I := 0 to AFrames - 1 do
    begin
      if not IsActive then Exit;
      ProcessMono(ABuf[I]);
    end
  else if AChannels = 2 then
    for I := 0 to AFrames - 1 do
    begin
      if not IsActive then Exit;
      ProcessStereo(ABuf[2 * I], ABuf[2 * I + 1]);
    end;
end;

procedure TParamEq.SaveState(out AState: TEqSnapshot);
begin
  AState.Cur := FCur;
  AState.Old := FOld;
  AState.FadeLen := FFadeLen;
  AState.FadePos := FFadePos;
  AState.Waiting := FWaiting;
  AState.Built := FBuilt;
  AState.BuiltOn := FBuiltOn;
end;

procedure TParamEq.RestoreState(const AState: TEqSnapshot);
begin
  FCur := AState.Cur;
  FOld := AState.Old;
  FFadeLen := AState.FadeLen;
  FFadePos := AState.FadePos;
  FWaiting := AState.Waiting;
  FBuilt := AState.Built;
  FBuiltOn := AState.BuiltOn;
end;

end.
