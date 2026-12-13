unit ALOpusRange;

{$mode ObjFPC}{$H+}{$modeswitch advancedrecords}

{ ==============================================================================
  AulumicNS - ALOpusRange
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The range decoder of Opus (RFC 6716, section 4.1).

  Every frame of an Opus packet is one run of arithmetic-coded symbols read
  from the front of its bytes, and a run of plain bits read from the back.
  Both meet somewhere in the middle; a decoder that reads past the end gets
  zeros, so no input makes it read outside the frame.

  The state after the last symbol (Rng) is the same number the encoder had:
  the official test files carry it per packet, which makes it the check that
  every symbol of a packet was read as it was written.

  The arithmetic is unsigned and 32 bits wide; its routines run without range
  and overflow checks.
  ============================================================================== }

interface

type
  TOpusRange = record
    Buf: PByte;
    Storage: Cardinal;      // the bytes of the frame
    EndOffs: Cardinal;      // bytes taken from the back
    EndWindow: Cardinal;
    NEndBits: Integer;
    NBitsTotal: Integer;
    Offs: Cardinal;         // bytes taken from the front
    Rng, Val, Ext: Cardinal;
    Rem: Integer;
    Error: Boolean;
    procedure Init(ABuf: PByte; ASize: Cardinal);
    { The place of the next symbol in a total of AFt; Update must follow }
    function Decode(AFt: Cardinal): Cardinal;
    function DecodeBin(ABits: Cardinal): Cardinal;
    procedure Update(AFl, AFh, AFt: Cardinal);
    { One bit that is 1 with a chance of 1 in 2^ALogp }
    function BitLogp(ALogp: Cardinal): Integer;
    { A symbol by a table of falling counts that ends with 0 }
    function Icdf(ATable: PByte; AFtb: Cardinal): Integer;
    { A number below AFt, every value as likely as another }
    function UInt(AFt: Cardinal): Cardinal;
    { Plain bits from the back of the frame }
    function Bits(ACount: Cardinal): Cardinal;
    { Bits used so far, rounded up; and in eighths of a bit }
    function Tell: Integer;
    function TellFrac: Cardinal;
  end;
  POpusRange = ^TOpusRange;

{ The number of bits a value needs (0 for 0) }
function OpusILog(AValue: Cardinal): Integer; inline;

implementation

const
  SYM_BITS = 8;
  CODE_TOP = Cardinal($80000000);
  CODE_BOT = Cardinal($00800000);
  CODE_EXTRA = 7;
  UINT_BITS = 8;
  BITRES = 3;

function OpusILog(AValue: Cardinal): Integer; inline;
begin
  if AValue = 0 then
    Result := 0
  else
    Result := BsrDWord(AValue) + 1;
end;

{$push}{$R-}{$Q-}

function ReadByte(var D: TOpusRange): Integer; inline;
begin
  if D.Offs < D.Storage then
  begin
    Result := D.Buf[D.Offs];
    Inc(D.Offs);
  end
  else
    Result := 0;
end;

function ReadByteFromEnd(var D: TOpusRange): Integer; inline;
begin
  if D.EndOffs < D.Storage then
  begin
    Inc(D.EndOffs);
    Result := D.Buf[D.Storage - D.EndOffs];
  end
  else
    Result := 0;
end;

procedure Normalize(var D: TOpusRange); inline;
var
  Sym: Integer;
begin
  while D.Rng <= CODE_BOT do
  begin
    Inc(D.NBitsTotal, SYM_BITS);
    D.Rng := D.Rng shl SYM_BITS;
    Sym := D.Rem;
    D.Rem := ReadByte(D);
    Sym := ((Sym shl SYM_BITS) or D.Rem) shr (SYM_BITS - CODE_EXTRA);
    D.Val := ((D.Val shl SYM_BITS) + Cardinal($FF and not Sym)) and (CODE_TOP - 1);
  end;
end;

procedure TOpusRange.Init(ABuf: PByte; ASize: Cardinal);
begin
  Buf := ABuf;
  Storage := ASize;
  EndOffs := 0;
  EndWindow := 0;
  NEndBits := 0;
  NBitsTotal := 9;
  Offs := 0;
  Rng := 1 shl CODE_EXTRA;
  Ext := 0;
  Rem := ReadByte(Self);
  Val := Rng - 1 - Cardinal(Rem shr (SYM_BITS - CODE_EXTRA));
  Error := False;
  Normalize(Self);
end;

function TOpusRange.Decode(AFt: Cardinal): Cardinal;
var
  S: Cardinal;
begin
  { a total of nothing, or one above the range, cannot be decoded }
  if (AFt = 0) or (AFt > Rng) then
  begin
    Error := True;
    Exit(0);
  end;
  Ext := Rng div AFt;
  S := Val div Ext;
  if S + 1 < AFt then
    Result := AFt - (S + 1)
  else
    Result := 0;
end;

function TOpusRange.DecodeBin(ABits: Cardinal): Cardinal;
var
  S, Ft: Cardinal;
begin
  Ext := Rng shr ABits;
  if (ABits > 31) or (Ext = 0) then
  begin
    Error := True;
    Exit(0);
  end;
  S := Val div Ext;
  Ft := Cardinal(1) shl ABits;
  if S + 1 < Ft then
    Result := Ft - (S + 1)
  else
    Result := 0;
end;

procedure TOpusRange.Update(AFl, AFh, AFt: Cardinal);
var
  S: Cardinal;
begin
  { a symbol without a width would leave a range of nothing, which no
    amount of reading fills again }
  if (AFh <= AFl) or (AFh > AFt) then
  begin
    Error := True;
    Exit;
  end;
  S := Cardinal(Ext * (AFt - AFh));
  Val := Val - S;
  if AFl > 0 then
    Rng := Cardinal(Ext * (AFh - AFl))
  else
    Rng := Rng - S;
  Normalize(Self);
end;

function TOpusRange.BitLogp(ALogp: Cardinal): Integer;
var
  R, D, S: Cardinal;
begin
  R := Rng;
  D := Val;
  S := R shr ALogp;
  if D < S then
  begin
    Result := 1;
    Rng := S;
  end
  else
  begin
    Result := 0;
    Val := D - S;
    Rng := R - S;
  end;
  Normalize(Self);
end;

function TOpusRange.Icdf(ATable: PByte; AFtb: Cardinal): Integer;
var
  R, D, S, T: Cardinal;
begin
  S := Rng;
  D := Val;
  R := S shr AFtb;
  Result := -1;
  repeat
    T := S;
    Inc(Result);
    S := Cardinal(R * ATable[Result]);
  until D >= S;
  Val := D - S;
  Rng := T - S;
  Normalize(Self);
end;

function TOpusRange.Bits(ACount: Cardinal): Cardinal;
var
  Window: Cardinal;
  Available: Integer;
begin
  { the window holds 25 bits for certain }
  if ACount > 25 then
  begin
    Error := True;
    Exit(0);
  end;
  Window := EndWindow;
  Available := NEndBits;
  if Cardinal(Available) < ACount then
    repeat
      Window := Window or (Cardinal(ReadByteFromEnd(Self)) shl Available);
      Inc(Available, SYM_BITS);
    until Available > 32 - SYM_BITS;
  Result := Window and ((Cardinal(1) shl ACount) - 1);
  Window := Window shr ACount;
  Dec(Available, ACount);
  EndWindow := Window;
  NEndBits := Available;
  Inc(NBitsTotal, ACount);
end;

function TOpusRange.UInt(AFt: Cardinal): Cardinal;
var
  Ft, S, T: Cardinal;
  Ftb: Integer;
begin
  Dec(AFt);
  Ftb := OpusILog(AFt);
  if Ftb > UINT_BITS then
  begin
    Dec(Ftb, UINT_BITS);
    Ft := (AFt shr Ftb) + 1;
    S := Decode(Ft);
    Update(S, S + 1, Ft);
    T := (S shl Ftb) or Bits(Ftb);
    if T <= AFt then
      Exit(T);
    Error := True;
    Result := AFt;
  end
  else
  begin
    Inc(AFt);
    S := Decode(AFt);
    Update(S, S + 1, AFt);
    Result := S;
  end;
end;

function TOpusRange.Tell: Integer;
begin
  Result := NBitsTotal - OpusILog(Rng);
end;

function TOpusRange.TellFrac: Cardinal;
const
  CORRECTION: array[0..7] of Cardinal = (35733, 38967, 42495, 46340, 50535, 55109, 60097, 65535);
var
  NBits, R, B: Cardinal;
  L: Integer;
begin
  NBits := Cardinal(NBitsTotal) shl BITRES;
  L := OpusILog(Rng);
  R := Rng shr (L - 16);
  B := (R shr 12) - 8;
  if R > CORRECTION[B] then
    Inc(B);
  L := (L shl 3) + Integer(B);
  Result := NBits - Cardinal(L);
end;

{$pop}

end.
