unit TestEqText;

{$mode objfpc}{$H+}
{$MINFPCONSTPREC 64}

{ ==============================================================================
  AulumicNS tests - TestEqText
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Equalizer profiles as text (AuEqText): a headphone profile as the tools
  write it, blocks for left and right, every form of a shelf as the filter
  Equalizer APO makes of it, the passes and the notch, what is passed over
  and what is refused with its reason, writing and reading again, the text
  of a file's bytes, and text that is no profile at all.
  =============================================================================}

interface

uses
  Classes, SysUtils, Math, fpcunit, testregistry, AuParamEq, AuEqText;

type
  TTestEqText = class(TTestCase)
  private
    function Read(const AText: string): TEqProfile;
    procedure Refused(const AText, APartOfWhy: string);
  published
    procedure AHeadphoneProfileIsRead;
    procedure LeftAndRightHaveTheirBlocks;
    procedure EveryFormOfAShelfIsItsFilter;
    procedure PassesNotchAndWidths;
    procedure TheLooseFormsAreRead;
    procedure WhatIsRefusedSaysWhy;
    procedure WritingAndReadingGiveTheSameProfile;
    procedure TheTextOfAFilesBytes;
    procedure TheNameOfAFile;
    procedure TextThatIsNoProfileRaisesNothing;
    procedure ExtremeShelvesAndPreampsAreRefusedNotRaised;
    procedure TheUnitOfAFrequencyIsRead;
    procedure SwitchedOffPlaceholdersArePassedOver;
    procedure NoteLinesArePassedOver;
    procedure AProfileMayRaiseTheLevelByAtMost24dB;
    procedure AQWithoutANumberIsRefused;
    procedure ARoomCorrectionExportIsRead;
    procedure WhatChangesOnlyPhaseOrTimeIsPassedOver;
    procedure OlderAndLooserFormsOfAFilterLine;
    procedure WhatCannotBeHeldIsRefusedInPlainWords;
    procedure TheCrossfeedIsACommentLineOfTheProfile;
  end;

implementation

const
  NL = #13#10;
  AUTOEQ =
    'Preamp: -6.2 dB' + #10 +
    'Filter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70' + #10 +
    'Filter 2: ON PK Fc 178 Hz Gain -2.1 dB Q 0.85' + #10 +
    'Filter 3: ON PK Fc 1450 Hz Gain 1.8 dB Q 1.20' + #10 +
    'Filter 4: ON PK Fc 3200 Hz Gain -3.4 dB Q 2.50' + #10 +
    'Filter 5: ON HSC Fc 10000 Hz Gain -2.5 dB Q 0.70' + #10;

function TTestEqText.Read(const AText: string): TEqProfile;
var
  Why: string;
begin
  if not EqProfileFromText(AText, Result, Why) then
    Fail('Refused: ' + Why + ' <- ' + AText);
  AssertFalse('What is read needs no correcting', EqSanitize(Result));
end;

procedure TTestEqText.Refused(const AText, APartOfWhy: string);
var
  P: TEqProfile;
  Why: string;
begin
  AssertFalse('Must be refused: ' + AText, EqProfileFromText(AText, P, Why));
  AssertTrue(Format('The reason names it ("%s" in "%s")', [APartOfWhy, Why]),
    Pos(LowerCase(APartOfWhy), LowerCase(Why)) > 0);
  AssertTrue('A refused text leaves a profile that does nothing', EqDoesNothing(P, 48000));
end;

procedure TTestEqText.AHeadphoneProfileIsRead;
var
  P: TEqProfile;
begin
  P := Read(AUTOEQ);
  AssertEquals(-6.2, P.PreampDB, 1e-9);
  AssertFalse('One list for both channels', P.Split);
  AssertEquals(5, P.Left.Count);
  AssertEquals(0, P.Right.Count);
  AssertTrue(P.Left.Filters[0].Kind = ekLowShelf);
  AssertEquals(105.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(6.5, P.Left.Filters[0].GainDB, 1e-9);
  AssertEquals(0.70, P.Left.Filters[0].Q, 1e-9);
  AssertTrue(P.Left.Filters[0].Enabled);
  AssertTrue(P.Left.Filters[1].Kind = ekPeak);
  AssertEquals(-2.1, P.Left.Filters[1].GainDB, 1e-9);
  AssertEquals(2.5, P.Left.Filters[3].Q, 1e-9);
  AssertTrue(P.Left.Filters[4].Kind = ekHighShelf);
  AssertEquals(10000.0, P.Left.Filters[4].Hz, 1e-9);
  { and it is the curve of those filters }
  AssertEquals(-6.2 + 6.5 - 2.1 * 0.0, EqResponseDB(P, False, 48000, 10.5) , 0.25);
end;

procedure TTestEqText.LeftAndRightHaveTheirBlocks;
var
  P: TEqProfile;
  Notes: TStringList;
  Why: string;
begin
  P := Read('Preamp: -3 dB' + NL + 'Channel: L' + NL + 'Filter 1: ON PK Fc 60 Hz Gain -5 dB Q 4' + NL +
    'Filter 2: ON PK Fc 120 Hz Gain -3 dB Q 5' + NL + 'Channel: R' + NL + 'Filter 3: ON PK Fc 75 Hz Gain -6 dB Q 3' + NL);
  AssertTrue(P.Split);
  AssertEquals(2, P.Left.Count);
  AssertEquals(1, P.Right.Count);
  AssertEquals(75.0, P.Right.Filters[0].Hz, 1e-9);
  AssertEquals(-3.0, P.PreampDB, 1e-9);
  { numbers for the channels, "all", and both named at once }
  P := Read('Channel: 1' + NL + 'Filter: ON PK Fc 60 Hz Gain -5 dB Q 4' + NL + 'Channel: 2' + NL +
    'Filter: ON PK Fc 70 Hz Gain -5 dB Q 4' + NL + 'Channel: all' + NL + 'Filter: ON PK Fc 900 Hz Gain 1 dB Q 1' + NL +
    'Channel: L R' + NL + 'Filter: ON PK Fc 1900 Hz Gain 1 dB Q 1' + NL);
  AssertTrue(P.Split);
  AssertEquals(3, P.Left.Count);
  AssertEquals(3, P.Right.Count);
  AssertEquals(60.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(70.0, P.Right.Filters[0].Hz, 1e-9);
  AssertEquals(1900.0, P.Right.Filters[2].Hz, 1e-9);
  { the same filters in both blocks are one list }
  P := Read('Channel: L' + NL + 'Filter: ON PK Fc 60 Hz Gain -5 dB Q 4' + NL + 'Channel: R' + NL +
    'Filter: ON PK Fc 60 Hz Gain -5 dB Q 4' + NL);
  AssertFalse(P.Split);
  AssertEquals(1, P.Left.Count);
  { other channels are passed over with their lines, and it is said }
  Notes := TStringList.Create;
  try
    AssertTrue(EqProfileFromText('Channel: C LFE' + NL + 'Filter: ON PK Fc 60 Hz Gain -5 dB Q 4' + NL +
      'Preamp: -9 dB' + NL + 'Channel: L R' + NL + 'Filter: ON PK Fc 80 Hz Gain 2 dB Q 1' + NL, P, Why, Notes));
    AssertEquals(1, P.Left.Count);
    AssertEquals(80.0, P.Left.Filters[0].Hz, 1e-9);
    AssertEquals('The centre''s preamp is not ours', 0.0, P.PreampDB, 1e-9);
    AssertTrue('A note about the channels', Pos('channels', Notes.Text) > 0);
  finally
    Notes.Free;
  end;
  { preamps add up; one for a single side cannot be held }
  P := Read('Preamp: -3 dB' + NL + 'Preamp: -1.5 dB' + NL);
  AssertEquals(-4.5, P.PreampDB, 1e-9);
  Refused('Channel: L' + NL + 'Preamp: -3 dB' + NL + 'Filter: ON PK Fc 60 Hz Gain -5 dB Q 4' + NL, 'left and right');
end;

procedure TTestEqText.EveryFormOfAShelfIsItsFilter;
var
  P: TEqProfile;
  A, Q, S: Double;
begin
  { with Q: taken as it is, at its centre frequency }
  P := Read('Filter: ON LSC Fc 300 Hz Gain 5.0 dB Q 0.6473');
  AssertTrue(P.Left.Filters[0].Kind = ekLowShelf);
  AssertEquals(300.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(0.6473, P.Left.Filters[0].Q, 1e-9);
  { 12 dB per octave is the slope 1: Q = 1 / sqrt 2 at every gain }
  P := Read('Filter: ON HSC 12 dB Fc 4000 Hz Gain -6.0 dB');
  AssertTrue(P.Left.Filters[0].Kind = ekHighShelf);
  AssertEquals(4000.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(EQ_DEFAULT_Q, P.Left.Filters[0].Q, 1e-9);
  AssertEquals(-6.0, P.Left.Filters[0].GainDB, 1e-9);
  { another slope: the Q that gives it at this gain }
  P := Read('Filter: ON LSC 6 dB Fc 100 Hz Gain 8.0 dB');
  A := Power(10.0, 8.0 / 40.0);
  Q := 1.0 / Sqrt((A + 1.0 / A) * (1.0 / 0.5 - 1.0) + 2.0);
  AssertEquals(Q, P.Left.Filters[0].Q, 1e-9);
  { neither Q nor slope: the slope 0.9 }
  P := Read('Filter: ON LSC Fc 100 Hz Gain 8.0 dB');
  Q := 1.0 / Sqrt((A + 1.0 / A) * (1.0 / 0.9 - 1.0) + 2.0);
  AssertEquals(Q, P.Left.Filters[0].Q, 1e-9);
  AssertEquals(100.0, P.Left.Filters[0].Hz, 1e-9);
  { by its corner: the centre lies above it for a low shelf, below for a high one }
  P := Read('Filter: ON LS 12dB Fc 100 Hz Gain 6.0 dB');
  AssertEquals(100.0 * Power(10.0, 6.0 / 80.0), P.Left.Filters[0].Hz, 1e-6);
  AssertEquals(EQ_DEFAULT_Q, P.Left.Filters[0].Q, 1e-9);
  P := Read('Filter: ON HS 12dB Fc 2000 Hz Gain -6.0 dB');
  AssertEquals(2000.0 / Power(10.0, 6.0 / 80.0), P.Left.Filters[0].Hz, 1e-6);
  P := Read('Filter: ON LS 6dB Fc 50.0 Hz Gain 7.2 dB');
  AssertEquals(50.0 * Power(10.0, 7.2 / 80.0 / 0.5), P.Left.Filters[0].Hz, 1e-6);
  { a corner with a Q: its slope first }
  P := Read('Filter: ON LS Fc 300 Hz Gain 5.0 dB Q 0.6473');
  A := Power(10.0, 5.0 / 40.0);
  S := 1.0 / ((1.0 / (0.6473 * 0.6473) - 2.0) / (A + 1.0 / A) + 1.0);
  AssertEquals(300.0 * Power(10.0, 5.0 / 80.0 / S), P.Left.Filters[0].Hz, 1e-6);
  AssertEquals(0.6473, P.Left.Filters[0].Q, 1e-9);
  { a corner with neither: the slope 0.9 for both }
  P := Read('Filter: ON HS Fc 1000 Hz Gain -3.0 dB');
  AssertEquals(1000.0 / Power(10.0, 3.0 / 80.0 / 0.9), P.Left.Filters[0].Hz, 1e-6);
  A := Power(10.0, -3.0 / 40.0);
  AssertEquals(1.0 / Sqrt((A + 1.0 / A) * (1.0 / 0.9 - 1.0) + 2.0), P.Left.Filters[0].Q, 1e-9);
end;

procedure TTestEqText.PassesNotchAndWidths;
var
  P: TEqProfile;
begin
  P := Read('Filter 1: ON LP Fc 8000 Hz' + NL + 'Filter 2: ON LPQ Fc 10000 Hz Q 0.400' + NL +
    'Filter 3: ON HP Fc 30.0 Hz' + NL + 'Filter 4: ON HPQ Fc 20.0 Hz Q 0.500' + NL + 'Filter 5: ON NO Fc 800 Hz' + NL +
    'Filter 6: ON NO Fc 50 Hz Q 12' + NL + 'Filter 7: ON PEQ Fc 100 Hz Gain 1.0 dB BW Oct 1' + NL +
    'Filter 8: ON Modal Fc 100 Hz Gain 3.0 dB Q 5.41 T60 target 100 ms' + NL);
  AssertEquals(8, P.Left.Count);
  AssertTrue(P.Left.Filters[0].Kind = ekLowPass);
  AssertEquals(EQ_DEFAULT_Q, P.Left.Filters[0].Q, 1e-9);
  AssertEquals(8000.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(0.4, P.Left.Filters[1].Q, 1e-9);
  AssertTrue(P.Left.Filters[2].Kind = ekHighPass);
  AssertEquals(EQ_DEFAULT_Q, P.Left.Filters[2].Q, 1e-9);
  AssertEquals(0.5, P.Left.Filters[3].Q, 1e-9);
  AssertTrue(P.Left.Filters[4].Kind = ekNotch);
  AssertEquals(EQ_NOTCH_Q, P.Left.Filters[4].Q, 1e-9);
  AssertEquals(12.0, P.Left.Filters[5].Q, 1e-9);
  AssertTrue(P.Left.Filters[6].Kind = ekPeak);
  AssertEquals('One octave', 1.4142135623731, P.Left.Filters[6].Q, 1e-9);
  AssertEquals(5.41, P.Left.Filters[7].Q, 1e-9);
  AssertEquals(3.0, P.Left.Filters[7].GainDB, 1e-9);
end;

procedure TTestEqText.TheLooseFormsAreRead;
var
  P: TEqProfile;
  Notes: TStringList;
  Why: string;
begin
  { as the room correction tool lays its lines out, with a filter left empty }
  P := Read('Filter Settings file' + NL + NL + 'Room EQ V5.20' + NL + 'Dated: 14 Dec 2026' + NL + NL +
    'Notes:' + NL + NL + 'Equaliser: Generic' + NL + 'No measurement' + NL +
    'Filter  1: ON  PK       Fc    50.0 Hz  Gain -10.0 dB  Q  2.50' + NL +
    'Filter  2: ON  PK       Fc   112 Hz  Gain  -4.3 dB  Q  7.021' + NL +
    'Filter  3: OFF PK       Fc   200 Hz  Gain   3.0 dB  Q  1.00' + NL +
    'Filter  4: OFF None' + NL + 'Filter  5: OFF' + NL);
  AssertEquals(3, P.Left.Count);
  AssertEquals(50.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(-10.0, P.Left.Filters[0].GainDB, 1e-9);
  AssertEquals(7.021, P.Left.Filters[1].Q, 1e-9);
  AssertFalse('An OFF filter is kept, switched off', P.Left.Filters[2].Enabled);
  AssertEquals(200.0, P.Left.Filters[2].Hz, 1e-9);
  { a comma for the point, small letters, no number, a comment behind a line }
  P := Read('# my headphones' + NL + 'preamp: -4,5 db   # as the tool says' + NL +
    'filter: on pk fc 1000 hz gain 2,5 db q 1,41' + NL + '   ' + NL + 'FILTER 12 : ON PK FC 2000 HZ GAIN -1 DB Q 3' + NL);
  AssertEquals(-4.5, P.PreampDB, 1e-9);
  AssertEquals(2, P.Left.Count);
  AssertEquals(2.5, P.Left.Filters[0].GainDB, 1e-9);
  AssertEquals(1.41, P.Left.Filters[0].Q, 1e-9);
  AssertEquals(2000.0, P.Left.Filters[1].Hz, 1e-9);
  { a device line is passed over with a note }
  Notes := TStringList.Create;
  try
    AssertTrue(EqProfileFromText('Device: Speakers' + NL + AUTOEQ, P, Why, Notes));
    AssertEquals(5, P.Left.Count);
    AssertTrue(Pos('device', LowerCase(Notes.Text)) > 0);
  finally
    Notes.Free;
  end;
  { a preamp alone is a profile; a preamp of 0 with a filter too }
  P := Read('Preamp: -2 dB');
  AssertEquals(0, P.Left.Count);
  AssertEquals(-2.0, P.PreampDB, 1e-9);
end;

procedure TTestEqText.WhatIsRefusedSaysWhy;
var
  S: string;
  I: Integer;
begin
  Refused('Filter 1: ON BP Fc 1000 Hz Q 0.100', '"BP"');
  Refused('Filter: ON IIR Order 2 Coefficients 1 0 0 1 0 0', '"IIR"');
  Refused(AUTOEQ + 'Filter 6: ON XY Fc 900 Hz Gain 1 dB Q 1', 'Line 7');
  Refused('Filter 1: ON PK Fc 100 Hz Gain 3 dB', 'without Q');
  Refused('Filter 1: ON PK Gain 3 dB Q 1', 'frequency');
  Refused('Filter 1: ON PK Fc 100 Hz Q 1', 'no gain');
  Refused('Filter 1: ON PK Fc 5 Hz Gain 3 dB Q 1', 'frequency 5 Hz');
  Refused('Filter 1: ON PK Fc 90000 Hz Gain 3 dB Q 1', 'outside');
  Refused('Filter 1: ON PK Fc 100 Hz Gain 40 dB Q 1', 'gain 40');
  Refused('Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 0', 'the Q 0 is outside');
  Refused('Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 500', 'the Q');
  Refused('Filter 1: PK Fc 100 Hz Gain 3 dB Q 1', 'neither ON nor OFF');
  Refused('Filter 1: ON', 'no filter type');
  Refused('Preamp: loud', 'preamp');
  Refused('Preamp: -40 dB', 'preamp');
  Refused('GraphicEQ: 20 -1.0; 100 2.0; 1000 0.0', 'graphiceq');
  Refused(AUTOEQ + 'Include: more.txt', 'include');
  Refused('Convolution: room.wav', 'convolution');
  Refused('Copy: L=0.5*L+0.5*R', 'copy');
  Refused('If: `x == 1`' + NL + AUTOEQ + 'EndIf:', 'if');
  Refused('', 'no filter');
  Refused('These are my notes about headphones.' + NL + 'Nothing else.', 'not an EQ profile');
  { more than the equalizer holds for one channel }
  S := '';
  for I := 1 to EQ_MAX_FILTERS do
    S := S + Format('Filter %d: ON PK Fc %d Hz Gain 1 dB Q 1', [I, 100 * I]) + NL;
  AssertEquals(EQ_MAX_FILTERS, Read(S).Left.Count);
  Refused(S + 'Filter 21: ON PK Fc 9000 Hz Gain 1 dB Q 1', '21 filters');
  Refused('Channel: R' + NL + S + 'Filter 21: ON PK Fc 9000 Hz Gain 1 dB Q 1', 'right channel');
  Refused('Channel: L' + NL + S + 'Filter 21: ON PK Fc 9000 Hz Gain 1 dB Q 1', 'left channel');
  { twenty for each side is not too many }
  AssertEquals(EQ_MAX_FILTERS, Read('Channel: L' + NL + S + 'Channel: R' + NL + S).Left.Count);
  { too much text, too many lines }
  Refused(StringOfChar('#', EQ_TEXT_MAX_BYTES + 1), 'too large');
  S := '';
  for I := 0 to EQ_TEXT_MAX_LINES + 1 do S := S + '#' + #10;
  Refused(S, 'too many lines');
end;

procedure TTestEqText.WritingAndReadingGiveTheSameProfile;
var
  P, Q: TEqProfile;
  Text: string;
begin
  P := Read(AUTOEQ);
  Text := EqProfileToText(P);
  AssertEquals('The text',
    'Preamp: -6.2 dB' + NL +
    'Filter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70' + NL +
    'Filter 2: ON PK Fc 178 Hz Gain -2.1 dB Q 0.85' + NL +
    'Filter 3: ON PK Fc 1450 Hz Gain 1.8 dB Q 1.20' + NL +
    'Filter 4: ON PK Fc 3200 Hz Gain -3.4 dB Q 2.50' + NL +
    'Filter 5: ON HSC Fc 10000 Hz Gain -2.5 dB Q 0.70' + NL, Text);
  AssertTrue(EqSameProfile(P, Read(Text)));
  { every kind, a filter switched off, left and right }
  P := EqFlatProfile;
  P.PreampDB := -3.25;
  P.Split := True;
  EqAdd(P.Left, EqFilter(ekHighPass, 22.5, 0, 0.707));
  EqAdd(P.Left, EqFilter(ekLowShelf, 90, 4.25, 0.71));
  EqAdd(P.Left, EqFilter(ekPeak, 1234.56, -2.75, 3.125));
  EqAdd(P.Left, EqFilter(ekNotch, 50, 0, 30));
  P.Left.Filters[2].Enabled := False;
  EqAdd(P.Right, EqFilter(ekHighShelf, 9000, -1.5, 0.5));
  EqAdd(P.Right, EqFilter(ekLowPass, 18000, 0, 0.707));
  Text := EqProfileToText(P);
  Q := Read(Text);
  AssertTrue('Read again: the same profile' + NL + Text, EqSameProfile(P, Q));
  AssertTrue(Pos('Channel: L', Text) > 0);
  AssertTrue(Pos('Channel: R', Text) > 0);
  AssertTrue(Pos('OFF PK Fc 1234.56 Hz Gain -2.75 dB Q 3.125', Text) > 0);
  AssertTrue('A pass has no gain', Pos('ON HPQ Fc 22.5 Hz Q 0.707', Text) > 0);
  AssertTrue(Pos('ON NO Fc 50 Hz Q 30.00', Text) > 0);
  { a profile that does nothing is a text too }
  Text := EqProfileToText(EqFlatProfile);
  AssertEquals('Preamp: 0.0 dB' + NL, Text);
  AssertTrue(EqDoesNothing(Read(Text), 44100));
end;

procedure TTestEqText.TheTextOfAFilesBytes;
var
  B: TBytes;
  S: string;
  W: UnicodeString;
  I: Integer;

  function BytesOf(const AText: RawByteString): TBytes;
  begin
    Result := nil;
    SetLength(Result, Length(AText));
    if Length(AText) > 0 then Move(AText[1], Result[0], Length(AText));
  end;

begin
  AssertEquals('', EqTextOfBytes(nil));
  AssertEquals(AUTOEQ, EqTextOfBytes(BytesOf(AUTOEQ)));
  AssertEquals('With its mark', AUTOEQ, EqTextOfBytes(BytesOf(#$EF#$BB#$BF + AUTOEQ)));
  { UTF-16, both byte orders }
  W := UTF8Decode('Preamp: -2 dB' + #10 + '# Kopfhörer');
  B := nil;
  SetLength(B, 2 + 2 * Length(W));
  B[0] := $FF; B[1] := $FE;
  for I := 1 to Length(W) do
  begin
    B[2 * I] := Ord(W[I]) and $FF;
    B[2 * I + 1] := Ord(W[I]) shr 8;
  end;
  S := EqTextOfBytes(B);
  AssertEquals('Preamp: -2 dB' + #10 + '# Kopfhörer', S);
  B[0] := $FE; B[1] := $FF;
  for I := 1 to Length(W) do
  begin
    B[2 * I] := Ord(W[I]) shr 8;
    B[2 * I + 1] := Ord(W[I]) and $FF;
  end;
  AssertEquals('Preamp: -2 dB' + #10 + '# Kopfhörer', EqTextOfBytes(B));
  { bytes that are no UTF-8: Latin-1 }
  S := EqTextOfBytes(BytesOf('# Kopfh'#$F6'rer' + #10 + 'Preamp: -1 dB'));
  AssertEquals('# Kopfhörer' + #10 + 'Preamp: -1 dB', S);
  AssertEquals(-1.0, Read(S).PreampDB, 1e-9);
end;

procedure TTestEqText.TheNameOfAFile;
begin
  AssertEquals('Sennheiser HD 650', EqNameOfFile('C:\Downloads\Sennheiser HD 650 ParametricEQ.txt'));
  AssertEquals('Sennheiser HD 650', EqNameOfFile('Sennheiser HD 650 parametriceq.TXT'));
  AssertEquals('Living room', EqNameOfFile('D:\REW\Living room.txt'));
  AssertEquals('ParametricEQ', EqNameOfFile('ParametricEQ.txt'));
  AssertEquals('Profile', EqNameOfFile('C:\x\.txt'));
end;

procedure TTestEqText.TextThatIsNoProfileRaisesNothing;
const
  PIECES: array[0..27] of string = ('Filter', ' 1', ':', ' ON', ' OFF', ' PK', ' LSC', ' HS', ' 6dB', ' Fc', ' Gain',
    ' Q', ' BW Oct', ' Hz', ' dB', ' 100', ' -3.5', ' 1e400', ' NaN', ' 0', ',', '.', #10, 'Preamp', 'Channel',
    ' L', ' R', '#');
var
  Seed: Cardinal;
  Round, I, N: Integer;
  S, Why: string;
  P: TEqProfile;

  function Next(AMax: Integer): Integer;
  begin
    {$push}{$R-}{$Q-}
    Seed := Seed * 1664525 + 1013904223;
    {$pop}
    Result := Integer((Seed shr 8) mod Cardinal(AMax));
  end;

begin
  Seed := 20261216;
  for Round := 1 to 4000 do
  begin
    S := '';
    N := 1 + Next(60);
    for I := 1 to N do
      if Next(12) = 0 then S := S + Chr(Next(256))
      else S := S + PIECES[Next(Length(PIECES))];
    try
      if EqProfileFromText(S, P, Why) then
      begin
        if EqSanitize(P) then Fail('A profile out of range was accepted: ' + S);
        EqProfileToText(P);
      end
      else if Why = '' then
        Fail('Refused without a reason: ' + S);
      EqTextOfBytes(BytesOf(S));
    except
      on E: EAssertionFailedError do raise;
      on E: Exception do Fail(E.ClassName + ' "' + E.Message + '" for: ' + S);
    end;
  end;
  { a good profile with one character changed, every place }
  for I := 1 to Length(AUTOEQ) do
  begin
    S := AUTOEQ;
    S[I] := Chr(Next(256));
    try
      if EqProfileFromText(S, P, Why) then
        AssertFalse('In range', EqSanitize(P));
    except
      on E: EAssertionFailedError do raise;
      on E: Exception do Fail(E.ClassName + ' for a changed character at ' + IntToStr(I));
    end;
  end;
end;

{ nothing raises, whatever the numbers: an extreme Q or slope of a shelf, a
  corner that would move out of range, a preamp beyond any sense }
procedure TTestEqText.ExtremeShelvesAndPreampsAreRefusedNotRaised;
const
  LINES: array[0..9] of string = (
    'Filter 1: ON LS Fc 100 Hz Gain 30 dB Q 0.01',
    'Filter 1: ON LS 0.01dB Fc 100 Hz Gain 30 dB',
    'Filter 1: ON LS Fc 100 Hz Gain 6 dB Q 1e200',
    'Filter 1: ON LS Fc 100 Hz Gain 6 dB Q 1e-200',
    'Filter 1: ON LSC 1e-307 dB Fc 100 Hz Gain 6 dB',
    'Filter 1: ON HS 1e300 dB Fc 1000 Hz Gain 6 dB',
    'Filter 1: ON LS Fc 30000 Hz Gain 30 dB Q 0.05',
    'Preamp: 1e308 dB' + #10 + 'Preamp: 1e308 dB',
    'Channel: L' + #10 + 'Preamp: 1e308' + #10 + 'Channel: R' + #10 + 'Preamp: -1e308',
    'Preamp: -150 dB');
var
  I: Integer;
  P: TEqProfile;
  Why: string;
begin
  for I := 0 to High(LINES) do
    try
      AssertFalse('Refused: ' + LINES[I], EqProfileFromText(LINES[I], P, Why));
      AssertTrue('With a reason: ' + LINES[I], Why <> '');
    except
      on E: EAssertionFailedError do raise;
      on E: Exception do Fail(E.ClassName + ' for: ' + LINES[I]);
    end;
  { the sane ones of the same kinds are read }
  AssertEquals(1, Read('Filter 1: ON LS 6dB Fc 100 Hz Gain 6 dB').Left.Count);
  AssertEquals(1, Read('Filter 1: ON LS Fc 100 Hz Gain 6 dB Q 0.7').Left.Count);
end;

{ a frequency is Hz, or kHz / k; any other text after it refuses the line }
procedure TTestEqText.TheUnitOfAFrequencyIsRead;
begin
  AssertEquals(15000.0, Read('Filter 1: ON PK Fc 15 kHz Gain 3 dB Q 1').Left.Filters[0].Hz, 1e-9);
  AssertEquals(1500.0, Read('Filter 1: ON PK Fc 1.5k Hz Gain 3 dB Q 1').Left.Filters[0].Hz, 1e-9);
  AssertEquals(1500.0, Read('Filter 1: ON PK Fc 1,5kHz Gain 3 dB Q 1').Left.Filters[0].Hz, 1e-9);
  AssertEquals(2000.0, Read('Filter 1: ON PK Fc 2000Hz Gain 3 dB Q 1').Left.Filters[0].Hz, 1e-9);
  AssertEquals(105.0, Read('Filter 1: ON PK Fc 105 HZ Gain 3 dB Q 1').Left.Filters[0].Hz, 1e-9);
  Refused('Filter 1: ON PK Fc 15 MHz Gain 3 dB Q 1', 'unit');
  Refused('Filter 1: ON PK Fc 105 Gain 3 dB Q 1', 'unit');
  Refused('Filter 1: ON PK Fc 105 Hz Gain 3 dBFS Q 1', 'unit');
  Refused('Filter 1: ON LS 6 dBx Fc 100 Hz Gain 3 dB', 'unit');
  AssertEquals(-2.5, Read('Filter 1: ON PK Fc 100 Hz Gain -2.5dB Q 1').Left.Filters[0].GainDB, 1e-9);
  AssertEquals(-2.5, Read('Filter 1: ON PK Fc 100 Hz Gain -2.5 Q 1').Left.Filters[0].GainDB, 1e-9);
end;

{ OFF lines that are only places nobody filled in are passed over, never
  refuse the file, and do not take a place of the twenty }
procedure TTestEqText.SwitchedOffPlaceholdersArePassedOver;
var
  P: TEqProfile;
  S, Why: string;
  I: Integer;
  Notes: TStringList;
begin
  P := Read('Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1' + NL + 'Filter 2: OFF PK Fc 0 Hz Gain 0.0 dB Q 0.000' + NL +
    'Filter 3: OFF PK Fc 100 Hz Gain 0 dB' + NL + 'Filter 4: OFF BP Fc 100 Hz Q 1' + NL +
    'Filter 5: OFF PK Fc 300 Hz Gain -2 dB Q 1.5');
  AssertEquals('The good ON and the good OFF filter', 2, P.Left.Count);
  AssertFalse(P.Left.Filters[1].Enabled);
  AssertEquals(300.0, P.Left.Filters[1].Hz, 1e-9);
  { twenty ON filters and OFF ones besides: the ON filters are all there }
  S := '';
  for I := 1 to EQ_MAX_FILTERS do
    S := S + Format('Filter %d: OFF PK Fc %d Hz Gain 1 dB Q 1', [I, 50 * I]) + NL +
      Format('Filter %d: ON PK Fc %d Hz Gain 1 dB Q 1', [I, 100 * I]) + NL;
  Notes := TStringList.Create;
  try
    AssertTrue(EqProfileFromText(S, P, Why, Notes));
    AssertEquals(EQ_MAX_FILTERS, P.Left.Count);
    for I := 0 to EQ_MAX_FILTERS - 1 do AssertTrue('ON ' + IntToStr(I), P.Left.Filters[I].Enabled);
    AssertTrue('Said', Pos('switched-off', Notes.Text) > 0);
  finally
    Notes.Free;
  end;
  { twenty-one ON filters are still too many }
  Refused(S + 'Filter 99: ON PK Fc 9999 Hz Gain 1 dB Q 1', '21 filters');
end;

{ a line without a colon is a note, whatever its first word }
procedure TTestEqText.NoteLinesArePassedOver;
begin
  AssertEquals(1, Read('If you like this, share it' + NL + 'Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1').Left.Count);
  AssertEquals(1, Read('Copy of my HD600 EQ' + NL + 'Delay between rooms' + NL +
    'Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1').Left.Count);
  Refused('If: `1`' + NL + 'Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1', 'if');
  Refused('Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1' + NL + 'EndIf', 'endif');
  Refused('Filter 1: ON PK Fc 100 Hz Gain 3 dB Q 1' + NL + 'Else', 'else');
end;

{ the curve may rise by at most EQ_MAX_BOOST_DB anywhere (the automatic
  headroom can take off that much); shelves and passes keep a Q that makes
  sense }
procedure TTestEqText.AProfileMayRaiseTheLevelByAtMost24dB;
var
  P: TEqProfile;
begin
  P := Read('Filter 1: ON PK Fc 100 Hz Gain 20 dB Q 1' + NL + 'Filter 2: ON PK Fc 100 Hz Gain 4 dB Q 1');
  AssertEquals(24.0, EqMaxBoostDB(P), 0.01);
  Refused('Filter 1: ON PK Fc 100 Hz Gain 20 dB Q 1' + NL + 'Filter 2: ON PK Fc 100 Hz Gain 5 dB Q 1', '+24 dB');
  { with a preamp it fits again }
  P := Read('Preamp: -10 dB' + NL + 'Filter 1: ON PK Fc 100 Hz Gain 30 dB Q 1');
  AssertEquals(20.0, EqMaxBoostDB(P), 0.01);
  Refused('Preamp: 12 dB' + NL + 'Filter 1: ON PK Fc 100 Hz Gain 13 dB Q 1', '+24 dB');
  { a filter switched off does not count }
  AssertEquals(2, Read('Filter 1: OFF PK Fc 100 Hz Gain 30 dB Q 1' + NL + 'Filter 2: ON PK Fc 100 Hz Gain 20 dB Q 1').Left.Count);
  { each channel by itself }
  Refused('Channel: R' + NL + 'Filter 1: ON PK Fc 100 Hz Gain 25 dB Q 1', '+24 dB');
  { Q of a shelf or a pass }
  Refused('Filter 1: ON LSC Fc 100 Hz Gain 3 dB Q 5', 'the Q');
  Refused('Filter 1: ON LPQ Fc 10000 Hz Q 20', 'the Q');
  AssertEquals(1, Read('Filter 1: ON LPQ Fc 10000 Hz Q 2').Left.Count);
  AssertEquals(1, Read('Filter 1: ON NO Fc 50 Hz Q 60').Left.Count);
  { EqSanitize keeps a profile within it too: the preamp comes down }
  P := EqFlatProfile;
  EqAdd(P.Left, EqFilter(ekPeak, 100, 30, 1));
  EqAdd(P.Left, EqFilter(ekPeak, 100, 30, 1));
  AssertTrue(EqSanitize(P));
  AssertTrue('Within', EqMaxBoostDB(P) <= EQ_MAX_BOOST_DB + 0.01);
  AssertFalse('Twice changes nothing', EqSanitize(P));
  P := EqFlatProfile;
  EqAdd(P.Left, EqFilter(ekLowShelf, 100, 3, 8));
  AssertTrue(EqSanitize(P));
  AssertEquals(EQ_MAX_SHELF_Q, P.Left.Filters[0].Q, 1e-9);
end;

{ the word Q without a number is no Q }
procedure TTestEqText.AQWithoutANumberIsRefused;
begin
  Refused('Filter 1: ON NO Fc 100 Hz Q x', 'Q');
  Refused('Filter 1: ON LP Fc 100 Hz Q', 'Q');
  AssertEquals(EQ_NOTCH_Q, Read('Filter 1: ON NO Fc 100 Hz').Left.Filters[0].Q, 1e-9);
end;

const
  { as Room EQ Wizard writes its filters as text: a header, the filters in
    use, and every unused place as a line of the type "None" }
  REW_TEXT =
    'Filter Settings file' + NL + NL +
    'Room EQ V5.31.3' + NL +
    'Dated: 16-Dec-2026 18:05:12' + NL + NL +
    'Notes:the living room, 6 x 4 m' + NL + NL +
    'Equaliser: Generic' + NL +
    'Average 3 MLP' + NL +
    'Filter  1: ON  PK       Fc   42.5 Hz  Gain  -8.4 dB  Q  6.800' + NL +
    'Filter  2: ON  PK       Fc   57.0 Hz  Gain  -4.6 dB  Q  8.200' + NL +
    'Filter  3: ON  PK       Fc  124.0 Hz  Gain  -3.1 dB  Q  5.600' + NL +
    'Filter  4: ON  None' + NL +
    'Filter  5: ON  None   ' + NL +
    'Filter  6: OFF None' + NL +
    'Filter  7: ON  none' + NL;

{ a room correction's export: the header is passed over, the places nobody
  filled in are no filters, and the file is read - with them and when they
  come first }
procedure TTestEqText.ARoomCorrectionExportIsRead;
var
  P: TEqProfile;
  Why: string;
  Notes: TStringList;
begin
  Notes := TStringList.Create;
  try
    AssertTrue('Read', EqProfileFromText(REW_TEXT, P, Why, Notes));
    AssertEquals('The three filters in use', 3, P.Left.Count);
    AssertFalse(P.Split);
    AssertEquals(42.5, P.Left.Filters[0].Hz, 1e-9);
    AssertEquals(-8.4, P.Left.Filters[0].GainDB, 1e-9);
    AssertEquals(6.8, P.Left.Filters[0].Q, 1e-9);
    AssertEquals(124.0, P.Left.Filters[2].Hz, 1e-9);
    AssertEquals('No preamp in it', 0.0, P.PreampDB, 1e-9);
    AssertTrue('A note about the unused places: ' + Notes.Text, Pos('unused', LowerCase(Notes.Text)) > 0);
    AssertTrue('One note for all of them', Notes.Count <= 3);
  finally
    Notes.Free;
  end;
  { twenty places, all unused but the last }
  AssertEquals(1, Read('Filter 1: ON None' + NL + 'Filter 2: ON None' + NL +
    'Filter 3: ON PK Fc 60 Hz Gain -3 dB Q 5' + NL).Left.Count);
  { nothing but unused places is no profile }
  Refused('Filter 1: ON None' + NL + 'Filter 2: ON None' + NL, 'no filter');
end;

{ An all-pass filter turns the phase and a delay shifts the time: neither
  changes the level of any frequency, and a profile here holds neither. They
  are passed over with a note, and the rest of the file is read. }
procedure TTestEqText.WhatChangesOnlyPhaseOrTimeIsPassedOver;
var
  P: TEqProfile;
  Why: string;
  Notes: TStringList;
begin
  Notes := TStringList.Create;
  try
    AssertTrue('Read', EqProfileFromText(AUTOEQ + 'Filter 6: ON AP Fc 900 Hz Q 0.707' + NL +
      'Filter 7: ON AP Fc 120 Hz Q 2' + NL, P, Why, Notes));
    AssertEquals('The five that change the level', 5, P.Left.Count);
    AssertTrue('A note says so: ' + Notes.Text, Pos('all-pass', LowerCase(Notes.Text)) > 0);
    AssertTrue('With its line', Pos('Line 7', Notes.Text) > 0);
    Notes.Clear;
    AssertTrue('Read', EqProfileFromText('Channel: L' + NL + 'Delay: 3.5 ms' + NL + 'Channel: all' + NL +
      'Delay: 480 samples' + NL + AUTOEQ, P, Why, Notes));
    AssertEquals(5, P.Left.Count);
    AssertFalse('A delay for one channel does not set the channels apart', P.Split);
    AssertTrue('A note says so: ' + Notes.Text, Pos('delay', LowerCase(Notes.Text)) > 0);
  finally
    Notes.Free;
  end;
  { an all-pass still has to be a line that can be read }
  Refused('Filter 1: ON AP Fc 900 Hz Q 0.707', 'no filter');
  Refused('Delay: 3 ms', 'no filter');
end;

{ the forms other equalisers of a room correction are written in: the type
  "PA" with a width in sixtieths of an octave and units written against
  their numbers, a modal filter with its decay time behind it, tabs between
  the words, small letters }
procedure TTestEqText.OlderAndLooserFormsOfAFilterLine;
var
  P: TEqProfile;
begin
  P := Read('Equaliser: DSP1124P' + NL +
    'Filter 1: ON  PA   Fc   129.1Hz (  125 +2 )   Gain -18.5dB  BW/60  4.0' + NL +
    'Filter 2: ON  PA   Fc    36.8Hz (   40 -7 )   Gain -15.5dB  BW/60 10.0' + NL +
    'Filter 3: ON  None' + NL);
  AssertEquals(2, P.Left.Count);
  AssertEquals(Ord(ekPeak), Ord(P.Left.Filters[0].Kind));
  AssertEquals(129.1, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(-18.5, P.Left.Filters[0].GainDB, 1e-9);
  { a width of BW/60: the bandwidth in Hz is Fc x (BW / 60) x sqrt(2) }
  AssertEquals(60.0 / (4.0 * Sqrt(2.0)), P.Left.Filters[0].Q, 1e-6);
  AssertEquals(60.0 / (10.0 * Sqrt(2.0)), P.Left.Filters[1].Q, 1e-6);
  AssertEquals(36.8, P.Left.Filters[1].Hz, 1e-9);
  P := Read('Filter 1: ON Modal Fc 100 Hz Gain 3.0 dB Q 5.41 T60 target 100 ms');
  AssertEquals(5.41, P.Left.Filters[0].Q, 1e-9);
  AssertEquals(100.0, P.Left.Filters[0].Hz, 1e-9);
  P := Read('Filter 1:'#9'ON'#9'PK'#9'Fc'#9'100'#9'Hz'#9'Gain'#9'3'#9'dB'#9'Q'#9'1.5');
  AssertEquals(1.5, P.Left.Filters[0].Q, 1e-9);
  P := Read('preamp: -2 db' + NL + 'filter 1: on pk fc 2,5 khz gain -3,5 db q 1,2');
  AssertEquals(2500.0, P.Left.Filters[0].Hz, 1e-9);
  AssertEquals(-3.5, P.Left.Filters[0].GainDB, 1e-9);
  AssertEquals(-2.0, P.PreampDB, 1e-9);
  Refused('Filter 1: ON PA Fc 100 Hz Gain 3 dB BW/60 0', 'width');
  Refused('Filter 1: ON PA Fc 100 Hz Gain 3 dB BW/60 9000', 'width');
end;

{ What a profile here cannot hold is refused, and the reason says what it
  is in plain words: a band-pass, a filter of the first order (never read
  as one of the second), raw coefficients, a list of coefficients of a DSP
  box, a file that is no text, a configuration of another kind. }
procedure TTestEqText.WhatCannotBeHeldIsRefusedInPlainWords;
begin
  Refused('Filter 1: ON BP Fc 1000 Hz Q 0.100', 'band-pass');
  Refused('Filter 1: ON LP1 Fc 80 Hz', 'first-order');
  Refused('Filter 1: ON HP1 Fc 80 Hz', 'first-order');
  Refused('Filter 1: ON LP1 Fc 80 Hz', 'Line 1');
  Refused('Filter: ON IIR Order 2 Coefficients 0.03 0.07 0.03 1.27 -1.84 0.72', 'coefficients');
  Refused('Filter 1: ON LT Fc 40 Hz Q 0.7', '"LT"');
  Refused('biquad1,' + NL + 'b0=1.0012345,' + NL + 'b1=-1.9912345,' + NL + 'b2=0.9901234,' + NL +
    'a1=1.9912345,' + NL + 'a2=-0.9913579,' + NL, 'coefficients');
  Refused('RIFF'#0#0#1#0'WAVEfmt '#16#0#0#0, 'not a text file');
  Refused('filters:' + NL + '  room_1:' + NL + '    type: Biquad' + NL + '    parameters:' + NL +
    '      type: Peaking' + NL + '      freq: 42.5' + NL + '      gain: -8.4' + NL + '      q: 6.8' + NL,
    'Filter');
  Refused('{"preamp": -6.2, "filters": [{"type": "PK", "fc": 105, "gain": 6.5, "q": 0.7}]}', 'Filter');
  Refused('Convolution: room.wav', 'impulse response');
  Refused('GraphicEQ: 20 -1.0; 100 2.0; 1000 0.0', 'parametric');
end;

procedure TTestEqText.TheCrossfeedIsACommentLineOfTheProfile;
const
  WORDS: array[EQ_XFEED_LIGHT..EQ_XFEED_STRONG] of string = ('light', 'medium', 'strong');
var
  P, Q: TEqProfile;
  Text, Plain: string;
  Level, Got: Integer;
begin
  { without crossfeed: the text of before, to the byte }
  P := Read(AUTOEQ);
  Plain := EqProfileToText(P);
  AssertEquals('No crossfeed is read from a file without the line', EQ_XFEED_OFF, P.Crossfeed);
  AssertEquals('And no line is written', 0, Pos('crossfeed', LowerCase(Plain)));
  for Level := EQ_XFEED_LIGHT to EQ_XFEED_STRONG do
  begin
    P.Crossfeed := Level;
    Text := EqProfileToText(P);
    AssertEquals('The line of strength ' + IntToStr(Level),
      'Preamp: -6.2 dB' + NL + '# Aulumic crossfeed: ' + WORDS[Level] + NL +
      Copy(Plain, Length('Preamp: -6.2 dB' + NL) + 1, MaxInt), Text);
    Q := Read(Text);
    AssertEquals('Read back', Level, Q.Crossfeed);
    AssertTrue('The same profile', EqSameProfile(P, Q));
  end;
  { with left and right apart, and with nothing else in the profile }
  P := EqFlatProfile;
  P.Split := True;
  P.Crossfeed := EQ_XFEED_STRONG;
  EqAdd(P.Left, EqFilter(ekPeak, 100, -3, 2));
  EqAdd(P.Right, EqFilter(ekPeak, 120, -4, 2));
  Q := Read(EqProfileToText(P));
  AssertTrue('Left and right apart', EqSameProfile(P, Q) and (Q.Crossfeed = EQ_XFEED_STRONG) and Q.Split);
  P := EqFlatProfile;
  P.Crossfeed := EQ_XFEED_LIGHT;
  Text := EqProfileToText(P);
  AssertEquals('Preamp: 0.0 dB' + NL + '# Aulumic crossfeed: light' + NL, Text);
  Q := Read(Text);
  AssertEquals(EQ_XFEED_LIGHT, Q.Crossfeed);
  AssertFalse('It does something', EqDoesNothing(Q, 44100));
  { the line as a person may write it }
  AssertEquals(EQ_XFEED_MEDIUM, Read('Preamp: -1 dB' + #10 + '#aulumic CROSSFEED:Medium' + #10).Crossfeed);
  AssertEquals(EQ_XFEED_STRONG, Read('   #   Aulumic crossfeed:   strong   ' + #10 + 'Preamp: -1 dB').Crossfeed);
  AssertEquals('The last line counts', EQ_XFEED_LIGHT,
    Read('# Aulumic crossfeed: strong' + #10 + 'Preamp: -1 dB' + #10 + '# Aulumic crossfeed: light').Crossfeed);
  AssertEquals('Off is a word too', EQ_XFEED_OFF,
    Read('# Aulumic crossfeed: strong' + #10 + 'Preamp: -1 dB' + #10 + '# Aulumic crossfeed: off').Crossfeed);
  { what is a comment and nothing more }
  AssertEquals('Another word', EQ_XFEED_OFF, Read('Preamp: -1 dB' + #10 + '# Aulumic crossfeed: loud').Crossfeed);
  AssertEquals('No word', EQ_XFEED_OFF, Read('Preamp: -1 dB' + #10 + '# Aulumic crossfeed:').Crossfeed);
  AssertEquals('A number', EQ_XFEED_OFF, Read('Preamp: -1 dB' + #10 + '# Aulumic crossfeed: 2').Crossfeed);
  AssertEquals('Behind a command it is that line''s comment', EQ_XFEED_OFF,
    Read('Preamp: -1 dB # Aulumic crossfeed: strong').Crossfeed);
  AssertEquals('Other words in front', EQ_XFEED_OFF,
    Read('Preamp: -1 dB' + #10 + '# no Aulumic crossfeed: strong').Crossfeed);
  AssertEquals('Without the #, a note line', EQ_XFEED_OFF,
    Read('Preamp: -1 dB' + #10 + 'Aulumic crossfeed strong').Crossfeed);
  { the words }
  AssertEquals('medium', EqCrossfeedName(EQ_XFEED_MEDIUM));
  AssertEquals('off', EqCrossfeedName(EQ_XFEED_OFF));
  AssertEquals('A strength that is none', 'off', EqCrossfeedName(9));
  AssertTrue(EqCrossfeedFromName(' STRONG ', Got) and (Got = EQ_XFEED_STRONG));
  AssertFalse(EqCrossfeedFromName('strongest', Got));
  AssertEquals(EQ_XFEED_OFF, Got);
end;

initialization
  RegisterTest(TTestEqText);

end.
