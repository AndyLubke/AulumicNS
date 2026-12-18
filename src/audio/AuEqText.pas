unit AuEqText;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - AuEqText
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  An equalizer profile as text, in the form Equalizer APO reads and the
  headphone and room correction tools write:

    Preamp: -6.2 dB
    Filter 1: ON PK Fc 105 Hz Gain 3.4 dB Q 0.70
    Channel: L
    Filter 2: ON LSC Fc 90 Hz Gain 4.0 dB Q 0.71

  What is read. Preamp lines (several add up), Channel lines (L, R, 1, 2 and
  "all"; other channels are passed over with what follows them) and Filter
  lines of these types:
    PK, PEQ, Modal, PA   a peak, with Q, "BW Oct" or "BW/60" (a width in
                     sixtieths of an octave: Q = 60 / (BW x sqrt(2)))
    LSC, HSC         a shelf by its centre frequency, with Q, with a slope
                     ("LSC 9 dB": dB per octave) or with neither
    LS, HS           a shelf by its corner frequency, the same three ways
                     ("LS 6dB", "LS 12dB")
    LP, LPQ, HP, HPQ a low or high pass (Q 0.7071 when none is given)
    NO               a notch (Q 30 when none is given)
  Every one of them becomes a filter of AuParamEq with a frequency, a gain
  and a Q: a slope S is the Q that gives the same shelf at that gain,
  Q = 1 / sqrt((A + 1/A)(1/S - 1) + 2) with A = 10^(gain / 40), and a corner
  frequency is moved to the centre by the factor 10^(|gain| / 80 / S), up
  for a low shelf and down for a high one - as Equalizer APO itself does. A
  width in octaves becomes Q = sqrt(2^BW) / (2^BW - 1).
  "OFF" filters are kept, switched off. A comma is read as a decimal point;
  units may be written against their numbers ("129.1Hz"), and tabs count as
  spaces. Comments (#), empty lines, Device lines and lines of no known
  command (the header of a room correction's export) are passed over.

  What is passed over because it changes no level: a place nobody filled in
  (the type "None", as a room correction writes its unused filters), an
  all-pass filter (AP: the phase only) and Delay lines (the time only). The
  last two get a note with EQ_NOTE_NOT_APPLIED in it, for the caller to
  tell.

  What is refused, with the line and the reason in plain words: a filter
  type that is not in the list (BP, IIR, a first-order LP1 / HP1 ...), a
  filter without what its type needs, a number out of range, more than
  EQ_MAX_FILTERS filters for a channel, a different preamp for left and
  right, the commands that would change the sound in a way a profile here
  cannot hold (Include, GraphicEQ, Convolution, Copy, Stage, If / Eval), a
  file that is no text, and a text without any filter or preamp (a list of
  coefficients, a configuration of another kind).

  Crossfeed. A profile that asks for it carries a comment line,
  "# Aulumic crossfeed: medium" (light, medium or strong), which other
  programs pass over as any comment. A profile without crossfeed has no
  such line, and a comment of that form with another word is a comment.

  Limits: EQ_TEXT_MAX_BYTES of text and EQ_TEXT_MAX_LINES lines; nothing in
  here raises, whatever the text holds.
  =============================================================================}

interface

uses
  Classes, SysUtils, Math, StrUtils, LazUTF8, AuParamEq;

const
  EQ_TEXT_MAX_BYTES = 256 * 1024;
  EQ_TEXT_MAX_LINES = 5000;
  { Q of a notch and S of a shelf that name none, as Equalizer APO takes them }
  EQ_NOTCH_Q        = 30.0;
  EQ_SHELF_S        = 0.9;
  { in a note about something the file asks for and a profile does not do
    (an all-pass filter, a delay): worth telling, not only logging }
  EQ_NOTE_NOT_APPLIED = 'is not applied';
  { the comment line that carries a profile's crossfeed, without its "#" }
  EQ_CROSSFEED_NOTE = 'Aulumic crossfeed';

{ a crossfeed strength as its word (off, light, medium, strong), and back
  (False: no such word; upper or lower case) }
function EqCrossfeedName(ALevel: Integer): string;
function EqCrossfeedFromName(const AText: string; out ALevel: Integer): Boolean;

{ The profile a text holds. False with the reason in AWhy when the text is
  refused. ANotes (may be nil) gets a line for everything that was passed
  over on purpose. }
function EqProfileFromText(const AText: string; out AProfile: TEqProfile; out AWhy: string;
  ANotes: TStrings = nil): Boolean;
{ the profile as text; reading it again gives the same profile, to the
  digits written }
function EqProfileToText(const AProfile: TEqProfile): string;
{ The text of a file's bytes: UTF-8 (with or without its mark) or UTF-16
  with its mark; bytes that are no UTF-8 are read as Latin-1. }
function EqTextOfBytes(const ABytes: TBytes): string;
{ a profile's name from its file name: without the folder, the ending and
  the " ParametricEQ" the headphone tools add }
function EqNameOfFile(const AFileName: string): string;

implementation

const
  FLOAT_FMT: TFormatSettings = (
    CurrencyFormat: 0; NegCurrFormat: 0; ThousandSeparator: #0; DecimalSeparator: '.';
    CurrencyDecimals: 2; DateSeparator: '-'; TimeSeparator: ':'; ListSeparator: ',';
    CurrencyString: ''; ShortDateFormat: ''; LongDateFormat: ''; TimeAMString: ''; TimePMString: '';
    ShortTimeFormat: ''; LongTimeFormat: '';
    ShortMonthNames: ('', '', '', '', '', '', '', '', '', '', '', '');
    LongMonthNames: ('', '', '', '', '', '', '', '', '', '', '', '');
    ShortDayNames: ('', '', '', '', '', '', '');
    LongDayNames: ('', '', '', '', '', '', '');
    TwoDigitYearCenturyWindow: 50);

  REFUSED_COMMANDS: array[0..9] of string = ('include', 'graphiceq', 'convolution', 'copy',
    'stage', 'if', 'elseif', 'else', 'endif', 'eval');
  { why each of them is refused, in the order above }
  REFUSED_WHY: array[0..9] of string = (
    'it takes its filters from another file (Include), which is not read',
    'a graphic equalizer line (GraphicEQ) cannot be held; the parametric version of the profile can',
    'a convolution with an impulse response file (Convolution) is not something the parametric EQ does',
    'it mixes or copies channels (Copy), which a profile here cannot hold',
    'it chooses where in the signal the filters work (Stage), which a profile here cannot hold',
    'it has a condition (If), which a profile here cannot hold',
    'it has a condition (ElseIf), which a profile here cannot hold',
    'it has a condition (Else), which a profile here cannot hold',
    'it has a condition (EndIf), which a profile here cannot hold',
    'it has an expression (Eval), which a profile here cannot hold');
  { what ReadFilter passes over: a place nobody filled in, a filter that
    turns only the phase }
  SKIP_UNUSED  = 'unused';
  SKIP_ALLPASS = 'all-pass';

type
  TScope = (scNone, scLeft, scRight, scBoth);

function IsSpace(C: Char): Boolean; inline;
begin
  Result := (C = ' ') or (C = #9);
end;

function IsNumChar(C: Char): Boolean; inline;
begin
  Result := (C in ['0'..'9']) or (C = '.') or (C = '-') or (C = '+') or (C = 'e') or (C = 'E');
end;

{ a number at APos (after spaces); APos moves behind it. False: none there. }
function TakeNumber(const S: string; var APos: Integer; out AValue: Double): Boolean;
var
  P, Q: Integer;
  T: string;
begin
  Result := False;
  AValue := 0.0;
  P := APos;
  while (P <= Length(S)) and IsSpace(S[P]) do Inc(P);
  Q := P;
  while (Q <= Length(S)) and IsNumChar(S[Q]) do Inc(Q);
  if Q = P then Exit;
  T := Copy(S, P, Q - P);
  if Length(T) > 30 then Exit;
  if not TryStrToFloat(T, AValue, FLOAT_FMT) then Exit;
  if IsNan(AValue) or IsInfinite(AValue) then Exit;
  APos := Q;
  Result := True;
end;

{ the word AWord (small letters) at APos, after spaces and before a char
  that is no letter; APos moves behind it }
function TakeWord(const S: string; var APos: Integer; const AWord: string): Boolean;
var
  P: Integer;
begin
  P := APos;
  while (P <= Length(S)) and IsSpace(S[P]) do Inc(P);
  if LowerCase(Copy(S, P, Length(AWord))) <> AWord then Exit(False);
  if (P + Length(AWord) <= Length(S)) and (S[P + Length(AWord)] in ['a'..'z', 'A'..'Z']) then Exit(False);
  APos := P + Length(AWord);
  Result := True;
end;

{ where the word AKey (small letters) stands in L (small letters) as a word
  of its own - a space in front, no letter behind; 0 = nowhere }
function KeyPos(const L, AKey: string): Integer;
var
  P, Q: Integer;
begin
  Result := 0;
  P := 1;
  while P <= Length(L) do
  begin
    Q := PosEx(AKey, L, P);
    if Q = 0 then Exit;
    if ((Q = 1) or IsSpace(L[Q - 1])) and
       ((Q + Length(AKey) > Length(L)) or not (L[Q + Length(AKey)] in ['a'..'z'])) then
      Exit(Q);
    P := Q + 1;
  end;
end;

{ The number that follows the word AKey somewhere in S (" Fc 105", " Q 0.7")
  and the word that follows the number (small letters, '' = none).
  AFound: the word is there at all, with or without a number. }
function NumberAfter(const S, AKey: string; out AValue: Double; out AFound: Boolean; out AUnit: string): Boolean;
var
  L: string;
  P, Q: Integer;
begin
  Result := False;
  AValue := 0.0;
  AUnit := '';
  L := LowerCase(S);
  P := KeyPos(L, AKey);
  AFound := P > 0;
  if not AFound then Exit;
  P := P + Length(AKey);
  if not TakeNumber(S, P, AValue) then Exit;
  while (P <= Length(L)) and IsSpace(L[P]) do Inc(P);
  Q := P;
  while (Q <= Length(L)) and (L[Q] in ['a'..'z']) do Inc(Q);
  AUnit := Copy(L, P, Q - P);
  Result := True;
end;

{ the word after a number, when it is a unit: what follows it is a
  parameter of the line ('' = nothing) }
function IsNextKey(const AWord: string): Boolean;
begin
  Result := (AWord = '') or (AWord = 'q') or (AWord = 'bw') or (AWord = 'fc') or (AWord = 'gain') or
    (AWord = 't');
end;

{ the Q that gives a shelf of slope S (1 = the steepest without a bump) at
  this gain; False when no such shelf exists }
function ShelfQOfSlope(AGainDB, ASlope: Double; out AQ: Double): Boolean;
var
  A, T: Double;
begin
  AQ := EQ_DEFAULT_Q;
  if ASlope <= 0.0 then Exit(False);
  A := Power(10.0, AGainDB / 40.0);
  T := (A + 1.0 / A) * (1.0 / ASlope - 1.0) + 2.0;
  if T <= 1.0e-9 then Exit(False);
  AQ := 1.0 / Sqrt(T);
  Result := True;
end;

{ the slope a shelf of this Q has at this gain }
function ShelfSlopeOfQ(AGainDB, AQ: Double; out ASlope: Double): Boolean;
var
  A, T: Double;
begin
  ASlope := 1.0;
  if AQ <= 0.0 then Exit(False);
  A := Power(10.0, AGainDB / 40.0);
  T := (1.0 / (AQ * AQ) - 2.0) / (A + 1.0 / A) + 1.0;
  if T <= 1.0e-9 then Exit(False);
  ASlope := 1.0 / T;
  Result := True;
end;

function InRange(V, ALow, AHigh: Double): Boolean; inline;
begin
  Result := (V >= ALow) and (V <= AHigh);
end;

{ the most Q a filter of this kind may have: a shelf or a pass with a high
  Q rings far above its own gain }
function MaxQOf(AKind: TEqKind): Double;
begin
  case AKind of
    ekLowShelf, ekHighShelf: Result := EQ_MAX_SHELF_Q;
    ekLowPass, ekHighPass: Result := EQ_MAX_PASS_Q;
  else
    Result := EQ_MAX_Q;
  end;
end;

function QRangeText(AKind: TEqKind; AQ: Double): string;
begin
  Result := Format('the Q %s is outside %s .. %s', [FormatFloat('0.###', AQ, FLOAT_FMT),
    FormatFloat('0.##', EQ_MIN_Q, FLOAT_FMT), FormatFloat('0.##', MaxQOf(AKind), FLOAT_FMT)]);
end;

{ One Filter line behind its colon. False with AWhy when it is refused;
  AOff: the line says OFF (a switched-off line that cannot be read is no
  reason to refuse the file). False with ASkip (SKIP_*) when the line is one
  to pass over: an unused place ("None"), an all-pass filter. }
function ReadFilter(const ARest: string; out AFilter: TEqFilter; out AWhy: string; out AOff: Boolean;
  out ASkip: string): Boolean;
const
  { the slope of a shelf, dB per octave }
  MIN_SLOPE = 0.1;
  MAX_SLOPE = 48.0;
var
  S, TypeName, U: string;
  P, Q: Integer;
  IsOn, HasQ, HasBW, HasBW60, HasSlope, Corner, IsShelf, Found: Boolean;
  Fc, Gain, QV, BW, Slope, SV, T, Shift: Double;
  Kind: TEqKind;
begin
  Result := False;
  AWhy := '';
  AOff := False;
  ASkip := '';
  AFilter := Default(TEqFilter);
  S := StringReplace(ARest, ',', '.', [rfReplaceAll]);
  P := 1;
  if TakeWord(S, P, 'on') then IsOn := True
  else if TakeWord(S, P, 'off') then IsOn := False
  else
  begin
    AWhy := 'neither ON nor OFF';
    Exit;
  end;
  AOff := not IsOn;
  while (P <= Length(S)) and IsSpace(S[P]) do Inc(P);
  Q := P;
  while (Q <= Length(S)) and (S[Q] in ['a'..'z', 'A'..'Z']) do Inc(Q);
  { a digit written against the letters belongs to the type ("LP1" is a
    filter of the first order, not "LP") }
  if Q > P then
    while (Q <= Length(S)) and (S[Q] in ['0'..'9']) do Inc(Q);
  TypeName := UpperCase(Copy(S, P, Q - P));
  P := Q;
  if TypeName = '' then
  begin
    AWhy := 'no filter type';
    Exit;
  end;

  Corner := False;
  IsShelf := False;
  if (TypeName = 'PK') or (TypeName = 'PEQ') or (TypeName = 'MODAL') then Kind := ekPeak
  else if (TypeName = 'LSC') or (TypeName = 'LS') then begin Kind := ekLowShelf; IsShelf := True; Corner := TypeName = 'LS'; end
  else if (TypeName = 'HSC') or (TypeName = 'HS') then begin Kind := ekHighShelf; IsShelf := True; Corner := TypeName = 'HS'; end
  else if (TypeName = 'LP') or (TypeName = 'LPQ') then Kind := ekLowPass
  else if (TypeName = 'HP') or (TypeName = 'HPQ') then Kind := ekHighPass
  else if TypeName = 'NO' then Kind := ekNotch
  else if TypeName = 'PA' then Kind := ekPeak
  else if TypeName = 'NONE' then
  begin
    ASkip := SKIP_UNUSED;
    Exit;
  end
  else if TypeName = 'AP' then
  begin
    ASkip := SKIP_ALLPASS;
    Exit;
  end
  else
  begin
    if TypeName = 'BP' then
      AWhy := 'a band-pass filter ("BP") is not one the parametric EQ has'
    else if TypeName = 'IIR' then
      AWhy := 'a filter given by its raw coefficients ("IIR") cannot be read; a filter needs a frequency and a Q'
    else if (TypeName = 'LP1') or (TypeName = 'HP1') then
      AWhy := 'a first-order filter ("' + TypeName + '") is not one the parametric EQ has; its low-pass and ' +
        'high-pass are of the second order'
    else
      AWhy := 'the filter type "' + TypeName + '" is not one the parametric EQ has';
    Exit;
  end;

  { a slope right behind a shelf's type: "LS 6dB", "LSC 10.8 dB" }
  HasSlope := False;
  Slope := 0.0;
  if IsShelf then
  begin
    Q := P;
    if TakeNumber(S, Q, Slope) then
    begin
      if not TakeWord(S, Q, 'db') then
      begin
        AWhy := 'the slope has no unit dB';
        Exit;
      end;
      if not InRange(Slope, MIN_SLOPE, MAX_SLOPE) then
      begin
        AWhy := Format('a slope of %s dB per octave is outside %s .. %s',
          [FormatFloat('0.##', Slope, FLOAT_FMT), FormatFloat('0.#', MIN_SLOPE, FLOAT_FMT),
           FormatFloat('0', MAX_SLOPE, FLOAT_FMT)]);
        Exit;
      end;
      HasSlope := True;
      P := Q;
    end;
  end;

  { the frequency: Hz, or kHz (as "k") }
  if not NumberAfter(S, 'fc', Fc, Found, U) then
  begin
    AWhy := 'no frequency (Fc)';
    Exit;
  end;
  if (U = 'khz') or (U = 'k') then Fc := Fc * 1000.0
  else if U <> 'hz' then
  begin
    AWhy := 'the frequency has no unit Hz';
    Exit;
  end;
  if not InRange(Fc, EQ_MIN_HZ, EQ_MAX_HZ) then
  begin
    AWhy := Format('the frequency %s Hz is outside %d Hz .. %d kHz',
      [FormatFloat('0.##', Fc, FLOAT_FMT), Round(EQ_MIN_HZ), Round(EQ_MAX_HZ / 1000)]);
    Exit;
  end;
  Gain := 0.0;
  if Kind in [ekPeak, ekLowShelf, ekHighShelf] then
  begin
    if not NumberAfter(S, 'gain', Gain, Found, U) then
    begin
      AWhy := 'no gain';
      Exit;
    end;
    if (U <> 'db') and not IsNextKey(U) then
    begin
      AWhy := 'the gain has a unit that is not dB';
      Exit;
    end;
    if not InRange(Gain, -EQ_MAX_GAIN_DB, EQ_MAX_GAIN_DB) then
    begin
      AWhy := Format('the gain %s dB is outside -%d .. +%d dB',
        [FormatFloat('0.##', Gain, FLOAT_FMT), Round(EQ_MAX_GAIN_DB), Round(EQ_MAX_GAIN_DB)]);
      Exit;
    end;
  end;
  HasQ := NumberAfter(S, 'q', QV, Found, U);
  if Found and not HasQ then
  begin
    AWhy := 'the Q has no number';
    Exit;
  end;
  HasBW := (not HasQ) and NumberAfter(S, 'oct', BW, Found, U);
  { a width in sixtieths of an octave, as some hardware equalisers count:
    the bandwidth in Hz is Fc x (BW / 60) x sqrt(2) }
  HasBW60 := (not HasQ) and (not HasBW) and NumberAfter(S, 'bw/60', BW, Found, U);
  if HasBW60 then
  begin
    if not InRange(BW, 0.1, 600.0) then
    begin
      AWhy := 'a width (BW/60) outside 0.1 .. 600';
      Exit;
    end;
    QV := 60.0 / (BW * Sqrt(2.0));
    HasQ := True;
  end;

  { a Q in its range before anything is calculated with it }
  if HasQ and not InRange(QV, EQ_MIN_Q, MaxQOf(Kind)) then
  begin
    AWhy := QRangeText(Kind, QV);
    Exit;
  end;

  if IsShelf then
  begin
    { the shelf's slope S: from its Q, from its dB per octave, or the usual one }
    SV := EQ_SHELF_S;
    if HasQ then
    begin
      if Corner and not ShelfSlopeOfQ(Gain, QV, SV) then
      begin
        AWhy := 'no shelf has this Q at this gain';
        Exit;
      end;
    end
    else
    begin
      if HasSlope then SV := Slope / 12.0;
      if not ShelfQOfSlope(Gain, SV, QV) then
      begin
        AWhy := 'no shelf has this slope at this gain';
        Exit;
      end;
    end;
    if Corner then
    begin
      { (the move is looked at before it is made: a tiny slope would move
        the frequency past any number) }
      Shift := Abs(Gain) / 80.0 / SV;
      if Shift > Log10(EQ_MAX_HZ / EQ_MIN_HZ) then
      begin
        AWhy := 'the shelf''s centre frequency comes to lie outside the range';
        Exit;
      end;
      T := Power(10.0, Shift);
      if Kind = ekLowShelf then Fc := Fc * T else Fc := Fc / T;
      if not InRange(Fc, EQ_MIN_HZ, EQ_MAX_HZ) then
      begin
        AWhy := 'the shelf''s centre frequency comes to lie outside the range';
        Exit;
      end;
    end;
  end
  else if not HasQ then
  begin
    if HasBW then
    begin
      if not InRange(BW, 0.01, 10.0) then
      begin
        AWhy := 'a width in octaves outside 0.01 .. 10';
        Exit;
      end;
      T := Power(2.0, BW);
      QV := Sqrt(T) / (T - 1.0);
    end
    else
      case Kind of
        ekPeak:
          begin
            AWhy := 'a peak without Q';
            Exit;
          end;
        ekNotch: QV := EQ_NOTCH_Q;
      else
        QV := EQ_DEFAULT_Q;
      end;
  end;

  if not InRange(QV, EQ_MIN_Q, MaxQOf(Kind)) then
  begin
    AWhy := QRangeText(Kind, QV);
    Exit;
  end;

  AFilter.Kind := Kind;
  AFilter.Enabled := IsOn;
  AFilter.Hz := Fc;
  AFilter.GainDB := Gain;
  AFilter.Q := QV;
  Result := True;
end;

{ the channels a Channel line names }
function ReadScope(const ARest: string): TScope;
var
  L: string;
  P, Q: Integer;
  W: string;
  HasL, HasR: Boolean;
begin
  L := LowerCase(ARest);
  HasL := False;
  HasR := False;
  P := 1;
  while P <= Length(L) do
  begin
    while (P <= Length(L)) and IsSpace(L[P]) do Inc(P);
    Q := P;
    while (Q <= Length(L)) and not IsSpace(L[Q]) do Inc(Q);
    W := Copy(L, P, Q - P);
    if W = 'all' then begin HasL := True; HasR := True; end
    else if (W = 'l') or (W = '1') then HasL := True
    else if (W = 'r') or (W = '2') then HasR := True;
    P := Q;
  end;
  if HasL and HasR then Result := scBoth
  else if HasL then Result := scLeft
  else if HasR then Result := scRight
  else Result := scNone;
end;

function EqProfileFromText(const AText: string; out AProfile: TEqProfile; out AWhy: string;
  ANotes: TStrings): Boolean;
var
  Lines: TStringList;
  I, P, K, Skipped, Unused, CountL, CountR: Integer;
  Line, Cmd, Rest, Why, Skip: string;
  Scope: TScope;
  F: TEqFilter;
  V, PreL, PreR: Double;
  Refused: Boolean;
  Left, Right: TEqSide;
  Found, Off: Boolean;
  Feed: Integer;

  procedure Note(const S: string);
  begin
    if (ANotes <> nil) and (ANotes.Count < 100) then ANotes.Add(S);
  end;

  { a filter onto a side: ON filters are counted for the limit; a filter
    switched off takes a place only while there is room, and gives up its
    place to an ON filter }
  procedure Put(var ASide: TEqSide; var AOn: Integer; ALine: Integer);
  var
    J, K: Integer;
  begin
    if F.Enabled then Inc(AOn);
    if ASide.Count < EQ_MAX_FILTERS then
    begin
      EqAdd(ASide, F);
      Exit;
    end;
    if not F.Enabled then
    begin
      Note(Format('Line %d: a switched-off filter beyond the %d places was passed over.', [ALine, EQ_MAX_FILTERS]));
      Exit;
    end;
    for K := ASide.Count - 1 downto 0 do
      if not ASide.Filters[K].Enabled then
      begin
        for J := K to ASide.Count - 2 do ASide.Filters[J] := ASide.Filters[J + 1];
        Dec(ASide.Count);
        EqAdd(ASide, F);
        Note(Format('Line %d: a switched-off filter was passed over to make room.', [ALine]));
        Exit;
      end;
    { full of ON filters: the count is above the limit and the file is refused }
  end;

begin
  Result := False;
  AWhy := '';
  AProfile := EqFlatProfile;
  if Length(AText) > EQ_TEXT_MAX_BYTES then
  begin
    AWhy := 'The file is too large to be an EQ profile.';
    Exit;
  end;
  { a text has no zero bytes: this is a sound file, a program's own
    settings format or another file that is no text }
  if Pos(#0, AText) > 0 then
  begin
    AWhy := 'This is not a text file. A profile is a text file with lines such as "Preamp: -6 dB" and ' +
      '"Filter 1: ON PK Fc 100 Hz Gain -3 dB Q 2".';
    Exit;
  end;
  Unused := 0;
  Left := Default(TEqSide);
  Right := Default(TEqSide);
  CountL := 0;
  CountR := 0;
  PreL := 0.0;
  PreR := 0.0;
  Scope := scBoth;
  Skipped := 0;
  Found := False;
  Feed := EQ_XFEED_OFF;
  Lines := TStringList.Create;
  try
    Lines.Text := AText;
    if Lines.Count > EQ_TEXT_MAX_LINES then
    begin
      AWhy := 'The file has too many lines to be an EQ profile.';
      Exit;
    end;
    for I := 0 to Lines.Count - 1 do
    begin
      Line := Lines[I];
      P := Pos('#', Line);
      { the one comment that says something: the profile's crossfeed }
      if (P > 0) and (Trim(Copy(Line, 1, P - 1)) = '') then
      begin
        Rest := Trim(Copy(Line, P + 1, MaxInt));
        if AnsiStartsText(EQ_CROSSFEED_NOTE + ':', Rest) and
           EqCrossfeedFromName(Copy(Rest, Length(EQ_CROSSFEED_NOTE) + 2, MaxInt), K) then
          Feed := K;
      end;
      if P > 0 then Line := Copy(Line, 1, P - 1);
      Line := Trim(Line);
      if Line = '' then Continue;
      P := Pos(':', Line);
      if P = 0 then
      begin
        { a line without a colon is a note - but for the commands that take
          nothing after them ("Else", "EndIf") }
        Cmd := LowerCase(Line);
        if (Cmd <> 'else') and (Cmd <> 'endif') then Cmd := '';
        Rest := '';
      end
      else
      begin
        Cmd := LowerCase(Trim(Copy(Line, 1, P - 1)));
        Rest := Copy(Line, P + 1, MaxInt);
      end;
      Refused := False;
      for K := 0 to High(REFUSED_COMMANDS) do
        if Cmd = REFUSED_COMMANDS[K] then
        begin
          Refused := True;
          AWhy := Format('Line %d: %s.', [I + 1, REFUSED_WHY[K]]);
        end;
      if Refused then Exit;
      if P = 0 then
      begin
        Inc(Skipped);
        Continue;
      end;

      if Cmd = 'preamp' then
      begin
        Rest := StringReplace(Rest, ',', '.', [rfReplaceAll]);
        K := 1;
        if not TakeNumber(Rest, K, V) then
        begin
          AWhy := Format('Line %d: the preamp has no number.', [I + 1]);
          Exit;
        end;
        { (one line beyond any sense is refused before the lines are added up) }
        if not InRange(V, -100.0, 100.0) then
        begin
          AWhy := Format('Line %d: a preamp of %s dB is far outside %d .. +%d dB.',
            [I + 1, FormatFloat('0.##', V, FLOAT_FMT), Round(EQ_MIN_PREAMP_DB), Round(EQ_MAX_PREAMP_DB)]);
          Exit;
        end;
        if Scope in [scLeft, scBoth] then PreL := PreL + V;
        if Scope in [scRight, scBoth] then PreR := PreR + V;
        if Scope <> scNone then Found := True;
      end
      else if Cmd = 'channel' then
      begin
        Scope := ReadScope(Rest);
        if Scope = scNone then Note(Format('Line %d: channels other than left and right are not used.', [I + 1]));
      end
      else if Cmd = 'device' then
        Note(Format('Line %d: the device line is not used; the profile holds for every device.', [I + 1]))
      else if Cmd = 'delay' then
        { a delay shifts the time of a channel and changes no level }
        Note(Format('Line %d: a delay ' + EQ_NOTE_NOT_APPLIED + '; the parametric EQ changes levels, not timing.', [I + 1]))
      else if (Copy(Cmd, 1, 6) = 'filter') and
              ((Length(Cmd) = 6) or (Trim(Copy(Cmd, 7, MaxInt)) = '') or
               (StrToIntDef(Trim(Copy(Cmd, 7, MaxInt)), -1) >= 0)) then
      begin
        if Scope = scNone then Continue;
        if not ReadFilter(Rest, F, Why, Off, Skip) then
        begin
          if Skip = SKIP_UNUSED then
          begin
            Inc(Unused);
            Continue;
          end;
          if Skip = SKIP_ALLPASS then
          begin
            Note(Format('Line %d: an all-pass filter ' + EQ_NOTE_NOT_APPLIED + '; it turns only the phase.', [I + 1]));
            Continue;
          end;
          { a switched-off line that cannot be read is a place nobody filled
            in, as Equalizer APO takes it }
          if Off then
          begin
            Note(Format('Line %d: a switched-off filter that cannot be used was passed over (%s).', [I + 1, Why]));
            Continue;
          end;
          AWhy := Format('Line %d: %s.', [I + 1, Why]);
          Exit;
        end;
        Found := True;
        if Scope in [scLeft, scBoth] then Put(Left, CountL, I + 1);
        if Scope in [scRight, scBoth] then Put(Right, CountR, I + 1);
      end
      else
        Inc(Skipped);
    end;
  finally
    Lines.Free;
  end;

  if CountL > EQ_MAX_FILTERS then
  begin
    AWhy := Format('The profile has %d filters for the left channel; %d is the most.', [CountL, EQ_MAX_FILTERS]);
    Exit;
  end;
  if CountR > EQ_MAX_FILTERS then
  begin
    AWhy := Format('The profile has %d filters for the right channel; %d is the most.', [CountR, EQ_MAX_FILTERS]);
    Exit;
  end;
  if not Found then
  begin
    { (a list of coefficients for a DSP box: "biquad1, b0=..., b1=...") }
    if (Pos('biquad', LowerCase(AText)) > 0) and (Pos('b0', LowerCase(AText)) > 0) then
      AWhy := 'No filter was found: the file holds filter coefficients, which cannot be read. A profile has ' +
        'lines such as "Filter 1: ON PK Fc 100 Hz Gain -3 dB Q 2".'
    else
      AWhy := 'No filter and no preamp were found: this is not an EQ profile. A profile has lines such ' +
        'as "Preamp: -6 dB" and "Filter 1: ON PK Fc 100 Hz Gain -3 dB Q 2".';
    Exit;
  end;
  if Unused > 0 then Note(Format('%d unused filter places ("None") were passed over.', [Unused]));
  if Abs(PreL - PreR) > 0.0005 then
  begin
    AWhy := 'The profile has a different preamp for left and right, which a profile here cannot hold.';
    Exit;
  end;
  if not InRange(PreL, EQ_MIN_PREAMP_DB, EQ_MAX_PREAMP_DB) then
  begin
    AWhy := Format('The preamp of %s dB is outside %d .. +%d dB.',
      [FormatFloat('0.##', PreL, FLOAT_FMT), Round(EQ_MIN_PREAMP_DB), Round(EQ_MAX_PREAMP_DB)]);
    Exit;
  end;
  if Skipped > 0 then Note(Format('%d lines that are no part of a profile were passed over.', [Skipped]));

  AProfile.PreampDB := PreL;
  AProfile.Crossfeed := Feed;
  AProfile.Left := Left;
  AProfile.Right := Right;
  { the same filters for both channels: one list }
  AProfile.Split := not EqSameSide(Left, Right);
  if not AProfile.Split then AProfile.Right := Default(TEqSide);
  { what the automatic headroom can take off again is the most it may add }
  V := EqMaxBoostDB(AProfile);
  if V > EQ_MAX_BOOST_DB + 0.005 then
  begin
    AWhy := Format('The profile raises the level by up to %s dB somewhere; +%d dB is the most. A lower preamp ' +
      'makes room.', [FormatFloat('0.0', V, FLOAT_FMT), Round(EQ_MAX_BOOST_DB)]);
    AProfile := EqFlatProfile;
    Exit;
  end;
  Result := True;
end;

function FilterLine(ANumber: Integer; const F: TEqFilter): string;
const
  NAMES: array[TEqKind] of string = ('PK', 'LSC', 'HSC', 'LPQ', 'HPQ', 'NO');
begin
  Result := Format('Filter %d: %s %s Fc %s Hz', [ANumber, BoolToStr(F.Enabled, 'ON', 'OFF'), NAMES[F.Kind],
    FormatFloat('0.##', F.Hz, FLOAT_FMT)]);
  if F.Kind in [ekPeak, ekLowShelf, ekHighShelf] then
    Result := Result + Format(' Gain %s dB', [FormatFloat('0.0#', F.GainDB, FLOAT_FMT)]);
  Result := Result + ' Q ' + FormatFloat('0.00#', F.Q, FLOAT_FMT);
end;

const
  CROSSFEED_NAMES: array[EQ_XFEED_OFF..EQ_XFEED_STRONG] of string = ('off', 'light', 'medium', 'strong');

function EqCrossfeedName(ALevel: Integer): string;
begin
  if (ALevel < EQ_XFEED_OFF) or (ALevel > EQ_XFEED_STRONG) then ALevel := EQ_XFEED_OFF;
  Result := CROSSFEED_NAMES[ALevel];
end;

function EqCrossfeedFromName(const AText: string; out ALevel: Integer): Boolean;
var
  I: Integer;
  S: string;
begin
  ALevel := EQ_XFEED_OFF;
  S := LowerCase(Trim(AText));
  for I := EQ_XFEED_OFF to EQ_XFEED_STRONG do
    if S = CROSSFEED_NAMES[I] then
    begin
      ALevel := I;
      Exit(True);
    end;
  Result := False;
end;

function EqProfileToText(const AProfile: TEqProfile): string;
var
  P: TEqProfile;
  I, N: Integer;
  SL: TStringList;
begin
  P := AProfile;
  EqSanitize(P);
  SL := TStringList.Create;
  try
    SL.LineBreak := #13#10;
    SL.Add('Preamp: ' + FormatFloat('0.0#', P.PreampDB, FLOAT_FMT) + ' dB');
    if P.Crossfeed <> EQ_XFEED_OFF then
      SL.Add('# ' + EQ_CROSSFEED_NOTE + ': ' + EqCrossfeedName(P.Crossfeed));
    N := 0;
    if P.Split then SL.Add('Channel: L');
    for I := 0 to P.Left.Count - 1 do
    begin
      Inc(N);
      SL.Add(FilterLine(N, P.Left.Filters[I]));
    end;
    if P.Split then
    begin
      SL.Add('Channel: R');
      for I := 0 to P.Right.Count - 1 do
      begin
        Inc(N);
        SL.Add(FilterLine(N, P.Right.Filters[I]));
      end;
    end;
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

function EqTextOfBytes(const ABytes: TBytes): string;
var
  N, I: Integer;
  W: UnicodeString;
  Valid: Boolean;
  C: Byte;
  Need: Integer;
begin
  Result := '';
  N := Length(ABytes);
  if N = 0 then Exit;
  if N > EQ_TEXT_MAX_BYTES * 2 then N := EQ_TEXT_MAX_BYTES * 2;
  { UTF-16 with its mark }
  if (N >= 2) and (((ABytes[0] = $FF) and (ABytes[1] = $FE)) or ((ABytes[0] = $FE) and (ABytes[1] = $FF))) then
  begin
    W := '';
    SetLength(W, (N - 2) div 2);
    for I := 0 to Length(W) - 1 do
      if ABytes[0] = $FF then W[I + 1] := WideChar(ABytes[2 + 2 * I] or (ABytes[3 + 2 * I] shl 8))
      else W[I + 1] := WideChar(ABytes[3 + 2 * I] or (ABytes[2 + 2 * I] shl 8));
    Exit(UTF8Encode(W));
  end;
  I := 0;
  if (N >= 3) and (ABytes[0] = $EF) and (ABytes[1] = $BB) and (ABytes[2] = $BF) then I := 3;
  SetLength(Result, N - I);
  if N - I > 0 then Move(ABytes[I], Result[1], N - I);
  { bytes that are no UTF-8: each one as its Latin-1 character }
  Valid := True;
  Need := 0;
  for I := 1 to Length(Result) do
  begin
    C := Ord(Result[I]);
    if Need > 0 then
    begin
      if (C and $C0) <> $80 then begin Valid := False; Break; end;
      Dec(Need);
    end
    else if C >= $80 then
    begin
      if (C and $E0) = $C0 then Need := 1
      else if (C and $F0) = $E0 then Need := 2
      else if (C and $F8) = $F0 then Need := 3
      else begin Valid := False; Break; end;
    end;
  end;
  if Need > 0 then Valid := False;
  if not Valid then
  begin
    W := '';
    SetLength(W, Length(Result));
    for I := 1 to Length(Result) do W[I] := WideChar(Ord(Result[I]));
    Result := UTF8Encode(W);
  end;
end;

function EqNameOfFile(const AFileName: string): string;
const
  TAILS: array[0..2] of string = (' parametriceq', ' parametric eq', ' fixedbandeq');
var
  I: Integer;
begin
  Result := ExtractFileName(AFileName);
  { a name that is its ending alone (".txt") is no name }
  if (Result <> '') and (Result[1] = '.') and (LastDelimiter('.', Result) = 1) then Result := ''
  else Result := Trim(ChangeFileExt(Result, ''));
  for I := 0 to High(TAILS) do
    if (Length(Result) > Length(TAILS[I])) and
       (LowerCase(Copy(Result, Length(Result) - Length(TAILS[I]) + 1, MaxInt)) = TAILS[I]) then
      Result := Trim(Copy(Result, 1, Length(Result) - Length(TAILS[I])));
  if Result = '' then Result := 'Profile';
end;

end.
