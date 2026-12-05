unit AuRemoteQr;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuRemoteQr
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  A QR code for a short text (the address of the remote control): byte mode,
  error correction level M, versions 1 to 6 (up to 106 bytes). The result is
  the square of modules; whoever shows it draws them, with four light modules
  around the square.
  =============================================================================}

interface

uses
  Classes, SysUtils;

type
  TQrMatrix = record
    Size: Integer;            // modules per side; 0: the text is too long
    Dark: array of Boolean;   // Size * Size, row by row
  end;

  TQrBytes = array of Byte;

{ the code of AText; Size = 0 when it does not fit }
function MakeQrCode(const AText: string): TQrMatrix;
function QrDark(const M: TQrMatrix; X, Y: Integer): Boolean;
{ the error correction words of one block (also for the tests) }
function QrErrorWords(const AData: array of Byte; ADegree: Integer): TQrBytes;
{ the 15 format bits of level M with mask AMask (also for the tests) }
function QrFormatBits(AMask: Integer): Integer;

implementation

const
  MAX_VERSION = 6;
  { level M: the data words of a version, its blocks, the error words per block }
  DATA_WORDS: array[1..MAX_VERSION] of Integer = (16, 28, 44, 64, 86, 108);
  BLOCKS: array[1..MAX_VERSION] of Integer = (1, 1, 1, 2, 2, 4);
  EC_WORDS: array[1..MAX_VERSION] of Integer = (10, 16, 26, 18, 24, 16);

type
  TQrWork = record
    Size: Integer;
    Dark, Fixed: array of Boolean;   // Fixed: a module of the patterns, not of the data
  end;

{ multiplication in the field of the code (polynomial $11D) }
function FieldMul(X, Y: Integer): Integer;
var
  I: Integer;
begin
  Result := 0;
  for I := 7 downto 0 do
  begin
    Result := ((Result shl 1) xor ((Result shr 7) * $11D)) and $FF;
    if ((Y shr I) and 1) <> 0 then Result := Result xor X;
  end;
end;

function QrErrorWords(const AData: array of Byte; ADegree: Integer): TQrBytes;
var
  Divisor: array of Integer;
  Rest: array of Integer;
  I, J, Root, Factor: Integer;
begin
  Result := nil;
  if ADegree < 1 then Exit;
  { the generator polynomial: the product of (x - 2^i) }
  Divisor := nil;
  SetLength(Divisor, ADegree);
  for I := 0 to ADegree - 1 do Divisor[I] := 0;
  Divisor[ADegree - 1] := 1;
  Root := 1;
  for I := 0 to ADegree - 1 do
  begin
    for J := 0 to ADegree - 1 do
    begin
      Divisor[J] := FieldMul(Divisor[J], Root);
      if J + 1 < ADegree then Divisor[J] := Divisor[J] xor Divisor[J + 1];
    end;
    Root := FieldMul(Root, 2);
  end;
  { the remainder of the data divided by it }
  Rest := nil;
  SetLength(Rest, ADegree);
  for I := 0 to ADegree - 1 do Rest[I] := 0;
  for I := 0 to High(AData) do
  begin
    Factor := AData[I] xor Rest[0];
    for J := 0 to ADegree - 2 do Rest[J] := Rest[J + 1];
    Rest[ADegree - 1] := 0;
    for J := 0 to ADegree - 1 do
      Rest[J] := Rest[J] xor FieldMul(Divisor[J], Factor);
  end;
  SetLength(Result, ADegree);
  for I := 0 to ADegree - 1 do Result[I] := Byte(Rest[I] and $FF);
end;

function QrFormatBits(AMask: Integer): Integer;
var
  Data, Rest, I: Integer;
begin
  { level M is 00, then the three bits of the mask; ten check bits follow }
  Data := AMask and 7;
  Rest := Data;
  for I := 0 to 9 do
    Rest := ((Rest shl 1) xor ((Rest shr 9) * $537)) and $7FF;
  Result := ((Data shl 10) or (Rest and $3FF)) xor $5412;
end;

procedure SetFixed(var W: TQrWork; X, Y: Integer; ADark: Boolean);
begin
  if (X < 0) or (Y < 0) or (X >= W.Size) or (Y >= W.Size) then Exit;
  W.Dark[Y * W.Size + X] := ADark;
  W.Fixed[Y * W.Size + X] := True;
end;

procedure DrawFinder(var W: TQrWork; CX, CY: Integer);
var
  DX, DY, Dist: Integer;
begin
  { the square with its light ring and the light separator around it }
  for DY := -4 to 4 do
    for DX := -4 to 4 do
    begin
      Dist := Abs(DX);
      if Abs(DY) > Dist then Dist := Abs(DY);
      SetFixed(W, CX + DX, CY + DY, (Dist <> 2) and (Dist <> 4));
    end;
end;

procedure DrawFormat(var W: TQrWork; AMask: Integer);
var
  Bits, I: Integer;

  function Bit(N: Integer): Boolean;
  begin
    Result := ((Bits shr N) and 1) <> 0;
  end;

begin
  Bits := QrFormatBits(AMask);
  { beside the finder at the top left }
  for I := 0 to 5 do SetFixed(W, 8, I, Bit(I));
  SetFixed(W, 8, 7, Bit(6));
  SetFixed(W, 8, 8, Bit(7));
  SetFixed(W, 7, 8, Bit(8));
  for I := 9 to 14 do SetFixed(W, 14 - I, 8, Bit(I));
  { the second copy: below the finder at the top right, beside the one at
    the bottom left }
  for I := 0 to 7 do SetFixed(W, W.Size - 1 - I, 8, Bit(I));
  for I := 8 to 14 do SetFixed(W, 8, W.Size - 15 + I, Bit(I));
  SetFixed(W, 8, W.Size - 8, True);
end;

procedure DrawPatterns(var W: TQrWork; AVersion: Integer);
var
  I, DX, DY, Dist, C: Integer;
begin
  { the timing lines first: the finders lie over their ends }
  for I := 0 to W.Size - 1 do
  begin
    SetFixed(W, 6, I, (I and 1) = 0);
    SetFixed(W, I, 6, (I and 1) = 0);
  end;
  DrawFinder(W, 3, 3);
  DrawFinder(W, W.Size - 4, 3);
  DrawFinder(W, 3, W.Size - 4);
  { versions 2 to 6 have one alignment pattern, near the bottom right }
  if AVersion >= 2 then
  begin
    C := W.Size - 7;
    for DY := -2 to 2 do
      for DX := -2 to 2 do
      begin
        Dist := Abs(DX);
        if Abs(DY) > Dist then Dist := Abs(DY);
        SetFixed(W, C + DX, C + DY, Dist <> 1);
      end;
  end;
  { keeps the places of the format bits free of data }
  DrawFormat(W, 0);
end;

{ the words go into the free modules in a zigzag of two columns, from the
  bottom right, the highest bit of each word first }
procedure PlaceWords(var W: TQrWork; const AWords: TQrBytes);
var
  Right, Vert, J, X, Y, N: Integer;
  Upward: Boolean;
begin
  N := 0;
  Right := W.Size - 1;
  while Right >= 1 do
  begin
    if Right = 6 then Right := 5;
    for Vert := 0 to W.Size - 1 do
      for J := 0 to 1 do
      begin
        X := Right - J;
        Upward := ((Right + 1) and 2) = 0;
        if Upward then Y := W.Size - 1 - Vert else Y := Vert;
        if (not W.Fixed[Y * W.Size + X]) and (N < Length(AWords) * 8) then
        begin
          W.Dark[Y * W.Size + X] := ((AWords[N shr 3] shr (7 - (N and 7))) and 1) <> 0;
          Inc(N);
        end;
      end;
    Dec(Right, 2);
  end;
end;

procedure ApplyMask(var W: TQrWork; AMask: Integer);
var
  X, Y: Integer;
  Flip: Boolean;
begin
  for Y := 0 to W.Size - 1 do
    for X := 0 to W.Size - 1 do
    begin
      if W.Fixed[Y * W.Size + X] then Continue;
      case AMask of
        0: Flip := (X + Y) mod 2 = 0;
        1: Flip := Y mod 2 = 0;
        2: Flip := X mod 3 = 0;
        3: Flip := (X + Y) mod 3 = 0;
        4: Flip := (X div 3 + Y div 2) mod 2 = 0;
        5: Flip := (X * Y) mod 2 + (X * Y) mod 3 = 0;
        6: Flip := ((X * Y) mod 2 + (X * Y) mod 3) mod 2 = 0;
      else
        Flip := ((X + Y) mod 2 + (X * Y) mod 3) mod 2 = 0;
      end;
      if Flip then W.Dark[Y * W.Size + X] := not W.Dark[Y * W.Size + X];
    end;
end;

{ how hard the code is to read with the mask it has now: long runs of one
  colour, blocks of one colour, shapes that look like a finder, and an uneven
  share of dark modules all count against it }
function Penalty(const W: TQrWork): Integer;
const
  FINDER_LIKE: array[0..10] of Boolean =
    (True, False, True, True, True, False, True, False, False, False, False);
var
  Pass, A, B, I, Run, Total, DarkCount, K: Integer;
  Cur, Last, MatchA, MatchB: Boolean;

  function At(P, Q: Integer): Boolean;
  begin
    { pass 0 walks the rows, pass 1 the columns }
    if Pass = 0 then Result := W.Dark[P * W.Size + Q]
    else Result := W.Dark[Q * W.Size + P];
  end;

begin
  Result := 0;
  for Pass := 0 to 1 do
    for A := 0 to W.Size - 1 do
    begin
      Run := 0;
      Last := False;
      for B := 0 to W.Size - 1 do
      begin
        Cur := At(A, B);
        if (B > 0) and (Cur = Last) then
        begin
          Inc(Run);
          if Run = 5 then Inc(Result, 3)
          else if Run > 5 then Inc(Result);
        end
        else
          Run := 1;
        Last := Cur;
        if B + 10 < W.Size then
        begin
          MatchA := True;
          MatchB := True;
          for I := 0 to 10 do
          begin
            if At(A, B + I) <> FINDER_LIKE[I] then MatchA := False;
            if At(A, B + I) <> FINDER_LIKE[10 - I] then MatchB := False;
          end;
          if MatchA then Inc(Result, 40);
          if MatchB then Inc(Result, 40);
        end;
      end;
    end;
  DarkCount := 0;
  for A := 0 to W.Size - 1 do
    for B := 0 to W.Size - 1 do
    begin
      Cur := W.Dark[A * W.Size + B];
      if Cur then Inc(DarkCount);
      if (A + 1 < W.Size) and (B + 1 < W.Size)
        and (W.Dark[A * W.Size + B + 1] = Cur)
        and (W.Dark[(A + 1) * W.Size + B] = Cur)
        and (W.Dark[(A + 1) * W.Size + B + 1] = Cur) then Inc(Result, 3);
    end;
  Total := W.Size * W.Size;
  K := (Abs(DarkCount * 20 - Total * 10) + Total - 1) div Total - 1;
  if K > 0 then Inc(Result, K * 10);
end;

function MakeQrCode(const AText: string): TQrMatrix;
var
  Version, I, J, N, BitCount, BlockLen, Best, BestScore, Score, Mask: Integer;
  Data, Words, Block, Ec: TQrBytes;
  EcAll: array of TQrBytes;
  W: TQrWork;

  procedure AddBits(AValue, ACount: Integer);
  var
    B: Integer;
  begin
    for B := ACount - 1 downto 0 do
    begin
      if ((AValue shr B) and 1) <> 0 then
        Data[BitCount shr 3] := Data[BitCount shr 3] or Byte($80 shr (BitCount and 7));
      Inc(BitCount);
    end;
  end;

begin
  Result.Size := 0;
  Result.Dark := nil;
  { the smallest version that holds the text: 4 bits for the mode, 8 for the
    length, then the bytes }
  Version := 0;
  for I := 1 to MAX_VERSION do
    if Length(AText) * 8 + 12 <= DATA_WORDS[I] * 8 then
    begin
      Version := I;
      Break;
    end;
  if Version = 0 then Exit;

  Data := nil;
  SetLength(Data, DATA_WORDS[Version]);
  for I := 0 to High(Data) do Data[I] := 0;
  BitCount := 0;
  AddBits(4, 4);
  AddBits(Length(AText), 8);
  for I := 1 to Length(AText) do AddBits(Ord(AText[I]), 8);
  { the end mark (as much of it as fits), up to a whole byte, then the two
    filler bytes in turn }
  N := Length(Data) * 8 - BitCount;
  if N > 4 then N := 4;
  AddBits(0, N);
  BitCount := (BitCount + 7) and not 7;
  I := 0;
  while BitCount < Length(Data) * 8 do
  begin
    if (I and 1) = 0 then AddBits($EC, 8) else AddBits($11, 8);
    Inc(I);
  end;

  { the blocks (all of one length in these versions), their error words, and
    both woven together word by word }
  BlockLen := DATA_WORDS[Version] div BLOCKS[Version];
  EcAll := nil;
  SetLength(EcAll, BLOCKS[Version]);
  Block := nil;
  SetLength(Block, BlockLen);
  for I := 0 to BLOCKS[Version] - 1 do
  begin
    for J := 0 to BlockLen - 1 do Block[J] := Data[I * BlockLen + J];
    Ec := QrErrorWords(Block, EC_WORDS[Version]);
    EcAll[I] := Ec;
  end;
  Words := nil;
  SetLength(Words, DATA_WORDS[Version] + BLOCKS[Version] * EC_WORDS[Version]);
  N := 0;
  for J := 0 to BlockLen - 1 do
    for I := 0 to BLOCKS[Version] - 1 do
    begin
      Words[N] := Data[I * BlockLen + J];
      Inc(N);
    end;
  for J := 0 to EC_WORDS[Version] - 1 do
    for I := 0 to BLOCKS[Version] - 1 do
    begin
      Words[N] := EcAll[I][J];
      Inc(N);
    end;

  W.Size := 17 + 4 * Version;
  W.Dark := nil;
  W.Fixed := nil;
  SetLength(W.Dark, W.Size * W.Size);
  SetLength(W.Fixed, W.Size * W.Size);
  for I := 0 to High(W.Dark) do
  begin
    W.Dark[I] := False;
    W.Fixed[I] := False;
  end;
  DrawPatterns(W, Version);
  PlaceWords(W, Words);

  { the mask that reads best }
  Best := 0;
  BestScore := MaxInt;
  for Mask := 0 to 7 do
  begin
    ApplyMask(W, Mask);
    DrawFormat(W, Mask);
    Score := Penalty(W);
    if Score < BestScore then
    begin
      BestScore := Score;
      Best := Mask;
    end;
    ApplyMask(W, Mask);   // the same mask again takes it off
  end;
  ApplyMask(W, Best);
  DrawFormat(W, Best);

  Result.Size := W.Size;
  SetLength(Result.Dark, W.Size * W.Size);
  for I := 0 to High(W.Dark) do Result.Dark[I] := W.Dark[I];
end;

function QrDark(const M: TQrMatrix; X, Y: Integer): Boolean;
begin
  Result := (X >= 0) and (Y >= 0) and (X < M.Size) and (Y < M.Size) and M.Dark[Y * M.Size + X];
end;

end.
