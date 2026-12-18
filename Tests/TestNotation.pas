unit TestNotation;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestNotation
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What the program stores or exchanges does not depend on the number and
  date notation of the PC: the settings file, a tone preset, an equalizer
  profile and a device's choice are the same bytes on a PC that writes
  1.234,5 as on one that writes 1,234.5, and each is read the same on both;
  a profile another program wrote with a comma is read; a comma between two
  digits becomes a point where typed text meets stored text.
  (Running every test under the other notation: AULUMIC_TEST_NOTATION=comma.)
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestNotation = class(TTestCase)
  private
    FDir: string;
    FOld: TFormatSettings;
    procedure Notation(AComma: Boolean);
    function SettingsBytes(const AName: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheSettingsFileIsTheSameInEveryNotation;
    procedure PresetsProfilesAndChoicesAreTheSameText;
    procedure AProfileWrittenWithACommaIsRead;
    procedure ACommaBetweenDigitsBecomesAPoint;
    procedure StoredTimesAreWrittenTheSameWay;
  end;

implementation

uses
  ALAudioTypes, AuParamEq, AuEqText, uEqStore, uTonePresets, uSettingsManager, uOSUtils, AuLog, TestHelpers;

procedure TTestNotation.SetUp;
begin
  FDir := CreateTestDir;
  FOld := DefaultFormatSettings;
end;

procedure TTestNotation.TearDown;
begin
  DefaultFormatSettings := FOld;
  RemoveTestTree(FDir);
end;

procedure TTestNotation.Notation(AComma: Boolean);
begin
  DefaultFormatSettings := FOld;
  if AComma then
  begin
    DefaultFormatSettings.DecimalSeparator  := ',';
    DefaultFormatSettings.ThousandSeparator := '.';
    DefaultFormatSettings.ListSeparator     := ';';
    DefaultFormatSettings.DateSeparator     := '.';
    DefaultFormatSettings.TimeSeparator     := '.';
  end
  else
  begin
    DefaultFormatSettings.DecimalSeparator  := '.';
    DefaultFormatSettings.ThousandSeparator := ',';
    DefaultFormatSettings.ListSeparator     := ',';
    DefaultFormatSettings.DateSeparator     := '/';
    DefaultFormatSettings.TimeSeparator     := ':';
  end;
end;

function SampleTone: TToneState;
begin
  Result := Default(TToneState);
  Result.BassDB := 35;
  Result.LowMidDB := -25;
  Result.TrebleDB := 15;
  Result.BassHz := 120;
  Result.LowMidHz := 400;
  Result.MidHz := 1000;
  Result.HighMidHz := 4000;
  Result.TrebleHz := 10000;
  Result.LowMidWidth := TONE_WIDTH_NARROW;
end;

function SampleProfile: TEqProfile;
begin
  Result := EqFlatProfile;
  Result.PreampDB := -6.25;
  Result.Split := True;
  EqAdd(Result.Left, EqFilter(ekLowShelf, 105.5, 6.5, 0.71));
  EqAdd(Result.Left, EqFilter(ekPeak, 1234.56, -2.75, 3.125));
  EqAdd(Result.Right, EqFilter(ekHighPass, 22.5, 0, 0.707));
end;

{ a settings file with values of every kind, written in the notation set;
  its bytes }
function TTestNotation.SettingsBytes(const AName: string): string;
var
  S: TAppSettings;
  B: TBytes;
begin
  S := TAppSettings.CreateFor(FDir + AName);
  try
    S.Load;
    S.Data.Audio.StartSilenceMs := 500;
    S.Data.Audio.ToneBassDB := 35;
    S.Data.Audio.ToneTrebleDB := -15;
    S.Data.UIFontSize := 110;
    S.Data.Volume := 873;
    SetLength(S.Data.TonePresets, 1);
    S.Data.TonePresets[0] := TonePresetOf('Evening', SampleTone);
    SetSoundChoice(S.Data.SoundChoices, SoundDeviceKey(0, '{0.0.0.00000000}.{8d5b}'), SOUND_EQ, 'HD 650');
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  B := ReadFileBytes(FDir + AName);
  SetString(Result, PChar(@B[0]), Length(B));
end;

procedure TTestNotation.TheSettingsFileIsTheSameInEveryNotation;
var
  WithPoint, WithComma: string;
  S: TAppSettings;
  Pass: Integer;
begin
  Notation(False);
  WithPoint := SettingsBytes('point.ini');
  Notation(True);
  WithComma := SettingsBytes('comma.ini');
  AssertEquals('The same file', WithPoint, WithComma);
  AssertTrue('With something in it', Length(WithPoint) > 1000);
  { each read in the other notation }
  for Pass := 0 to 1 do
  begin
    Notation(Pass = 0);
    if Pass = 0 then S := TAppSettings.CreateFor(FDir + 'point.ini')
    else S := TAppSettings.CreateFor(FDir + 'comma.ini');
    try
      S.Load;
      AssertEquals(500, S.Data.Audio.StartSilenceMs);
      AssertEquals(35, S.Data.Audio.ToneBassDB);
      AssertEquals(873, S.Data.Volume);
      AssertEquals(1, Length(S.Data.TonePresets));
      AssertEquals('Evening', S.Data.TonePresets[0].Name);
      AssertEquals(1, Length(S.Data.SoundChoices));
      AssertEquals('HD 650', S.Data.SoundChoices[0].Profile);
    finally
      S.Free;
    end;
  end;
end;

procedure TTestNotation.PresetsProfilesAndChoicesAreTheSameText;
var
  Preset, Profile, Choice, Why: string;
  C: TSoundChoice;
  P: TEqProfile;
  T: TTonePreset;
  Pass: Integer;
begin
  C.Device := '0|dac';
  C.Mode := SOUND_EQ;
  C.Profile := 'HD 650';
  Notation(False);
  Preset := TonePresetToText(TonePresetOf('Evening', SampleTone));
  Profile := EqProfileToText(SampleProfile);
  Choice := SoundChoiceToText(C);
  Notation(True);
  AssertEquals('A tone preset', Preset, TonePresetToText(TonePresetOf('Evening', SampleTone)));
  AssertEquals('An equalizer profile', Profile, EqProfileToText(SampleProfile));
  AssertEquals('A choice', Choice, SoundChoiceToText(C));
  AssertTrue('Written with a point', Pos('Preamp: -6.25 dB', Profile) > 0);
  AssertTrue(Pos('Fc 1234.56 Hz Gain -2.75 dB Q 3.125', Profile) > 0);
  { and read the same in both }
  for Pass := 0 to 1 do
  begin
    Notation(Pass = 1);
    AssertTrue(EqProfileFromText(Profile, P, Why));
    AssertTrue('The profile', EqSameProfile(P, SampleProfile));
    AssertTrue(TonePresetFromText(Preset, T));
    AssertEquals(35, T.Db[0]);
    AssertEquals('Evening', T.Name);
  end;
end;

{ a profile typed or exported on a PC that writes a comma }
procedure TTestNotation.AProfileWrittenWithACommaIsRead;
const
  TEXT_ =
    'Preamp: -6,2 dB' + #10 +
    'Filter 1: ON LSC Fc 105,5 Hz Gain 6,5 dB Q 0,70' + #10 +
    'Filter 2: ON PK Fc 1,45 kHz Gain -2,1 dB Q 1,41' + #10;
var
  P: TEqProfile;
  Why: string;
  Pass: Integer;
begin
  Why := '';
  for Pass := 0 to 1 do
  begin
    Notation(Pass = 1);
    AssertTrue(Why, EqProfileFromText(TEXT_, P, Why));
    AssertEquals(-6.2, P.PreampDB, 1e-9);
    AssertEquals(105.5, P.Left.Filters[0].Hz, 1e-9);
    AssertEquals(0.70, P.Left.Filters[0].Q, 1e-9);
    AssertEquals(1450.0, P.Left.Filters[1].Hz, 1e-9);
    AssertEquals(-2.1, P.Left.Filters[1].GainDB, 1e-9);
  end;
end;

procedure TTestNotation.ACommaBetweenDigitsBecomesAPoint;
begin
  AssertEquals('44.1', PointNotation('44,1'));
  AssertEquals('16-bit / 44.1 kHz', PointNotation('16-bit / 44,1 kHz'));
  AssertEquals('WAV, 24 bit, 96 kHz', PointNotation('WAV, 24 bit, 96 kHz'));
  AssertEquals('a,b 1, 2 ,3', PointNotation('a,b 1, 2 ,3'));
  AssertEquals('', PointNotation(''));
  AssertEquals(',', PointNotation(','));
  AssertEquals('1.2.3', PointNotation('1,2,3'));
  Notation(True);
  AssertEquals('The fixed format writes a point', '44.1', FormatFloat('0.0', 44.1, PointSettings));
  AssertEquals('1234.5', FormatFloat('0.0', 1234.5, PointSettings));
  AssertEquals('1234.50', Format('%.2f', [1234.5], PointSettings));
end;

{ the time in front of a log line (the Log window reads the level behind
  it) and in the files a person or a tool reads later }
procedure TTestNotation.StoredTimesAreWrittenTheSameWay;
var
  L: TAppLog;
begin
  Notation(True);
  L := TAppLog.Create;
  try
    L.Add('a line', False, True);
    AssertEquals(':', L.Lines[0][3]);
    AssertEquals(':', L.Lines[0][6]);
    AssertEquals(2, LogLineLevel(L.Lines[0]));
  finally
    L.Free;
  end;
end;

initialization
  RegisterTest(TTestNotation);

end.
