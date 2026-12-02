unit ALCueCodePage;

{ ==============================================================================
  AulumicNS - ALCueCodePage
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Which code page a text is written in that is neither UTF-8 nor UTF-16: a
  cue sheet of an older rip is often in the code page of the PC it was made
  on (Cyrillic, Japanese, Chinese ...), which need not be this one's.

  GuessTextCodePage decides in three steps:
    1. A code page in which the bytes are no valid text is left out.
    2. The caller's test (ATest: does the text read this way name a file
       that is there?) settles it: the first code page that passes wins.
    3. Else the text itself: every code page gets a score, the logarithm of
       how likely its bytes are in a text of that code page - which letters,
       and whether they stand in whole words (Cyrillic) or between plain
       letters (accented Latin). The best one wins only when it is clearly
       ahead of the system's code page; two Latin code pages are too alike
       to tell apart, so the system's stays between them.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, Classes;

const
  CP_TEXT_UTF8 = 65001;
  // The code pages that are tried beside the system's, in the order that
  // settles a tie
  GUESS_CODE_PAGES: array[0..6] of Integer = (1251, 932, 936, 950, 949, 1252, 1250);

type
  // The text read in one code page: does it fit what the caller knows?
  TCodePageTest = function(const AText: string): Boolean of object;

// AData as UTF-8 text when it is valid text of ACodePage (False: it is not, or
// the code page is not installed; AText is then the best Windows can make of it)
function DecodeInCodePage(const AData: TBytes; ACodePage: Integer; out AText: string): Boolean;
// How well AData fits ACodePage (higher is better; for comparing code pages on
// the same bytes). AKnown: False for a code page this unit has no measure for.
function CodePageScore(const AData: TBytes; ACodePage: Integer; out AKnown: Boolean): Double;
// The code page of AData. ASystemPage: the code page of this PC (GetACP; a
// parameter so that a test can stand in for any PC). ATest may be nil.
function GuessTextCodePage(const AData: TBytes; ASystemPage: Integer; ATest: TCodePageTest): Integer;
// "Cyrillic (Windows-1251)" for the log and the settings
function CodePageName(ACodePage: Integer): string;

implementation

uses
  Windows, Math;

const
  CT1 = 1;                 // GetStringTypeW: the kind of a character
  T_UPPER = $0001;
  T_LOWER = $0002;
  T_ALPHA = $0100;
  FLAG_INVALID = $00000008;  // MultiByteToWideChar: fail on invalid bytes
  // the best code page must be this far ahead of the system's: in all, and
  // for every byte that is not plain ASCII
  MARGIN_TOTAL = 4.0;
  MARGIN_PER_BYTE = 0.15;
  // about how many plain characters a text chooses from
  PLAIN_CHOICES = 64;

type
  TByteKind = (bkLower, bkUpper, bkOther, bkNone);
  TSingleTable = record
    Page: Integer;
    Kinds: array[128..255] of TByteKind;
    Lower, Upper, Other: Integer;
  end;

var
  TableLock: TRTLCriticalSection;
  Tables: array of TSingleTable;

function IsLatinPage(ACodePage: Integer): Boolean;
begin
  Result := (ACodePage = 1250) or (ACodePage = 1252) or (ACodePage = 1254) or
    (ACodePage = 1257) or (ACodePage = 1258) or (ACodePage = 28591) or (ACodePage = 28592);
end;

function IsDoubleBytePage(ACodePage: Integer): Boolean;
begin
  Result := (ACodePage = 932) or (ACodePage = 936) or (ACodePage = 950) or (ACodePage = 949);
end;

function CodePageName(ACodePage: Integer): string;
begin
  case ACodePage of
    1250: Result := 'Central European (Windows-1250)';
    1251: Result := 'Cyrillic (Windows-1251)';
    1252: Result := 'Western (Windows-1252)';
    932: Result := 'Japanese (Shift-JIS)';
    936: Result := 'Chinese, simplified (GBK)';
    950: Result := 'Chinese, traditional (Big5)';
    949: Result := 'Korean (code page 949)';
    CP_TEXT_UTF8: Result := 'UTF-8';
  else
    Result := 'code page ' + IntToStr(ACodePage);
  end;
end;

function ToWide(const AData: TBytes; ACodePage: Integer; AFlags: DWORD; out W: UnicodeString): Boolean;
var
  N, R: Integer;
begin
  W := '';
  N := Length(AData);
  if N = 0 then
    Exit(True);
  SetLength(W, N);
  R := MultiByteToWideChar(ACodePage, AFlags, PAnsiChar(@AData[0]), N, PWideChar(W), N);
  Result := R > 0;
  if R < 0 then
    R := 0;
  SetLength(W, R);
end;

function DecodeInCodePage(const AData: TBytes; ACodePage: Integer; out AText: string): Boolean;
var
  W: UnicodeString;
  I: Integer;
  C: Word;
begin
  AText := '';
  if Length(AData) = 0 then
    Exit(True);
  if (ACodePage <= 0) or not IsValidCodePage(ACodePage) then
    Exit(False);
  Result := ToWide(AData, ACodePage, FLAG_INVALID, W);
  if Result then
  begin
    // bytes without a meaning come out as control codes, as the mark for
    // "no such character" or in the private range
    for I := 1 to Length(W) do
    begin
      C := Ord(W[I]);
      if ((C >= $80) and (C <= $9F)) or (C = $FFFD) or ((C >= $E000) and (C <= $F8FF)) then
      begin
        Result := False;
        Break;
      end;
    end;
  end
  else
    ToWide(AData, ACodePage, 0, W);
  AText := UTF8Encode(W);
end;

// The kinds of the upper half of a single-byte code page, made once
function SingleTable(ACodePage: Integer; out ATable: TSingleTable): Boolean;
var
  I, B: Integer;
  One: AnsiChar;
  W: array[0..3] of WideChar;
  T: Word;
  Info: TCPInfo;
begin
  Result := False;
  EnterCriticalSection(TableLock);
  try
    for I := 0 to High(Tables) do
      if Tables[I].Page = ACodePage then
      begin
        ATable := Tables[I];
        Exit(True);
      end;
    if (not IsValidCodePage(ACodePage)) or (not GetCPInfo(ACodePage, Info)) or (Info.MaxCharSize <> 1) then
      Exit;
    ATable := Default(TSingleTable);
    ATable.Page := ACodePage;
    for B := 128 to 255 do
    begin
      One := AnsiChar(B);
      ATable.Kinds[B] := bkNone;
      if MultiByteToWideChar(ACodePage, FLAG_INVALID, @One, 1, @W[0], 4) <> 1 then
        Continue;
      if ((Ord(W[0]) >= $80) and (Ord(W[0]) <= $9F)) or (Ord(W[0]) = $FFFD) or
         ((Ord(W[0]) >= $E000) and (Ord(W[0]) <= $F8FF)) then
        Continue;
      T := 0;
      if not GetStringTypeW(CT1, @W[0], 1, @T) then
        Continue;
      if (T and T_UPPER) <> 0 then
      begin
        ATable.Kinds[B] := bkUpper;
        Inc(ATable.Upper);
      end
      else if (T and (T_LOWER or T_ALPHA)) <> 0 then
      begin
        // a script without capitals counts as small letters
        ATable.Kinds[B] := bkLower;
        Inc(ATable.Lower);
      end
      else
      begin
        ATable.Kinds[B] := bkOther;
        Inc(ATable.Other);
      end;
    end;
    SetLength(Tables, Length(Tables) + 1);
    Tables[High(Tables)] := ATable;
    Result := True;
  finally
    LeaveCriticalSection(TableLock);
  end;
end;

// Does the text have a word of three or more letters, all of them beyond
// ASCII? A script of its own writes such words; a Latin text hardly ever
// does (two accented letters side by side happen: one short word is no sign).
function HasScriptWord(const AData: TBytes; const ATable: TSingleTable): Boolean;
var
  I, Run: Integer;
  V: Byte;
  Plain: Boolean;
begin
  Result := False;
  Run := 0;
  Plain := False;
  for I := 0 to Length(AData) do
  begin
    if I < Length(AData) then V := AData[I] else V := 32;
    if (V >= 128) and (ATable.Kinds[V] in [bkLower, bkUpper]) then
      Inc(Run)
    else if ((V >= Ord('A')) and (V <= Ord('Z'))) or ((V >= Ord('a')) and (V <= Ord('z'))) then
      Plain := True
    else
    begin
      if (Run >= 3) and not Plain then
        Exit(True);
      Run := 0;
      Plain := False;
    end;
  end;
end;

// A single-byte code page: which letters, and where they stand. In a script of
// its own (Cyrillic, Greek) the letters fill whole words; in a Latin code page
// they stand between plain letters.
function SingleScore(const AData: TBytes; const ATable: TSingleTable; ALatin: Boolean): Double;
const
  P_LOWER = 0.85;
  P_UPPER = 0.12;
  P_OTHER = 0.03;
  P_NONE = 0.0005;
var
  N, I, A, B, K, High_, Plain: Integer;
  PLo, PUp, PRun, PMixed, PAlone, PWord: Double;

  function IsLetter(AIndex: Integer): Boolean;
  var
    V: Byte;
  begin
    V := AData[AIndex];
    if V < 128 then
      Result := ((V >= Ord('A')) and (V <= Ord('Z'))) or ((V >= Ord('a')) and (V <= Ord('z')))
    else
      Result := ATable.Kinds[V] in [bkLower, bkUpper];
  end;

begin
  Result := 0;
  N := Length(AData);
  PLo := P_LOWER;
  PUp := P_UPPER;
  if ATable.Upper = 0 then
    PLo := P_LOWER + P_UPPER;
  if ALatin then
  begin
    PRun := 0.04; PMixed := 0.90; PAlone := 0.06;
  end
  else
  begin
    PRun := 0.90; PMixed := 0.02; PAlone := 0.08;
  end;
  I := 0;
  while I < N do
  begin
    if not IsLetter(I) then
    begin
      if AData[I] >= 128 then
      begin
        if ATable.Kinds[AData[I]] = bkOther then
          Result := Result + Ln(P_OTHER / Max(1, ATable.Other))
        else
          Result := Result + Ln(P_NONE);
      end;
      Inc(I);
      Continue;
    end;
    // a word: the letters from A to B - 1
    A := I;
    B := I;
    High_ := 0;
    Plain := 0;
    while (B < N) and IsLetter(B) do
    begin
      if AData[B] >= 128 then Inc(High_) else Inc(Plain);
      Inc(B);
    end;
    if High_ > 0 then
    begin
      if Plain > 0 then PWord := PMixed
      else if High_ >= 2 then PWord := PRun
      else PWord := PAlone;
      for K := A to B - 1 do
        if AData[K] >= 128 then
        begin
          if ATable.Kinds[AData[K]] = bkUpper then
            Result := Result + Ln(PUp / Max(1, ATable.Upper) * PWord)
          else
            Result := Result + Ln(PLo / Max(1, ATable.Lower) * PWord);
        end;
    end;
    I := B;
  end;
end;

// A double-byte code page: each pair by the part of the code page it lies in.
// The parts that ordinary text uses are small, so text of another code page
// falls outside them. And its characters stand in rows: one pair alone
// between plain letters is an accented letter of a Latin text read wrongly.
function DoubleScore(const AData: TBytes; ACodePage: Integer): Double;
const
  P_ROW = 0.90;
  P_IN_WORD = 0.02;
  P_ALONE = 0.08;
var
  N, I, K, Count: Integer;
  L, T: Byte;
  P: Double;
  Pos_, Len_: array of Integer;

  procedure Token(APos, ALen: Integer);
  begin
    if Count >= Length(Pos_) then
    begin
      SetLength(Pos_, Count * 2 + 64);
      SetLength(Len_, Count * 2 + 64);
    end;
    Pos_[Count] := APos;
    Len_[Count] := ALen;
    Inc(Count);
  end;

  function PlainLetter(AIndex: Integer): Boolean;
  begin
    Result := (AIndex >= 0) and (AIndex < N) and
      (((AData[AIndex] >= Ord('A')) and (AData[AIndex] <= Ord('Z'))) or
       ((AData[AIndex] >= Ord('a')) and (AData[AIndex] <= Ord('z'))));
  end;

begin
  Result := 0;
  N := Length(AData);
  Pos_ := nil;
  Len_ := nil;
  Count := 0;
  I := 0;
  while I < N do
  begin
    L := AData[I];
    if L < 128 then
    begin
      Inc(I);
      Continue;
    end;
    // the narrow katakana of Shift-JIS are single bytes
    if (ACodePage = 932) and (L >= $A1) and (L <= $DF) then
    begin
      Result := Result + Ln(0.02 / 63);
      Token(I, 1);
      Inc(I);
      Continue;
    end;
    if I + 1 >= N then
    begin
      Result := Result + Ln(0.0005);
      Inc(I);
      Continue;
    end;
    T := AData[I + 1];
    case ACodePage of
      932:
        if (L = $82) and (T >= $9F) and (T <= $F1) then P := 0.25 / 83            // hiragana
        else if (L = $83) and (T >= $40) and (T <= $96) then P := 0.25 / 86       // katakana
        else if ((L = $88) and (T >= $9F)) or ((L >= $89) and (L <= $97)) or
                ((L = $98) and (T <= $72)) then P := 0.33 / 2965                  // the common kanji
        else if ((L = $98) and (T >= $9F)) or ((L >= $99) and (L <= $9F)) or
                ((L >= $E0) and (L <= $E9)) or ((L = $EA) and (T <= $A4)) then P := 0.05 / 3390
        else if (L = $81) or ((L = $82) and (T >= $4F) and (T <= $9A)) then P := 0.08 / 250
        else P := 0.02 / 3000;
      936:
        if (L >= $B0) and (L <= $D7) and (T >= $A1) then P := 0.80 / 3755          // the common characters
        else if (L >= $D8) and (L <= $F7) and (T >= $A1) then P := 0.08 / 3008
        else if (L >= $A1) and (L <= $A9) and (T >= $A1) then P := 0.07 / 846      // signs, wide letters
        else P := 0.05 / 14000;
      950:
        if (L >= $A4) and (L <= $C6) then P := 0.82 / 5401                         // the common characters
        else if (L >= $C9) and (L <= $F9) then P := 0.08 / 7652
        else if (L >= $A1) and (L <= $A3) then P := 0.07 / 470
        else P := 0.03 / 1000;
    else
      // 949
      if (L >= $B0) and (L <= $C8) and (T >= $A1) then P := 0.88 / 2350            // hangul
      else if (L >= $A1) and (L <= $AC) and (T >= $A1) then P := 0.05 / 1000
      else if (L >= $CA) and (L <= $FD) and (T >= $A1) then P := 0.04 / 4888
      else P := 0.03 / 8822;
    end;
    Result := Result + Ln(P);
    // the second byte of a pair may be a plain letter, which costs a
    // single-byte code page nothing: counted the same way here
    if T < 128 then
      Result := Result + Ln(PLAIN_CHOICES);
    Token(I, 2);
    Inc(I, 2);
  end;
  // where each character stands
  for K := 0 to Count - 1 do
    if ((K > 0) and (Pos_[K - 1] + Len_[K - 1] = Pos_[K])) or
       ((K < Count - 1) and (Pos_[K] + Len_[K] = Pos_[K + 1])) then
      Result := Result + Ln(P_ROW)
    else if PlainLetter(Pos_[K] - 1) or PlainLetter(Pos_[K] + Len_[K]) then
      Result := Result + Ln(P_IN_WORD)
    else
      Result := Result + Ln(P_ALONE);
end;

function CodePageScore(const AData: TBytes; ACodePage: Integer; out AKnown: Boolean): Double;
var
  Table: TSingleTable;
begin
  Result := 0;
  AKnown := False;
  if IsDoubleBytePage(ACodePage) then
  begin
    AKnown := True;
    Exit(DoubleScore(AData, ACodePage));
  end;
  if SingleTable(ACodePage, Table) then
  begin
    AKnown := True;
    Result := SingleScore(AData, Table, IsLatinPage(ACodePage));
  end;
end;

function GuessTextCodePage(const AData: TBytes; ASystemPage: Integer; ATest: TCodePageTest): Integer;
var
  Pages: array of Integer;
  Valid, Known: array of Boolean;
  Scores: array of Double;
  Texts: array of string;
  Order: array of Integer;
  I, J, K, N, HighBytes, Best: Integer;
  SysUsable: Boolean;
  Table: TSingleTable;

  procedure AddPage(APage: Integer);
  var
    M: Integer;
  begin
    for M := 0 to High(Pages) do
      if Pages[M] = APage then
        Exit;
    if (APage <= 0) or (APage = CP_TEXT_UTF8) or not IsValidCodePage(APage) then
      Exit;
    SetLength(Pages, Length(Pages) + 1);
    Pages[High(Pages)] := APage;
  end;

begin
  Result := ASystemPage;
  HighBytes := 0;
  for I := 0 to High(AData) do
    if AData[I] >= 128 then
      Inc(HighBytes);
  // plain ASCII reads the same in every code page
  if HighBytes = 0 then
    Exit;

  Pages := nil;
  AddPage(ASystemPage);
  for I := 0 to High(GUESS_CODE_PAGES) do
    AddPage(GUESS_CODE_PAGES[I]);
  N := Length(Pages);
  if N = 0 then
    Exit;
  SetLength(Valid, N);
  SetLength(Known, N);
  SetLength(Scores, N);
  SetLength(Texts, N);
  for I := 0 to N - 1 do
  begin
    Valid[I] := DecodeInCodePage(AData, Pages[I], Texts[I]);
    Scores[I] := CodePageScore(AData, Pages[I], Known[I]);
  end;
  SysUsable := (Pages[0] = ASystemPage) and Valid[0];

  // the candidates in the order they are asked: the system's code page, then
  // the others from the best score down
  SetLength(Order, N);
  K := 0;
  if Pages[0] = ASystemPage then
  begin
    Order[0] := 0;
    K := 1;
  end;
  for I := K to N - 1 do
    Order[I] := I;
  for I := K to N - 2 do
    for J := I + 1 to N - 1 do
      if Known[Order[J]] and ((not Known[Order[I]]) or (Scores[Order[J]] > Scores[Order[I]])) then
      begin
        Best := Order[I];
        Order[I] := Order[J];
        Order[J] := Best;
      end;

  // what the caller knows settles it
  if Assigned(ATest) then
    for I := 0 to N - 1 do
      if Valid[Order[I]] and ATest(Texts[Order[I]]) then
        Exit(Pages[Order[I]]);

  // the text itself: the best of the valid ones this unit can measure
  Best := -1;
  for I := 0 to N - 1 do
    if Valid[I] and Known[I] and ((Best < 0) or (Scores[I] > Scores[Best])) then
      Best := I;
  if Best < 0 then
    Exit;
  if not SysUsable then
    Exit(Pages[Best]);
  if Pages[Best] = ASystemPage then
    Exit;
  // a system code page without a measure stays: there is nothing to compare
  if not Known[0] then
    Exit;
  // two Latin code pages differ in too few letters to be told apart
  if IsLatinPage(ASystemPage) and IsLatinPage(Pages[Best]) then
    Exit;
  // a script of its own must show a word of its own
  if (not IsDoubleBytePage(Pages[Best])) and (not IsLatinPage(Pages[Best])) and
     SingleTable(Pages[Best], Table) and not HasScriptWord(AData, Table) then
    Exit;
  if Scores[Best] - Scores[0] >= Max(MARGIN_TOTAL, MARGIN_PER_BYTE * HighBytes) then
    Result := Pages[Best];
end;

initialization
  InitCriticalSection(TableLock);

finalization
  DoneCriticalSection(TableLock);

end.
