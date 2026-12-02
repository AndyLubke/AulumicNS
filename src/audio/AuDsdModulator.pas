unit AuDsdModulator;

{ ==============================================================================
  AulumicNS - AuDsdModulator
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  PCM to DSD: a delta-sigma modulator that turns samples at the DSD rate
  into one bit each, and the step that brings PCM at a part of that rate up
  to it.

  TDsdModulator - a single-bit modulator of odd order (3, 5 or 7): a chain
    of integrators whose weighted sum goes to the quantizer (feed-forward),
    the input also straight to the quantizer, so the signal passes unchanged
    and only the quantization error is shaped. Pairs of integrators are
    closed into resonators, which puts the zeros of the noise shaping ON the
    unit circle, spread over the audio band (the roots of the Legendre
    polynomial of the order: the least noise in the band for a given
    order). The poles are those of a Butterworth high-pass whose corner is
    chosen so that the shaping gain never exceeds AMaxGain (Lee's rule: a
    single-bit loop stays stable up to about 1.5). The weights follow from
    the poles by a linear solve (DesignDsdModulator).

  TPcmToDsd - one channel: linear interpolation by a whole factor from the
    PCM rate to the DSD rate, the level, the modulator, the bits packed
    eight to a byte with the first one in the lowest bit (as a DSF file
    stores them). The PCM must be band-limited far below its own rate
    (352.8 kHz for music up to 20 kHz), so that what a linear interpolation
    leaves of the images lies in the ultrasonic range, well below the
    modulator's own noise there.

  TPcmToDsdStereo - two channels. Each bit depends on the bit before it,
    so one channel cannot be spread over a vector; the two channels can:
    they sit side by side in the two halves of an SSE2 register and go
    through the loop together (AuDsdModulatorSse2.inc, order 5 and 7).
    Every operation is the one the Pascal loop does, in its order, so the
    bits are the same; SetDsdModSimd(False) takes the Pascal loop.

  A modulator of high order can be driven unstable by a loud signal: its
  states then grow without bound and the output is noise. A state beyond
  StateLimit resets the loop (counted in Resets); the caller keeps the level
  below the highest stable one, which the measurement finds.
  =============================================================================}

{$mode objfpc}{$H+}
{$asmmode intel}

interface

uses
  SysUtils, Math;

const
  DSD_MOD_MAX_ORDER = 7;

type
  TDsdModDesign = record
    Order: Integer;
    { the weight of each integrator in the quantizer's sum }
    A: array[0..DSD_MOD_MAX_ORDER - 1] of Double;
    { the feedback of each resonator (pair of integrators): 2 (1 - cos angle) }
    G: array[0..DSD_MOD_MAX_ORDER div 2 - 1] of Double;
    { the highest gain of the noise shaping that was reached }
    MaxGain: Double;
    { how far the realized loop is from the poles asked for (relative; a
      sound design is below 1e-6) }
    Error: Double;
  end;

  { TDsdModulator }

  TDsdModulator = class
  private
    FDesign: TDsdModDesign;
    FX: array[0..DSD_MOD_MAX_ORDER - 1] of Double;
    FDither: Double;
    FSeed: Cardinal;
    FStateLimit: Double;
    FResets: Integer;
    FMaxState: Double;
  public
    constructor Create(const ADesign: TDsdModDesign);
    procedure Reset;
    { goes on where AOther stands (the same design) }
    procedure CopyStateFrom(AOther: TDsdModulator);
    { ACount samples (-1 .. +1 is the full modulation) into ACount bits:
      ADst gets one byte per sample, 1 or 0 }
    procedure ProcessToBytes(ASrc: PDouble; ACount: Integer; ADst: PByte);
    { one sample; the bit: True = +1 }
    function Step(U: Double): Boolean; inline;
    { ABytes x 8 samples on a straight line that starts one step after AStart
      and rises by AInc a sample; a byte for every eight, the first bit in
      the lowest, ADstStride bytes apart }
    procedure Ramp(AStart, AInc: Double; ABytes: Integer; ADst: PByte; ADstStride: Integer);
    { triangular dither at the quantizer, as a part of its step (0 = none) }
    property Dither: Double read FDither write FDither;
    property StateLimit: Double read FStateLimit write FStateLimit;
    { how often the loop ran away and was reset }
    property Resets: Integer read FResets;
    { the largest state seen (to choose StateLimit) }
    property MaxState: Double read FMaxState;
    property Design: TDsdModDesign read FDesign;
  end;

  { TPcmToDsd }

  TPcmToDsd = class
  private
    FMod: TDsdModulator;
    FFactor: Integer;
    FLevel: Double;
    FPrev: Double;
  public
    { AFactor: DSD rate / PCM rate, a multiple of 8 }
    constructor Create(const ADesign: TDsdModDesign; AFactor: Integer; ALevel: Double);
    destructor Destroy; override;
    procedure Reset;
    { ACount PCM samples (-1 .. +1 = PCM full scale) with a step of AStride
      doubles between them; ADst gets ACount * AFactor div 8 bytes, with a
      step of ADstStride bytes, the first bit of each in the lowest bit }
    procedure Process(ASrc: PDouble; ACount, AStride: Integer; ADst: PByte; ADstStride: Integer);
    property Modulator: TDsdModulator read FMod;
    property Factor: Integer read FFactor;
    property Level: Double read FLevel;
  end;

  { TPcmToDsdStereo }

  TPcmToDsdStereo = class
  private
    FDesign: TDsdModDesign;
    FFactor: Integer;
    FLevel: Double;
    FPrev: array[0..1] of Double;
    FMono: array[0..1] of TDsdModulator;   // the Pascal loop
    FRaw: Pointer;                          // the assembler loop's block ...
    FBlock: PDouble;                        // ... from its first 16-byte boundary
    FAsm: Boolean;
    FResets: array[0..1] of Integer;
    FStateLimit: Double;
    function GetResets(AChannel: Integer): Integer;
  public
    constructor Create(const ADesign: TDsdModDesign; AFactor: Integer; ALevel: Double);
    destructor Destroy; override;
    procedure Reset;
    { goes on where AOther stands (the same design and factor): the next
      track of an album without a break }
    procedure CopyStateFrom(AOther: TPcmToDsdStereo);
    { AFrames frames of left, right (-1 .. +1 = PCM full scale); ADstL and
      ADstR each get AFrames * AFactor div 8 bytes }
    procedure Process(ASrc: PDouble; AFrames: Integer; ADstL, ADstR: PByte);
    property Resets[AChannel: Integer]: Integer read GetResets;
    { the assembler loop is in use }
    property Vectorized: Boolean read FAsm;
  end;

{ False: every TPcmToDsdStereo made from now on uses the Pascal loop (to
  compare the two) }
procedure SetDsdModSimd(AUse: Boolean);

{ a modulator of AOrder (3, 5 or 7) for ARate samples a second: the zeros  spread over 0 .. ABandHz, the shaping gain at most AMaxGain. False when no
  such design exists (an even order, a band beyond a quarter of the rate). }
function DesignDsdModulator(AOrder: Integer; ARate, ABandHz, AMaxGain: Double; out ADesign: TDsdModDesign): Boolean;

{ the gain of the noise shaping of ADesign at AFreq (of ARate): what is left
  of the quantization error there, as a factor }
function DsdModNoiseGain(const ADesign: TDsdModDesign; ARate, AFreq: Double): Double;

implementation

const
  { the roots of the Legendre polynomials of degree 3, 5 and 7 above zero }
  ZERO_3: array[0..0] of Double = (0.7745966692414834);
  ZERO_5: array[0..1] of Double = (0.5384693101056831, 0.9061798459386640);
  ZERO_7: array[0..2] of Double = (0.4058451513773972, 0.7415311855993945, 0.9491079123427585);

type
  TMat = array[0..DSD_MOD_MAX_ORDER - 1, 0..DSD_MOD_MAX_ORDER] of Double;
  TVec = array[0..DSD_MOD_MAX_ORDER - 1] of Double;

{ M x = last column, by elimination with row pivoting; False: singular }
function SolveLinear(var M: TMat; N: Integer; out X: TVec): Boolean;
var
  I, J, K, P: Integer;
  T, F: Double;
begin
  Result := False;
  X := Default(TVec);
  for I := 0 to N - 1 do
  begin
    P := I;
    for K := I + 1 to N - 1 do
      if Abs(M[K, I]) > Abs(M[P, I]) then P := K;
    if Abs(M[P, I]) < 1e-300 then Exit;
    if P <> I then
      for J := 0 to N do
      begin
        T := M[I, J]; M[I, J] := M[P, J]; M[P, J] := T;
      end;
    for K := I + 1 to N - 1 do
    begin
      F := M[K, I] / M[I, I];
      if F <> 0 then
        for J := I to N do M[K, J] := M[K, J] - F * M[I, J];
    end;
  end;
  for I := N - 1 downto 0 do
  begin
    T := M[I, N];
    for J := I + 1 to N - 1 do T := T - M[I, J] * X[J];
    X[I] := T / M[I, I];
  end;
  Result := True;
end;

{ the determinant of an N x N matrix (the left part of M), by elimination }
function Determinant(M: TMat; N: Integer): Double;
var
  I, J, K, P: Integer;
  T, F: Double;
begin
  Result := 1;
  for I := 0 to N - 1 do
  begin
    P := I;
    for K := I + 1 to N - 1 do
      if Abs(M[K, I]) > Abs(M[P, I]) then P := K;
    if M[P, I] = 0 then Exit(0);
    if P <> I then
    begin
      for J := 0 to N - 1 do
      begin
        T := M[I, J]; M[I, J] := M[P, J]; M[P, J] := T;
      end;
      Result := -Result;
    end;
    Result := Result * M[I, I];
    for K := I + 1 to N - 1 do
    begin
      F := M[K, I] / M[I, I];
      if F <> 0 then
        for J := I to N - 1 do M[K, J] := M[K, J] - F * M[I, J];
    end;
  end;
end;

{ the loop without its feedback: x[n + 1] = S x[n] + B d[n], d = input less
  output. Integrator 0 stands alone; each pair (2k + 1, 2k + 2) is a
  resonator fed by the integrator before it. }
procedure StateMatrix(const D: TDsdModDesign; out S: TMat);
var
  K, Ia, Ib, Src: Integer;
begin
  S := Default(TMat);
  S[0, 0] := 1;
  for K := 0 to D.Order div 2 - 1 do
  begin
    Ia := 2 * K + 1;
    Ib := Ia + 1;
    Src := Ia - 1;
    { a[n + 1] = a + src - g b;  b[n + 1] = b + a[n + 1] }
    S[Ia, Ia] := 1;
    S[Ia, Src] := 1;
    S[Ia, Ib] := -D.G[K];
    S[Ib, Ib] := 1 - D.G[K];
    S[Ib, Ia] := 1;
    S[Ib, Src] := 1;
  end;
end;

{ the product of (z - zero) over the zeros of the shaping, at a real z }
function ZeroPolyAt(const D: TDsdModDesign; Z: Double): Double;
var
  K: Integer;
begin
  Result := Z - 1;
  for K := 0 to D.Order div 2 - 1 do Result := Result * (Z * Z - (2 - D.G[K]) * Z + 1);
end;

type
  TPoles = record
    Re, Im: array[0..DSD_MOD_MAX_ORDER - 1] of Double;
  end;

{ the poles of a Butterworth high-pass of order N with the (warped) corner
  AOmega, in the z plane }
procedure ButterworthHighPass(N: Integer; AOmega: Double; out P: TPoles);
var
  K: Integer;
  Ang, Sr, Si, Den: Double;
begin
  P := Default(TPoles);
  for K := 0 to N - 1 do
  begin
    { the low-pass prototype's pole on the unit circle, left half plane;
      the high-pass has it at AOmega / s = AOmega x conj(s) }
    Ang := Pi * (2 * K + N + 1) / (2 * N);
    Sr := AOmega * Cos(Ang);
    Si := -AOmega * Sin(Ang);
    { z = (1 + s) / (1 - s) }
    Den := Sqr(1 - Sr) + Sqr(Si);
    P.Re[K] := ((1 + Sr) * (1 - Sr) - Si * Si) / Den;
    P.Im[K] := ((1 + Sr) * Si + Si * (1 - Sr)) / Den;
  end;
end;

{ the product of (z - pole) at a real z (the poles come in conjugate pairs,
  so the product is real) }
function PolePolyAt(const P: TPoles; N: Integer; Z: Double): Double;
var
  K: Integer;
  Re, Im, Tr: Double;
begin
  Re := 1;
  Im := 0;
  for K := 0 to N - 1 do
  begin
    Tr := Re * (Z - P.Re[K]) + Im * P.Im[K];
    Im := Im * (Z - P.Re[K]) - Re * P.Im[K];
    Re := Tr;
  end;
  Result := Re;
end;

{ |product of (z - c)| for z on the unit circle at the angle W, c = Cr + j Ci }
function DistOnCircle(W, Cr, Ci: Double): Double;
begin
  Result := Sqrt(Sqr(Cos(W) - Cr) + Sqr(Sin(W) - Ci));
end;

function ShapingGainAt(const D: TDsdModDesign; const P: TPoles; W: Double): Double;
var
  K: Integer;
  Th: Double;
begin
  Result := DistOnCircle(W, 1, 0);
  for K := 0 to D.Order div 2 - 1 do
  begin
    Th := ArcCos(1 - D.G[K] / 2);
    Result := Result * DistOnCircle(W, Cos(Th), Sin(Th)) * DistOnCircle(W, Cos(Th), -Sin(Th));
  end;
  for K := 0 to D.Order - 1 do Result := Result / DistOnCircle(W, P.Re[K], P.Im[K]);
end;

function HighestShapingGain(const D: TDsdModDesign; const P: TPoles): Double;
const
  GRID = 2048;
var
  I: Integer;
  V: Double;
begin
  Result := 0;
  for I := 1 to GRID do
  begin
    V := ShapingGainAt(D, P, Pi * I / GRID);
    if V > Result then Result := V;
  end;
end;

function DesignDsdModulator(AOrder: Integer; ARate, ABandHz, AMaxGain: Double; out ADesign: TDsdModDesign): Boolean;
var
  D: TDsdModDesign;
  P: TPoles;
  ThB, Lo, Hi, Mid, Z, Scale, Want, Got, Err: Double;
  K, I, J, Pass: Integer;
  S, M: TMat;
  T, Sol: TVec;
  Rows: array[0..DSD_MOD_MAX_ORDER - 1] of TVec;
  Rhs: TVec;
  ColScale: TVec;
begin
  Result := False;
  ADesign := Default(TDsdModDesign);
  if not (AOrder in [3, 5, 7]) or (ARate <= 0) or (ABandHz <= 0) or (ABandHz > ARate / 4) or (AMaxGain <= 1) then Exit;
  D := Default(TDsdModDesign);
  D.Order := AOrder;
  ThB := 2 * Pi * ABandHz / ARate;
  for K := 0 to AOrder div 2 - 1 do
  begin
    case AOrder of
      3: Z := ZERO_3[K];
      5: Z := ZERO_5[K];
    else
      Z := ZERO_7[K];
    end;
    D.G[K] := 2 * (1 - Cos(Z * ThB));
  end;
  { the corner of the high-pass: as high as the gain limit allows (a higher
    corner shapes more and gains more at the top) }
  Lo := 1e-4;
  Hi := 20;
  for Pass := 1 to 80 do
  begin
    Mid := Sqrt(Lo * Hi);
    ButterworthHighPass(AOrder, Mid, P);
    if HighestShapingGain(D, P) > AMaxGain then Hi := Mid else Lo := Mid;
  end;
  ButterworthHighPass(AOrder, Lo, P);
  D.MaxGain := HighestShapingGain(D, P);
  { the weights: at every z, weights x (zI - S)^-1 B = poles(z) / zeros(z) - 1.
    Taken at as many real points right of z = 1 as there are weights. }
  StateMatrix(D, S);
  Rhs := Default(TVec);
  ColScale := Default(TVec);
  for I := 0 to High(Rows) do Rows[I] := Default(TVec);
  for I := 0 to AOrder - 1 do
  begin
    Z := 1 + 0.12 * Power(1.7, I);
    M := Default(TMat);
    for J := 0 to AOrder - 1 do
    begin
      for K := 0 to AOrder - 1 do M[J, K] := -S[J, K];
      M[J, J] := M[J, J] + Z;
    end;
    M[0, AOrder] := 1;               // B: the input reaches the first integrator
    if not SolveLinear(M, AOrder, T) then Exit;
    Rows[I] := T;
    Rhs[I] := PolePolyAt(P, AOrder, Z) / ZeroPolyAt(D, Z) - 1;
  end;
  { the columns differ by orders of magnitude (integrator k answers like
    1 / (z - 1)^k): each is brought to 1 before the solve }
  for J := 0 to AOrder - 1 do
  begin
    Scale := 0;
    for I := 0 to AOrder - 1 do Scale := Max(Scale, Abs(Rows[I][J]));
    if Scale = 0 then Exit;
    ColScale[J] := Scale;
  end;
  M := Default(TMat);
  for I := 0 to AOrder - 1 do
  begin
    for J := 0 to AOrder - 1 do M[I, J] := Rows[I][J] / ColScale[J];
    M[I, AOrder] := Rhs[I];
  end;
  if not SolveLinear(M, AOrder, Sol) then Exit;
  for J := 0 to AOrder - 1 do D.A[J] := Sol[J] / ColScale[J];
  { the check: the closed loop's characteristic polynomial, det(zI - S + B a),
    against the poles asked for, at points the solve did not use }
  Err := 0;
  for I := 0 to 3 do
  begin
    case I of
      0: Z := -1;
      1: Z := 0;
      2: Z := 0.5;
    else
      Z := 3;
    end;
    M := Default(TMat);
    for J := 0 to AOrder - 1 do
    begin
      for K := 0 to AOrder - 1 do M[J, K] := -S[J, K];
      M[J, J] := M[J, J] + Z;
    end;
    for K := 0 to AOrder - 1 do M[0, K] := M[0, K] + D.A[K];
    Got := Determinant(M, AOrder);
    Want := PolePolyAt(P, AOrder, Z);
    if Want <> 0 then Err := Max(Err, Abs(Got - Want) / Abs(Want));
  end;
  D.Error := Err;
  ADesign := D;
  Result := Err < 1e-3;
end;

function DsdModNoiseGain(const ADesign: TDsdModDesign; ARate, AFreq: Double): Double;
var
  S: TMat;
  N, I, J, K: Integer;
  W, Cr, Ci, NumR, NumI, DenR, DenI, Tr: Double;
  { complex elimination, written out: real and imaginary parts }
  Ar, Ai: array[0..DSD_MOD_MAX_ORDER - 1, 0..DSD_MOD_MAX_ORDER] of Double;
  Xr, Xi: TVec;
  P: Integer;
  Fr, Fi, Mag, Best: Double;
begin
  { 1 / (1 + a (zI - S)^-1 B) at z on the unit circle }
  N := ADesign.Order;
  Result := 0;
  if N = 0 then Exit;
  StateMatrix(ADesign, S);
  Xr := Default(TVec);
  Xi := Default(TVec);
  FillChar(Ar, SizeOf(Ar), 0);
  FillChar(Ai, SizeOf(Ai), 0);
  W := 2 * Pi * AFreq / ARate;
  Cr := Cos(W);
  Ci := Sin(W);
  for I := 0 to N - 1 do
  begin
    for J := 0 to N - 1 do Ar[I, J] := -S[I, J];
    Ar[I, I] := Ar[I, I] + Cr;
    Ai[I, I] := Ci;
  end;
  Ar[0, N] := 1;
  for I := 0 to N - 1 do
  begin
    P := I;
    Best := Sqr(Ar[I, I]) + Sqr(Ai[I, I]);
    for K := I + 1 to N - 1 do
    begin
      Mag := Sqr(Ar[K, I]) + Sqr(Ai[K, I]);
      if Mag > Best then
      begin
        Best := Mag;
        P := K;
      end;
    end;
    if Best = 0 then Exit;
    if P <> I then
      for J := 0 to N do
      begin
        Tr := Ar[I, J]; Ar[I, J] := Ar[P, J]; Ar[P, J] := Tr;
        Tr := Ai[I, J]; Ai[I, J] := Ai[P, J]; Ai[P, J] := Tr;
      end;
    for K := I + 1 to N - 1 do
    begin
      { f = row k / pivot }
      Fr := (Ar[K, I] * Ar[I, I] + Ai[K, I] * Ai[I, I]) / Best;
      Fi := (Ai[K, I] * Ar[I, I] - Ar[K, I] * Ai[I, I]) / Best;
      for J := I to N do
      begin
        Ar[K, J] := Ar[K, J] - (Fr * Ar[I, J] - Fi * Ai[I, J]);
        Ai[K, J] := Ai[K, J] - (Fr * Ai[I, J] + Fi * Ar[I, J]);
      end;
    end;
  end;
  for I := N - 1 downto 0 do
  begin
    NumR := Ar[I, N];
    NumI := Ai[I, N];
    for J := I + 1 to N - 1 do
    begin
      NumR := NumR - (Ar[I, J] * Xr[J] - Ai[I, J] * Xi[J]);
      NumI := NumI - (Ar[I, J] * Xi[J] + Ai[I, J] * Xr[J]);
    end;
    Mag := Sqr(Ar[I, I]) + Sqr(Ai[I, I]);
    Xr[I] := (NumR * Ar[I, I] + NumI * Ai[I, I]) / Mag;
    Xi[I] := (NumI * Ar[I, I] - NumR * Ai[I, I]) / Mag;
  end;
  DenR := 1;
  DenI := 0;
  for I := 0 to N - 1 do
  begin
    DenR := DenR + ADesign.A[I] * Xr[I];
    DenI := DenI + ADesign.A[I] * Xi[I];
  end;
  Result := 1 / Sqrt(Sqr(DenR) + Sqr(DenI));
end;

{ ---- TDsdModulator ---- }

constructor TDsdModulator.Create(const ADesign: TDsdModDesign);
begin
  inherited Create;
  FDesign := ADesign;
  FStateLimit := 1e9;
  FSeed := 22222;
  Reset;
end;

procedure TDsdModulator.Reset;
var
  I: Integer;
begin
  for I := 0 to High(FX) do FX[I] := 0;
end;

procedure TDsdModulator.CopyStateFrom(AOther: TDsdModulator);
begin
  if AOther = nil then Exit;
  FX := AOther.FX;
  FSeed := AOther.FSeed;
end;

function TDsdModulator.Step(U: Double): Boolean;
var
  Y, D, Xa: Double;
  K, Ia, N: Integer;
begin
  N := FDesign.Order;
  Y := U;
  for K := 0 to N - 1 do Y := Y + FDesign.A[K] * FX[K];
  if FDither <> 0 then
  begin
    { two uniform values: a triangular distribution of +-FDither }
    {$push}{$R-}{$Q-}
    FSeed := FSeed * 1664525 + 1013904223;
    D := Integer(FSeed) * (1 / 2147483648.0);
    FSeed := FSeed * 1664525 + 1013904223;
    D := D + Integer(FSeed) * (1 / 2147483648.0);
    {$pop}
    Y := Y + D * FDither;
  end;
  Result := Y >= 0;
  if Result then D := U - 1 else D := U + 1;
  { the resonators from the last to the first: each reads the integrator
    before it as it was }
  for K := N div 2 - 1 downto 0 do
  begin
    Ia := 2 * K + 1;
    Xa := FX[Ia] + FX[Ia - 1] - FDesign.G[K] * FX[Ia + 1];
    FX[Ia] := Xa;
    FX[Ia + 1] := FX[Ia + 1] + Xa;
  end;
  FX[0] := FX[0] + D;
  Xa := Abs(FX[N - 1]);
  if Xa > FMaxState then FMaxState := Xa;
  if Xa > FStateLimit then
  begin
    Reset;
    Inc(FResets);
  end;
end;

{ The loops of order 5 and 7 are written out: the states in local variables,
  the quantizer's sum as a tree (a shorter chain from one sample to the
  next), and the bit taken without a jump - which way it goes is as good as
  random, so a jump would be guessed wrong half the time. }
procedure TDsdModulator.Ramp(AStart, AInc: Double; ABytes: Integer; ADst: PByte; ADstStride: Integer);
const
  FEED: array[Boolean] of Double = (1.0, -1.0);    // what the bit feeds back: input less output
var
  X0, X1, X2, X3, X4, X5, X6, A0, A1, A2, A3, A4, A5, A6, G0, G1, G2, U, Y, Last: Double;
  J, B: Integer;
  Bits: Cardinal;
  Up: Boolean;
begin
  U := AStart;
  if (FDither <> 0) or not (FDesign.Order in [5, 7]) then
  begin
    for J := 0 to ABytes - 1 do
    begin
      Bits := 0;
      for B := 0 to 7 do
      begin
        U := U + AInc;
        if Step(U) then Bits := Bits or (Cardinal(1) shl B);
      end;
      ADst^ := Byte(Bits);
      Inc(ADst, ADstStride);
    end;
    Exit;
  end;
  A0 := FDesign.A[0]; A1 := FDesign.A[1]; A2 := FDesign.A[2]; A3 := FDesign.A[3]; A4 := FDesign.A[4];
  G0 := FDesign.G[0]; G1 := FDesign.G[1];
  X0 := FX[0]; X1 := FX[1]; X2 := FX[2]; X3 := FX[3]; X4 := FX[4];
  if FDesign.Order = 5 then
  begin
    for J := 0 to ABytes - 1 do
    begin
      Bits := 0;
      for B := 0 to 7 do
      begin
        U := U + AInc;
        Y := ((U + A0 * X0) + (A1 * X1 + A2 * X2)) + (A3 * X3 + A4 * X4);
        Up := Y >= 0;
        Bits := Bits or (Cardinal(Ord(Up)) shl B);
        X3 := X3 + X2 - G1 * X4;
        X4 := X4 + X3;
        X1 := X1 + X0 - G0 * X2;
        X2 := X2 + X1;
        X0 := X0 + (U + FEED[Up]);
      end;
      ADst^ := Byte(Bits);
      Inc(ADst, ADstStride);
    end;
    Last := Abs(X4);
  end
  else
  begin
    A5 := FDesign.A[5]; A6 := FDesign.A[6];
    G2 := FDesign.G[2];
    X5 := FX[5]; X6 := FX[6];
    for J := 0 to ABytes - 1 do
    begin
      Bits := 0;
      for B := 0 to 7 do
      begin
        U := U + AInc;
        Y := ((U + A0 * X0) + (A1 * X1 + A2 * X2)) + ((A3 * X3 + A4 * X4) + (A5 * X5 + A6 * X6));
        Up := Y >= 0;
        Bits := Bits or (Cardinal(Ord(Up)) shl B);
        X5 := X5 + X4 - G2 * X6;
        X6 := X6 + X5;
        X3 := X3 + X2 - G1 * X4;
        X4 := X4 + X3;
        X1 := X1 + X0 - G0 * X2;
        X2 := X2 + X1;
        X0 := X0 + (U + FEED[Up]);
      end;
      ADst^ := Byte(Bits);
      Inc(ADst, ADstStride);
    end;
    FX[5] := X5; FX[6] := X6;
    Last := Abs(X6);
  end;
  FX[0] := X0; FX[1] := X1; FX[2] := X2; FX[3] := X3; FX[4] := X4;
  if Last > FMaxState then FMaxState := Last;
  { (a state that is not a number compares False with everything) }
  if not (Last <= FStateLimit) then
  begin
    Reset;
    Inc(FResets);
  end;
end;
procedure TDsdModulator.ProcessToBytes(ASrc: PDouble; ACount: Integer; ADst: PByte);
var
  I: Integer;
begin
  for I := 0 to ACount - 1 do
  begin
    if Step(ASrc[I]) then ADst[I] := 1 else ADst[I] := 0;
  end;
end;

{ ---- TPcmToDsd ---- }

constructor TPcmToDsd.Create(const ADesign: TDsdModDesign; AFactor: Integer; ALevel: Double);
begin
  inherited Create;
  if (AFactor < 8) or (AFactor mod 8 <> 0) then
    raise EArgumentException.Create('The DSD rate must be a multiple of eight times the PCM rate');
  FMod := TDsdModulator.Create(ADesign);
  FFactor := AFactor;
  FLevel := ALevel;
end;

destructor TPcmToDsd.Destroy;
begin
  FMod.Free;
  inherited Destroy;
end;

procedure TPcmToDsd.Reset;
begin
  FMod.Reset;
  FPrev := 0;
end;

procedure TPcmToDsd.Process(ASrc: PDouble; ACount, AStride: Integer; ADst: PByte; ADstStride: Integer);
var
  I, Bytes: Integer;
  Cur: Double;
begin
  Bytes := FFactor div 8;
  for I := 0 to ACount - 1 do
  begin
    Cur := ASrc^ * FLevel;
    Inc(ASrc, AStride);
    { a straight line from the sample before to this one }
    FMod.Ramp(FPrev, (Cur - FPrev) / FFactor, Bytes, ADst, ADstStride);
    Inc(ADst, Bytes * ADstStride);
    FPrev := Cur;
  end;
end;

{ ---- TPcmToDsdStereo ---- }

var
  DsdModSimd: Boolean = True;

procedure SetDsdModSimd(AUse: Boolean);
begin
  DsdModSimd := AUse;
end;

const
  { the assembler loop's block, in doubles (see AuDsdModulatorSse2.inc) }
  BLK_X    = 0;
  BLK_A    = 14;
  BLK_G    = 28;
  BLK_U    = 34;
  BLK_INC  = 36;
  BLK_ONE  = 38;
  BLK_SIGN = 40;
  BLK_BYTES = 432;

{$ifdef CPUX86_64}
{$I AuDsdModulatorSse2.inc}
{$endif}

constructor TPcmToDsdStereo.Create(const ADesign: TDsdModDesign; AFactor: Integer; ALevel: Double);
var
  I: Integer;
  SignBit: QWord;
begin
  inherited Create;
  if (AFactor < 8) or (AFactor mod 8 <> 0) then
    raise EArgumentException.Create('The DSD rate must be a multiple of eight times the PCM rate');
  FDesign := ADesign;
  FFactor := AFactor;
  FLevel := ALevel;
  FStateLimit := 1e9;
  FMono[0] := TDsdModulator.Create(ADesign);
  FMono[1] := TDsdModulator.Create(ADesign);
  {$ifdef CPUX86_64}
  FAsm := DsdModSimd and (ADesign.Order in [5, 7]);
  {$else}
  FAsm := False;
  {$endif}
  if FAsm then
  begin
    GetMem(FRaw, BLK_BYTES + 16);
    FillChar(FRaw^, BLK_BYTES + 16, 0);
    FBlock := PDouble((PtrUInt(FRaw) + 15) and not PtrUInt(15));
    for I := 0 to ADesign.Order - 1 do
    begin
      FBlock[BLK_A + 2 * I] := ADesign.A[I];
      FBlock[BLK_A + 2 * I + 1] := ADesign.A[I];
    end;
    for I := 0 to ADesign.Order div 2 - 1 do
    begin
      FBlock[BLK_G + 2 * I] := ADesign.G[I];
      FBlock[BLK_G + 2 * I + 1] := ADesign.G[I];
    end;
    FBlock[BLK_ONE] := 1;
    FBlock[BLK_ONE + 1] := 1;
    SignBit := QWord($8000000000000000);
    PQWord(@FBlock[BLK_SIGN])^ := SignBit;
    PQWord(@FBlock[BLK_SIGN + 1])^ := SignBit;
  end;
end;

destructor TPcmToDsdStereo.Destroy;
begin
  FMono[0].Free;
  FMono[1].Free;
  if FRaw <> nil then FreeMem(FRaw);
  inherited Destroy;
end;

procedure TPcmToDsdStereo.Reset;
var
  I: Integer;
begin
  FMono[0].Reset;
  FMono[1].Reset;
  FPrev[0] := 0;
  FPrev[1] := 0;
  if FBlock <> nil then
    for I := 0 to 2 * DSD_MOD_MAX_ORDER - 1 do FBlock[BLK_X + I] := 0;
end;

procedure TPcmToDsdStereo.CopyStateFrom(AOther: TPcmToDsdStereo);
var
  I: Integer;
begin
  if (AOther = nil) or (AOther.FDesign.Order <> FDesign.Order) or (AOther.FFactor <> FFactor) then Exit;
  FPrev := AOther.FPrev;
  FMono[0].CopyStateFrom(AOther.FMono[0]);
  FMono[1].CopyStateFrom(AOther.FMono[1]);
  if (FBlock <> nil) and (AOther.FBlock <> nil) then
    for I := 0 to 2 * DSD_MOD_MAX_ORDER - 1 do FBlock[BLK_X + I] := AOther.FBlock[BLK_X + I];
end;

function TPcmToDsdStereo.GetResets(AChannel: Integer): Integer;
begin
  if FAsm then Result := FResets[AChannel and 1] else Result := FMono[AChannel and 1].Resets;
end;

procedure TPcmToDsdStereo.Process(ASrc: PDouble; AFrames: Integer; ADstL, ADstR: PByte);
var
  I, K, C, Bytes, LastAt: Integer;
  Cur: array[0..1] of Double;
  Last: Double;
begin
  Bytes := FFactor div 8;
  if not FAsm then
  begin
    for I := 0 to AFrames - 1 do
    begin
      Cur[0] := ASrc[0] * FLevel;
      Cur[1] := ASrc[1] * FLevel;
      Inc(ASrc, 2);
      FMono[0].Ramp(FPrev[0], (Cur[0] - FPrev[0]) / FFactor, Bytes, ADstL, 1);
      FMono[1].Ramp(FPrev[1], (Cur[1] - FPrev[1]) / FFactor, Bytes, ADstR, 1);
      Inc(ADstL, Bytes);
      Inc(ADstR, Bytes);
      FPrev[0] := Cur[0];
      FPrev[1] := Cur[1];
    end;
    Exit;
  end;
  {$ifdef CPUX86_64}
  LastAt := BLK_X + 2 * (FDesign.Order - 1);
  for I := 0 to AFrames - 1 do
  begin
    Cur[0] := ASrc[0] * FLevel;
    Cur[1] := ASrc[1] * FLevel;
    Inc(ASrc, 2);
    { a straight line from the frame before to this one }
    for C := 0 to 1 do
    begin
      FBlock[BLK_U + C] := FPrev[C];
      FBlock[BLK_INC + C] := (Cur[C] - FPrev[C]) / FFactor;
      FPrev[C] := Cur[C];
    end;
    if FDesign.Order = 5 then DsdRamp5Sse2(FBlock, Bytes, ADstL, ADstR)
    else DsdRamp7Sse2(FBlock, Bytes, ADstL, ADstR);
    Inc(ADstL, Bytes);
    Inc(ADstR, Bytes);
    { a channel that ran away starts again (a state that is not a number
      compares False with everything) }
    for C := 0 to 1 do
    begin
      Last := Abs(FBlock[LastAt + C]);
      if not (Last <= FStateLimit) then
      begin
        for K := 0 to DSD_MOD_MAX_ORDER - 1 do FBlock[BLK_X + 2 * K + C] := 0;
        Inc(FResets[C]);
      end;
    end;
  end;
  {$endif}
end;

end.