unit TestToneWindow;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestToneWindow
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Tone Control window with the equalizer (AuToneForm), built unshown with
  a profile store in a scratch folder: the mode chooses what is shown and
  what the tone control's state says; a dropped file is imported and plays;
  a number typed or stepped in the table is saved to the profile and heard;
  filters are added, switched off and deleted; left and right apart and
  together again; a profile renamed, put back and deleted; a refused file
  says why. The window's messages and questions are answered through its
  test hooks. And the rule for the remote control's tone switch.
  =============================================================================}

interface

uses
  Classes, SysUtils, Controls, Forms, fpcunit, testregistry, ALAudioTypes, AuParamEq, AuEqText, uEqStore,
  AuControls, AuMenus, AuToneForm;

type
  TTestToneWindow = class(TTestCase)
  private
    FDir: string;
    FStore: TEqStore;
    FForm: TAuToneForm;
    FSounds: Integer;
    FRenamed: string;
    procedure SoundChanged(Sender: TObject);
    procedure Renamed(Sender: TObject; const AOld, ANew: string);
    procedure WriteText(const AFile, AText: string);
    function Find(AClass: TClass; const AHint: string; ATag: Integer = -1): TControl;
    function ModeSwitch: TAuSegmented;
    function Field(ARow, AIndex: Integer): TEqField;
    function VisibleRows: Integer;
    function Saved: TEqProfile;
    procedure Drop(const AFile: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheModeChoosesWhatIsShown;
    procedure TheCrossfeedIsChosenSavedAndHeard;
    procedure ADroppedProfileIsImportedAndPlays;
    procedure ATypedNumberIsSavedAndHeard;
    procedure FiltersAreAddedSwitchedOffAndDeleted;
    procedure LeftAndRightApartAndTogether;
    procedure AProfileIsRenamedPutBackAndDeleted;
    procedure ARefusedFileSaysWhy;
    procedure WhatAnImportLeavesOutIsSaid;
    procedure AFileIsImportedForOneChannel;
    procedure TheRemotesToneSwitch;
    procedure ABoostBeyondTheLimitLowersThePreamp;
    procedure ADraggedPointMovesItsFilterAndIsSavedWhenLetGo;
    procedure TheWheelAndADoubleClickOnAPoint;
    procedure APassFilterMovesAcrossAndAnOffFilterHasNoPoint;
    procedure TheBandsAreDraggedWithinTheirSteps;
  end;

implementation

uses
  Math, LCLType, uOSUtils, TestHelpers, AuExtra;

type
  TAuToneFormAccess = class(TAuToneForm);
  TEqFieldAccess = class(TEqField);
  TAuToneCurveAccess = class(TAuToneCurve);

{ as typed: the field's text replaced, its change told }
procedure TypeIn(F: TEqField; const AText: string);
begin
  F.SelectAll;
  F.PasteText(AText);
end;

procedure Key(F: TEqField; AKey: Word; AShift: TShiftState);
var
  K: Word;
begin
  K := AKey;
  TEqFieldAccess(F).KeyDown(K, AShift);
end;

const
  HD650 =
    'Preamp: -6.2 dB' + #10 +
    'Filter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70' + #10 +
    'Filter 2: ON PK Fc 3200 Hz Gain -3.4 dB Q 2.50' + #10;

var
  Told: string;
  AskAnswer: Boolean;
  Asked: Integer;
  NameAnswer: string;

procedure TellHook(const AText: string);
begin
  Told := Told + AText + #10;
end;

function AskHook(const AText: string): Boolean;
begin
  Inc(Asked);
  Result := AskAnswer;
end;

function InputHook(var AValue: string): Boolean;
begin
  AValue := NameAnswer;
  Result := NameAnswer <> '';
end;

procedure TTestToneWindow.SetUp;
begin
  FDir := CreateTestDir;
  FStore := TEqStore.Create(FDir + 'Equalizer');
  Told := '';
  Asked := 0;
  AskAnswer := True;
  NameAnswer := '';
  ToneFormTell := @TellHook;
  ToneFormAsk := @AskHook;
  ToneFormInput := @InputHook;
  FForm := TAuToneForm.CreateTone(nil);
  FForm.Store := FStore;
  FForm.OnSoundChange := @SoundChanged;
  FForm.OnProfileRenamed := @Renamed;
  FSounds := 0;
  FRenamed := '';
end;

procedure TTestToneWindow.TearDown;
begin
  FreeAndNil(FForm);
  FreeAndNil(FStore);
  ToneFormTell := nil;
  ToneFormAsk := nil;
  ToneFormInput := nil;
  RemoveTestTree(FDir);
end;

procedure TTestToneWindow.SoundChanged(Sender: TObject);
begin
  Inc(FSounds);
end;

procedure TTestToneWindow.Renamed(Sender: TObject; const AOld, ANew: string);
begin
  FRenamed := AOld + '>' + ANew;
end;

procedure TTestToneWindow.WriteText(const AFile, AText: string);
var
  B: TBytes;
begin
  B := nil;
  SetLength(B, Length(AText));
  if AText <> '' then Move(AText[1], B[0], Length(AText));
  WriteFileBytes(AFile, B);
end;

{ a control of the window by its class, its hint and (>= 0) its tag }
function TTestToneWindow.Find(AClass: TClass; const AHint: string; ATag: Integer): TControl;
var
  I: Integer;
  C: TComponent;
begin
  for I := 0 to FForm.ComponentCount - 1 do
  begin
    C := FForm.Components[I];
    if (C is AClass) and (TControl(C).Hint = AHint) and ((ATag < 0) or (C.Tag = ATag)) then
      Exit(TControl(C));
  end;
  Fail('No ' + AClass.ClassName + ' "' + AHint + '"');
  Result := nil;
end;

function TTestToneWindow.ModeSwitch: TAuSegmented;
begin
  Result := TAuSegmented(Find(TAuSegmented, 'Choose what changes the sound: nothing, the 5-band EQ or the parametric EQ.'));
end;

{ the AIndex-th number of a row: 0 frequency, 1 gain, 2 Q }
function TTestToneWindow.Field(ARow, AIndex: Integer): TEqField;
var
  I, N: Integer;
  C: TComponent;
begin
  N := 0;
  for I := 0 to FForm.ComponentCount - 1 do
  begin
    C := FForm.Components[I];
    if (C is TEqField) and (TEqField(C).Hint = '') and (C.Tag = ARow) then
    begin
      if N = AIndex then Exit(TEqField(C));
      Inc(N);
    end;
  end;
  Fail(Format('No field %d of row %d', [AIndex, ARow]));
  Result := nil;
end;

function TTestToneWindow.VisibleRows: Integer;
var
  I: Integer;
  C: TComponent;
begin
  Result := 0;
  for I := 0 to FForm.ComponentCount - 1 do
  begin
    C := FForm.Components[I];
    if (C is TAuIconButton) and (TControl(C).Hint = 'Delete this filter') and TControl(C).Visible then Inc(Result);
  end;
end;

{ the profile as its file holds it now }
function TTestToneWindow.Saved: TEqProfile;
var
  Why: string;
begin
  if not FStore.Load(FForm.ProfileName, Result, Why) then Fail('Not saved: ' + Why);
end;

procedure TTestToneWindow.Drop(const AFile: string);
begin
  FForm.OnDropFiles(FForm, [AFile]);
end;

{ The crossfeed of the profile: shown, chosen, saved and heard; greyed while
  the parametric EQ does not play; a profile chosen afterwards brings its
  own; between the profile and the preamp in the Tab order }
procedure TTestToneWindow.TheCrossfeedIsChosenSavedAndHeard;
var
  Feed: TAuCombo;
  Prof, Pre: TControl;
  I, N: Integer;
begin
  Feed := nil;
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuCombo) and (TAuCombo(FForm.Components[I]).Items.Count = 4) and
       (TAuCombo(FForm.Components[I]).Items[2] = 'Medium') then Feed := TAuCombo(FForm.Components[I]);
  AssertNotNull('The crossfeed choice', Feed);
  AssertEquals('Off,Light,Medium,Strong', Feed.Items.CommaText);
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  AssertEquals(SOUND_EQ, FForm.SoundMode);
  AssertTrue('Shown with the parametric EQ', Feed.Visible);
  AssertTrue('And usable', Feed.Enabled);
  AssertEquals('An imported profile has none', EQ_XFEED_OFF, Feed.ItemIndex);
  N := FSounds;
  Feed.ItemIndex := EQ_XFEED_STRONG;
  AssertEquals('In the profile', EQ_XFEED_STRONG, FForm.Profile.Crossfeed);
  AssertEquals('Saved', EQ_XFEED_STRONG, Saved.Crossfeed);
  AssertEquals('Heard', N + 1, FSounds);
  Feed.ItemIndex := EQ_XFEED_LIGHT;
  AssertEquals(EQ_XFEED_LIGHT, Saved.Crossfeed);
  { the Tab order: profile, crossfeed, preamp }
  Prof := nil;
  Pre := nil;
  for I := 0 to FForm.ComponentCount - 1 do
  begin
    if FForm.Components[I] is TAuDropButton then
      if Pos('profile', LowerCase(TAuDropButton(FForm.Components[I]).Hint)) > 0 then
        Prof := TControl(FForm.Components[I]);
    if FForm.Components[I] is TEqField then
      if Pos('level before the filters', TEqField(FForm.Components[I]).Hint) > 0 then
        Pre := TControl(FForm.Components[I]);
  end;
  AssertTrue('Profile before crossfeed', TWinControl(Prof).TabOrder < Feed.TabOrder);
  AssertTrue('Crossfeed before preamp', Feed.TabOrder < TWinControl(Pre).TabOrder);
  AssertTrue('Left of the preamp', Feed.Left + Feed.Width < Pre.Left);
  AssertTrue('Right of the profile', Prof.Left + Prof.Width < Feed.Left);
  { off: shown greyed, nothing to change }
  ModeSwitch.ItemIndex := SOUND_OFF;
  AssertTrue('Still shown', Feed.Visible);
  AssertFalse('Greyed', Feed.Enabled);
  AssertEquals('It keeps its value', EQ_XFEED_LIGHT, Feed.ItemIndex);
  { the 5-band EQ: not shown }
  ModeSwitch.ItemIndex := SOUND_TONE;
  AssertFalse('Not with the 5-band EQ', Feed.Visible);
  { another profile brings its own }
  WriteText(FDir + 'Other.txt', 'Preamp: -2 dB' + #10 + '# Aulumic crossfeed: medium' + #10 +
    'Filter 1: ON PK Fc 300 Hz Gain -2 dB Q 1' + #10);
  Drop(FDir + 'Other.txt');
  AssertEquals(SOUND_EQ, FForm.SoundMode);
  AssertEquals('The other profile''s', EQ_XFEED_MEDIUM, Feed.ItemIndex);
  AssertEquals(EQ_XFEED_MEDIUM, FForm.Profile.Crossfeed);
end;

procedure TTestToneWindow.TheModeChoosesWhatIsShown;
var
  T: TToneState;
  NameB, WhyB: string;
  Slider: TControl;
  Add: TAuButton;
  I: Integer;
begin
  Slider := nil;
  for I := 0 to FForm.ComponentCount - 1 do
    if FForm.Components[I] is TAuToneSlider then Slider := TControl(FForm.Components[I]);
  Add := nil;
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuButton) and (TAuButton(FForm.Components[I]).Caption = 'Add filter') then
      Add := TAuButton(FForm.Components[I]);
  { the tone control's state from outside: its mode, nothing told back }
  T := Default(TToneState);
  T.DirectMode := False;
  T.TrebleDB := 30;
  FForm.SetValues(T);
  AssertEquals(SOUND_TONE, FForm.SoundMode);
  AssertEquals(SOUND_TONE, ModeSwitch.ItemIndex);
  AssertTrue('The bands', Slider.Visible);
  AssertFalse('Not the table', Add.Visible);
  AssertTrue('The bands work', Slider.Enabled);
  AssertEquals('Nothing told back', 0, FSounds);
  { the equalizer chosen in the window }
  ModeSwitch.ItemIndex := SOUND_EQ;
  AssertEquals(1, FSounds);
  AssertEquals(SOUND_EQ, FForm.SoundMode);
  AssertTrue('The tone control is off while the equalizer plays', FForm.Values.DirectMode);
  AssertEquals('Its bands are kept', 30, FForm.Values.TrebleDB);
  AssertFalse(Slider.Visible);
  AssertTrue(Add.Visible);
  AssertEquals('No profile yet', '', FForm.ProfileName);
  { Off: the view chosen last, greyed }
  ModeSwitch.ItemIndex := SOUND_OFF;
  AssertEquals(2, FSounds);
  AssertEquals(SOUND_OFF, FForm.SoundMode);
  AssertTrue(Add.Visible);
  AssertFalse('Greyed', Add.Enabled);
  ModeSwitch.ItemIndex := SOUND_TONE;
  AssertTrue(Slider.Visible);
  AssertFalse(FForm.Values.DirectMode);
  { the tone control switched off from outside: Off; again on: the tone control }
  T.DirectMode := True;
  FForm.SetValues(T);
  AssertEquals(SOUND_OFF, FForm.SoundMode);
  AssertTrue('The bands of before stay shown', Slider.Visible);
  AssertFalse(Slider.Enabled);
  { the equalizer chosen with profiles in the store: the first one }
  WriteText(FDir + 'B.txt', HD650);
  WriteText(FDir + 'A.txt', 'Preamp: -1 dB');
  AssertTrue(FStore.ImportFile(FDir + 'B.txt', NameB, WhyB));
  AssertTrue(FStore.ImportFile(FDir + 'A.txt', NameB, WhyB));
  ModeSwitch.ItemIndex := SOUND_EQ;
  AssertEquals('A', FForm.ProfileName);
  AssertEquals(-1.0, FForm.Profile.PreampDB, 1e-9);
  { set from outside: the mode and the profile, nothing told back }
  I := FSounds;
  FForm.SetSound(SOUND_EQ, 'B');
  AssertEquals('B', FForm.ProfileName);
  AssertEquals(2, FForm.Profile.Left.Count);
  AssertEquals(2, VisibleRows);
  FForm.SetSound(SOUND_EQ, 'Not there');
  AssertEquals('', FForm.ProfileName);
  AssertEquals(0, VisibleRows);
  AssertEquals(I, FSounds);
  AssertEquals('', Told);
end;

procedure TTestToneWindow.ADroppedProfileIsImportedAndPlays;
var
  P, Want: TEqProfile;
  Why: string;
begin
  WriteText(FDir + 'Sennheiser HD 650 ParametricEQ.txt', HD650);
  AssertEquals(SOUND_OFF, FForm.SoundMode);
  Drop(FDir + 'Sennheiser HD 650 ParametricEQ.txt');
  AssertEquals('Told once', 1, FSounds);
  AssertEquals(SOUND_EQ, FForm.SoundMode);
  AssertEquals(SOUND_EQ, ModeSwitch.ItemIndex);
  AssertEquals('Sennheiser HD 650', FForm.ProfileName);
  AssertTrue(EqProfileFromText(HD650, Want, Why));
  AssertTrue(EqSameProfile(Want, FForm.Profile));
  AssertTrue('In the store', FStore.Load('Sennheiser HD 650', P, Why));
  AssertEquals(2, VisibleRows);
  AssertEquals('105 Hz', Field(0, 0).Text);
  AssertEquals('+6.5 dB', Field(0, 1).Text);
  AssertEquals('0.70', Field(0, 2).Text);
  AssertEquals('3.2 kHz', Field(1, 0).Text);
  AssertEquals('', Told);
end;

procedure TTestToneWindow.ATypedNumberIsSavedAndHeard;
var
  F: TEqField;
  N: Integer;
begin
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  N := FSounds;
  { typed, with what people type }
  F := Field(1, 0);
  TypeIn(F, '4.5k');
  AssertEquals(4500.0, FForm.Profile.Left.Filters[1].Hz, 1e-9);
  AssertEquals(4500.0, Saved.Left.Filters[1].Hz, 1e-9);
  AssertEquals('Heard', N + 1, FSounds);
  AssertEquals('What was typed stays in the field', '4.5k', F.Text);
  TypeIn(F, '2500 Hz');
  AssertEquals(2500.0, Saved.Left.Filters[1].Hz, 1e-9);
  TypeIn(F, '1,2 kHz');
  AssertEquals(1200.0, Saved.Left.Filters[1].Hz, 1e-9);
  { a half-typed or out-of-range number changes nothing }
  N := FSounds;
  TypeIn(F, '5');
  TypeIn(F, '90000');
  TypeIn(F, 'abc');
  AssertEquals(N, FSounds);
  AssertEquals(1200.0, Saved.Left.Filters[1].Hz, 1e-9);
  { the gain with a comma, the Q }
  TypeIn(Field(1, 1), '-4,5');
  AssertEquals(-4.5, Saved.Left.Filters[1].GainDB, 1e-9);
  TypeIn(Field(1, 2), '3.3');
  AssertEquals(3.3, Saved.Left.Filters[1].Q, 1e-9);
  { stepped: a gain by 0.1 dB, Ctrl 1 dB; a frequency a twelfth of an octave }
  F := Field(0, 1);
  TypeIn(F, '6.5');
  Key(F, VK_UP, []);
  AssertEquals(6.6, Saved.Left.Filters[0].GainDB, 1e-9);
  AssertEquals('+6.6 dB', F.Text);
  Key(F, VK_DOWN, [ssCtrl]);
  AssertEquals(5.6, Saved.Left.Filters[0].GainDB, 1e-9);
  F := Field(0, 0);
  for N := 1 to 12 do Key(F, VK_UP, []);
  AssertEquals('An octave up in twelve steps', 210.0, Saved.Left.Filters[0].Hz, 0.5);
  { the preamp }
  TypeIn(TEqField(Find(TEqField, 'The level before the filters, to make room for a boost.')), '-8');
  AssertEquals(-8.0, Saved.PreampDB, 1e-9);
end;

procedure TTestToneWindow.FiltersAreAddedSwitchedOffAndDeleted;
var
  Add: TAuButton;
  Kind: TAuCombo;
  I: Integer;
begin
  ModeSwitch.ItemIndex := SOUND_EQ;
  Add := nil;
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuButton) and (TAuButton(FForm.Components[I]).Caption = 'Add filter') then
      Add := TAuButton(FForm.Components[I]);
  { the first filter makes a profile }
  Add.Click;
  AssertEquals('New profile', FForm.ProfileName);
  AssertEquals(1, Saved.Left.Count);
  AssertTrue('A new filter does nothing yet', EqDoesNothing(Saved, 48000));
  AssertEquals(1, VisibleRows);
  TypeIn(Field(0, 1), '3');
  AssertFalse(EqDoesNothing(Saved, 48000));
  { switched off: kept, greyed }
  TAuCheckBox(Find(TAuCheckBox, 'Switch this filter on or off.', 0)).Checked := False;
  AssertFalse(Saved.Left.Filters[0].Enabled);
  AssertFalse('Greyed', Field(0, 1).Enabled);
  AssertTrue(EqDoesNothing(Saved, 48000));
  TAuCheckBox(Find(TAuCheckBox, 'Switch this filter on or off.', 0)).Checked := True;
  { to the limit }
  for I := 2 to EQ_MAX_FILTERS do Add.Click;
  AssertEquals(EQ_MAX_FILTERS, Saved.Left.Count);
  AssertFalse('Full', Add.Enabled);
  { deleted: the one below takes its place }
  TypeIn(Field(1, 0), '777');
  TAuIconButton(Find(TAuIconButton, 'Delete this filter', 0)).Click;
  AssertEquals(EQ_MAX_FILTERS - 1, Saved.Left.Count);
  AssertEquals(777.0, Saved.Left.Filters[0].Hz, 1e-9);
  AssertTrue(Add.Enabled);
  AssertEquals(EQ_MAX_FILTERS - 1, VisibleRows);
  { another type: a pass has no gain }
  Kind := nil;
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuCombo) and (FForm.Components[I].Tag = 0) and
       (TControl(FForm.Components[I]).Parent = Field(0, 0).Parent) then
      Kind := TAuCombo(FForm.Components[I]);
  AssertEquals('Peak', Kind.Text);
  Kind.ItemIndex := Ord(ekHighPass);
  AssertTrue(Saved.Left.Filters[0].Kind = ekHighPass);
  AssertFalse('No gain to set', Field(0, 1).Enabled);
  AssertEquals('', Field(0, 1).Text);
end;

procedure TTestToneWindow.LeftAndRightApartAndTogether;
var
  Split: TAuSwitch;
  Side: TAuSegmented;
  I: Integer;
begin
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  Split := nil;
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuSwitch) and (TAuSwitch(FForm.Components[I]).Caption = 'Left and right separately') then
      Split := TAuSwitch(FForm.Components[I]);
  Side := TAuSegmented(Find(TAuSegmented, 'The channel whose filters the table shows.'));
  AssertFalse('No channel choice yet', Side.Visible);
  Split.Checked := True;
  AssertTrue('Apart in the window', FForm.Profile.Split);
  AssertTrue('The channel choice', Side.Visible);
  AssertTrue('Both begin alike', EqSameSide(FForm.Profile.Left, FForm.Profile.Right));
  { (two channels with the same filters are one list in the file) }
  AssertFalse('Alike in the file', Saved.Split);
  { the right channel changed }
  Side.ItemIndex := 1;
  TypeIn(Field(0, 1), '+2');
  AssertEquals(2.0, Saved.Right.Filters[0].GainDB, 1e-9);
  AssertEquals('The left one stays', 6.5, Saved.Left.Filters[0].GainDB, 1e-9);
  Side.ItemIndex := 0;
  AssertEquals('+6.5 dB', Field(0, 1).Text);
  { together again: asked first, as they differ; no keeps them apart }
  AskAnswer := False;
  Split.Checked := False;
  AssertEquals(1, Asked);
  AssertTrue('Still apart', Split.Checked);
  AssertTrue('Still apart in the file', Saved.Split);
  AskAnswer := True;
  Split.Checked := False;
  AssertEquals(2, Asked);
  AssertFalse('Together', Saved.Split);
  AssertEquals('The left filters for both', 6.5, Saved.Left.Filters[0].GainDB, 1e-9);
  { alike: no question }
  Split.Checked := True;
  Split.Checked := False;
  AssertEquals(2, Asked);
end;

procedure TTestToneWindow.AProfileIsRenamedPutBackAndDeleted;
begin
  WriteText(FDir + 'HD.txt', HD650);
  WriteText(FDir + 'Room.txt', 'Preamp: -3 dB');
  Drop(FDir + 'Room.txt');
  Drop(FDir + 'HD.txt');
  AssertEquals('HD', FForm.ProfileName);
  { renamed: the store, the window and those who chose it follow }
  NameAnswer := 'Sennheiser';
  TAuToneFormAccess(FForm).ProfileRename(nil);
  AssertEquals('Sennheiser', FForm.ProfileName);
  AssertEquals('HD>Sennheiser', FRenamed);
  AssertTrue(FStore.Exists('Sennheiser'));
  AssertFalse(FStore.Exists('HD'));
  { a name that is taken: said, nothing changed }
  NameAnswer := 'room';
  TAuToneFormAccess(FForm).ProfileRename(nil);
  AssertEquals('Sennheiser', FForm.ProfileName);
  AssertTrue(Pos('already', Told) > 0);
  Told := '';
  { edited, then put back to what was imported }
  TypeIn(Field(0, 1), '1');
  AssertEquals(1.0, Saved.Left.Filters[0].GainDB, 1e-9);
  TAuToneFormAccess(FForm).ProfileRestore(nil);
  AssertEquals(6.5, FForm.Profile.Left.Filters[0].GainDB, 1e-9);
  AssertEquals(6.5, Saved.Left.Filters[0].GainDB, 1e-9);
  AssertEquals('+6.5 dB', Field(0, 1).Text);
  { deleted after the question: the next profile takes its place }
  AskAnswer := False;
  TAuToneFormAccess(FForm).ProfileDelete(nil);
  AssertTrue('Not without a yes', FStore.Exists('Sennheiser'));
  AskAnswer := True;
  TAuToneFormAccess(FForm).ProfileDelete(nil);
  AssertFalse(FStore.Exists('Sennheiser'));
  AssertEquals('Sennheiser>', FRenamed);
  AssertEquals('Room', FForm.ProfileName);
  TAuToneFormAccess(FForm).ProfileDelete(nil);
  AssertEquals('', FForm.ProfileName);
  AssertEquals(0, VisibleRows);
  AssertEquals(SOUND_EQ, FForm.SoundMode);
end;

procedure TTestToneWindow.ARefusedFileSaysWhy;
begin
  WriteText(FDir + 'Graphic.txt', 'GraphicEQ: 20 -1.0; 100 2.0');
  Drop(FDir + 'Graphic.txt');
  AssertTrue('Said: ' + Told, Pos('Graphic.txt', Told) > 0);
  AssertTrue(Pos('graphiceq', LowerCase(Told)) > 0);
  AssertEquals('Nothing changed', SOUND_OFF, FForm.SoundMode);
  AssertEquals(0, FSounds);
  { one good and one refused: the good one plays, the other is named }
  Told := '';
  WriteText(FDir + 'Good.txt', HD650);
  FForm.OnDropFiles(FForm, [FDir + 'Graphic.txt', FDir + 'Good.txt']);
  AssertEquals('Good', FForm.ProfileName);
  AssertEquals(SOUND_EQ, FForm.SoundMode);
  AssertTrue(Pos('Graphic.txt', Told) > 0);
  AssertFalse(Pos('Good.txt', Told) > 0);
end;

{ the curve may rise by at most EQ_MAX_BOOST_DB: a gain typed beyond it
  brings the preamp down, and the preamp field shows it }
procedure TTestToneWindow.ABoostBeyondTheLimitLowersThePreamp;
begin
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  TypeIn(TEqField(Find(TEqField, 'The level before the filters, to make room for a boost.')), '+5');
  TypeIn(Field(1, 1), '+28');
  AssertTrue('Within the limit', EqMaxBoostDB(FForm.Profile) <= EQ_MAX_BOOST_DB + 0.01);
  AssertEquals('The gain stays as typed', 28.0, FForm.Profile.Left.Filters[1].GainDB, 1e-9);
  AssertTrue('The preamp came down', FForm.Profile.PreampDB < 0.0);
  AssertEquals('And is saved so', FForm.Profile.PreampDB, Saved.PreampDB, 0.01);
  { (the fields of the equalizer write a point on every PC, as its files do) }
  AssertEquals(PointNotation(FormatFloat('+0.0;-0.0;0.0', FForm.Profile.PreampDB)) + ' dB',
    TEqField(Find(TEqField, 'The level before the filters, to make room for a boost.')).Text);
end;

procedure TTestToneWindow.TheRemotesToneSwitch;
begin
  AssertEquals(SOUND_TONE, SoundModeAfterTone(SOUND_OFF, True));
  AssertEquals(SOUND_TONE, SoundModeAfterTone(SOUND_EQ, True));
  AssertEquals(SOUND_TONE, SoundModeAfterTone(SOUND_TONE, True));
  AssertEquals(SOUND_OFF, SoundModeAfterTone(SOUND_TONE, False));
  AssertEquals('Off leaves the equalizer', SOUND_EQ, SoundModeAfterTone(SOUND_EQ, False));
  AssertEquals(SOUND_OFF, SoundModeAfterTone(SOUND_OFF, False));
end;

{ A file with an all-pass filter and a delay is imported with the filters
  that change the level, and the window says what was left out. Unused
  places and header lines are nothing to tell. }
procedure TTestToneWindow.WhatAnImportLeavesOutIsSaid;
begin
  WriteText(FDir + 'Room.txt', HD650 + 'Filter 3: ON AP Fc 900 Hz Q 0.707' + #10 + 'Delay: 2.5 ms' + #10 +
    'Filter 4: ON None' + #10);
  Drop(FDir + 'Room.txt');
  AssertEquals('Imported', 'Room', FForm.ProfileName);
  AssertEquals('The two that change the level', 2, FForm.Profile.Left.Count);
  AssertTrue('The all-pass is named: ' + Told, Pos('all-pass', Told) > 0);
  AssertTrue('The delay is named', Pos('delay', Told) > 0);
  AssertTrue('With the file', Pos('Room.txt', Told) > 0);
  AssertEquals('Unused places are nothing to tell', 0, Pos('None', Told));
  Told := '';
  WriteText(FDir + 'Plain.txt', 'Notes:mine' + #10 + HD650 + 'Filter 3: ON None' + #10);
  Drop(FDir + 'Plain.txt');
  AssertEquals('Plain', FForm.ProfileName);
  AssertEquals('Nothing to tell', '', Told);
end;

{ A room correction is a file for each speaker. The second file's filters
  become the right channel of the profile shown: the left ones stay, the
  channels are apart, the table shows the right one, the lower preamp holds
  for both (and that is said), the profile is saved and heard. A file that
  cannot be read changes nothing. }
procedure TTestToneWindow.AFileIsImportedForOneChannel;
const
  RIGHT_FILE =
    'Filter Settings file' + #10 + 'Equaliser: Generic' + #10 +
    'Filter  1: ON  PK       Fc   44.0 Hz  Gain  -7.0 dB  Q  6.000' + #10 +
    'Filter  2: ON  PK       Fc   61.0 Hz  Gain  -3.0 dB  Q  8.000' + #10 +
    'Filter  3: ON  PK       Fc  130.0 Hz  Gain  -2.0 dB  Q  5.000' + #10 +
    'Filter  4: ON  None' + #10;
var
  N, I, K: Integer;
  S: TEqProfile;
  M: TAuMenu;
begin
  WriteText(FDir + 'Left.txt', HD650);
  Drop(FDir + 'Left.txt');
  WriteText(FDir + 'Right.txt', RIGHT_FILE);
  M := TAuToneFormAccess(FForm).FillProfileMenu;
  for I := 0 to M.Count - 1 do
    AssertEquals('No entry for a channel while both share one list', 0, Pos('channel', M.Item(I).Caption));
  { with one list for both channels there is no channel to import for }
  TAuToneFormAccess(FForm).ImportChannelFile(FDir + 'Right.txt', True);
  AssertFalse('Nothing happens', FForm.Profile.Split);
  AssertEquals(2, FForm.Profile.Left.Count);
  { apart, the left channel shown: the file for the right channel goes there, and the table shows it }
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuSwitch) and (TAuSwitch(FForm.Components[I]).Caption = 'Left and right separately') then
      TAuSwitch(FForm.Components[I]).Checked := True;
  TAuSegmented(Find(TAuSegmented, 'The channel whose filters the table shows.')).ItemIndex := 0;
  N := FSounds;
  TAuToneFormAccess(FForm).ImportChannelFile(FDir + 'Right.txt', True);
  AssertEquals('The same profile', 'Left', FForm.ProfileName);
  AssertTrue('Apart', FForm.Profile.Split);
  AssertEquals('The left filters stay', 2, FForm.Profile.Left.Count);
  AssertEquals(105.0, FForm.Profile.Left.Filters[0].Hz, 1e-9);
  AssertEquals('The right ones are the second file''s', 3, FForm.Profile.Right.Count);
  AssertEquals(44.0, FForm.Profile.Right.Filters[0].Hz, 1e-9);
  AssertEquals(130.0, FForm.Profile.Right.Filters[2].Hz, 1e-9);
  AssertEquals('The table shows the right channel', 44.0, Field(0, 0).ValueD, 1e-9);
  AssertEquals('Three rows', 3, VisibleRows);
  AssertTrue('Heard', FSounds > N);
  S := Saved;
  AssertTrue('Saved apart', S.Split);
  AssertEquals(3, S.Right.Count);
  AssertEquals(2, S.Left.Count);
  { the first file's preamp was -6.2 dB, the second has none: the lower holds, and that is said }
  AssertEquals('The lower preamp', -6.2, S.PreampDB, 1e-9);
  AssertTrue('Said: ' + Told, Pos('preamp', LowerCase(Told)) > 0);
  { a second file with a lower preamp, and with its own two channels: its right one }
  Told := '';
  WriteText(FDir + 'Both.txt', 'Preamp: -9 dB' + #10 + 'Channel: L' + #10 +
    'Filter 1: ON PK Fc 50 Hz Gain -1 dB Q 2' + #10 + 'Channel: R' + #10 +
    'Filter 1: ON PK Fc 70 Hz Gain -2 dB Q 3' + #10 + 'Filter 2: ON AP Fc 900 Hz Q 0.7' + #10);
  TAuToneFormAccess(FForm).ImportChannelFile(FDir + 'Both.txt', True);
  AssertEquals(1, Saved.Right.Count);
  AssertEquals('Its right channel', 70.0, Saved.Right.Filters[0].Hz, 1e-9);
  AssertEquals('The left stays', 105.0, Saved.Left.Filters[0].Hz, 1e-9);
  AssertEquals('The lower preamp', -9.0, Saved.PreampDB, 1e-9);
  AssertTrue('What was left out is said', Pos('all-pass', Told) > 0);
  { a file that is refused changes nothing and says why }
  Told := '';
  WriteText(FDir + 'Bad.txt', 'GraphicEQ: 20 -1; 100 2');
  TAuToneFormAccess(FForm).ImportChannelFile(FDir + 'Bad.txt', True);
  AssertEquals('Unchanged', 70.0, Saved.Right.Filters[0].Hz, 1e-9);
  AssertTrue('Says why: ' + Told, Pos('Bad.txt', Told) > 0);
  { the same preamp: nothing to say about it }
  Told := '';
  WriteText(FDir + 'Same.txt', 'Preamp: -9 dB' + #10 + 'Filter 1: ON PK Fc 80 Hz Gain -2 dB Q 3' + #10);
  TAuToneFormAccess(FForm).ImportChannelFile(FDir + 'Same.txt', True);
  AssertEquals(80.0, Saved.Right.Filters[0].Hz, 1e-9);
  AssertEquals('Nothing to say', '', Told);
  { the menu has an entry for each channel, right under Import, only while they are apart }
  M := TAuToneFormAccess(FForm).FillProfileMenu;
  K := -1;
  for I := 0 to M.Count - 1 do
    if M.Item(I).Caption = 'Import...' then K := I;
  AssertTrue('Import is there', K >= 0);
  AssertEquals('Import for the left channel...', M.Item(K + 1).Caption);
  AssertEquals('Import for the right channel...', M.Item(K + 2).Caption);
  AssertEquals('The left one', 0, Integer(M.Item(K + 1).Tag));
  AssertEquals('The right one', 1, Integer(M.Item(K + 2).Tag));
  { the right channel shown: a file for the left channel goes there (its left channel when it has two), and the table shows it }
  TAuSegmented(Find(TAuSegmented, 'The channel whose filters the table shows.')).ItemIndex := 1;
  TAuToneFormAccess(FForm).ImportChannelFile(FDir + 'Both.txt', False);
  AssertEquals(1, Saved.Left.Count);
  AssertEquals('Its left channel', 50.0, Saved.Left.Filters[0].Hz, 1e-9);
  AssertEquals('The right stays', 80.0, Saved.Right.Filters[0].Hz, 1e-9);
  AssertEquals('The table shows the left channel', 50.0, Field(0, 0).ValueD, 1e-9);
end;

{ ---- the points on the curve ---- }

function TheCurve(AForm: TAuToneForm): TAuToneCurveAccess;
var
  I: Integer;
begin
  Result := nil;
  for I := 0 to AForm.ComponentCount - 1 do
    if AForm.Components[I] is TAuToneCurve then Exit(TAuToneCurveAccess(AForm.Components[I]));
end;

{ the point of a band or a filter (its tag), -1: none }
function PointOf(C: TAuToneCurve; ATag: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  for I := 0 to High(C.Handles) do
    if C.Handles[I].Tag = ATag then Exit(I);
end;

{ pressed at the point of ATag, moved by DX, DY in two steps, let go (or not) }
procedure DragPoint(C: TAuToneCurveAccess; ATag, DX, DY: Integer; AShift: TShiftState; ALetGo: Boolean = True);
var
  I, X, Y: Integer;
begin
  I := PointOf(C, ATag);
  if I < 0 then raise Exception.CreateFmt('No point for %d', [ATag]);
  X := Round(C.HandleX(I));
  Y := Round(C.HandleY(I));
  C.MouseDown(mbLeft, AShift, X, Y);
  C.MouseMove(AShift + [ssLeft], X + DX div 2, Y + DY div 2);
  C.MouseMove(AShift + [ssLeft], X + DX, Y + DY);
  if ALetGo then C.MouseUp(mbLeft, AShift, X + DX, Y + DY);
end;

procedure WheelOn(C: TAuToneCurveAccess; ATag, ADelta: Integer; AShift: TShiftState);
var
  I: Integer;
begin
  I := PointOf(C, ATag);
  if I < 0 then raise Exception.CreateFmt('No point for %d', [ATag]);
  C.DoMouseWheel(AShift, ADelta, Point(Round(C.HandleX(I)), Round(C.HandleY(I))));
end;

procedure DoubleClickOn(C: TAuToneCurveAccess; ATag: Integer);
var
  I, X, Y: Integer;
begin
  I := PointOf(C, ATag);
  if I < 0 then raise Exception.CreateFmt('No point for %d', [ATag]);
  X := Round(C.HandleX(I));
  Y := Round(C.HandleY(I));
  C.MouseMove([], X, Y);
  C.MouseDown(mbLeft, [ssDouble], X, Y);
  C.DblClick;
  C.MouseUp(mbLeft, [], X, Y);
end;

{ a frequency on three significant digits }
function OnThreeDigits(Hz: Double): Boolean;
var
  Step: Double;
begin
  Step := Power(10.0, Floor(Log10(Hz)) - 2);
  Result := Abs(Hz / Step - Round(Hz / Step)) < 1e-6;
end;

{ A filter's point is dragged: across moves its frequency (on three digits),
  up its gain (in tenths of a dB); the point moves from where it was, not to
  the pointer; the table follows; the sound follows at every step; the file
  is written when the point is let go. Shift keeps the frequency. }
procedure TTestToneWindow.ADraggedPointMovesItsFilterAndIsSavedWhenLetGo;
var
  C: TAuToneCurveAccess;
  N, I, X, Y: Integer;
  F: TEqFilter;
begin
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  C := TheCurve(FForm);
  AssertEquals('A point per filter', 2, Length(C.Handles));
  AssertEquals('Numbered as the table', 2, C.Handles[PointOf(C, 1)].Num);
  AssertEquals('At its frequency', 3200.0, C.Handles[PointOf(C, 1)].Hz, 1e-9);
  AssertEquals('At its gain', -3.4, C.Handles[PointOf(C, 1)].Db, 1e-9);
  { pressed beside its middle and moved one pixel: no jump to the pointer }
  I := PointOf(C, 1);
  X := Round(C.HandleX(I)) + 4;
  Y := Round(C.HandleY(I)) + 4;
  C.MouseDown(mbLeft, [], X, Y);
  C.MouseMove([ssLeft], X, Y - 1);
  C.MouseUp(mbLeft, [], X, Y - 1);
  AssertEquals('One pixel up: a little', -3.4, FForm.Profile.Left.Filters[1].GainDB, 0.31);
  AssertEquals('Not across', 3200.0, FForm.Profile.Left.Filters[1].Hz, 1e-9);
  { dragged right and up, held }
  N := FSounds;
  DragPoint(C, 1, 40, -30, [], False);
  F := FForm.Profile.Left.Filters[1];
  AssertTrue('Higher', F.Hz > 3600);
  AssertTrue('On three digits: ' + FloatToStr(F.Hz), OnThreeDigits(F.Hz));
  AssertTrue('Louder', F.GainDB > 0);
  AssertEquals('In tenths', Round(F.GainDB * 10) / 10, F.GainDB, 1e-9);
  AssertEquals('The table follows', F.Hz, Field(1, 0).ValueD, 1e-9);
  AssertEquals('The table follows', F.GainDB, Field(1, 1).ValueD, 1e-9);
  AssertEquals('The point follows', F.Hz, C.Handles[PointOf(C, 1)].Hz, 1e-9);
  AssertTrue('Heard while dragging', FSounds >= N + 2);
  AssertTrue('Not written while held', Saved.Left.Filters[1].Hz < 3300);
  C.MouseUp(mbLeft, [], 0, 0);
  AssertEquals('Written when let go', F.Hz, Saved.Left.Filters[1].Hz, 1e-9);
  AssertEquals('Written when let go', F.GainDB, Saved.Left.Filters[1].GainDB, 1e-9);
  { Shift: only the gain }
  DragPoint(C, 0, 60, 20, [ssShift]);
  AssertEquals('Shift keeps the frequency', 105.0, Saved.Left.Filters[0].Hz, 1e-9);
  AssertTrue('Quieter', Saved.Left.Filters[0].GainDB < 6.5);
  { a press beside every point drags nothing }
  N := FSounds;
  C.MouseDown(mbLeft, [], 2, 2);
  C.MouseMove([ssLeft], 60, 60);
  C.MouseUp(mbLeft, [], 60, 60);
  AssertEquals('Nothing dragged', N, FSounds);
end;

{ The wheel on a point makes its filter narrower (up) or wider (down) by a
  sixth of an octave's worth of Q (Ctrl: a quarter of that), within its
  kind's limits; beside the points it does nothing. A double click puts the
  gain to 0 dB; the point stays, to be dragged again. }
procedure TTestToneWindow.TheWheelAndADoubleClickOnAPoint;
var
  C: TAuToneCurveAccess;
  N: Integer;
begin
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  C := TheCurve(FForm);
  WheelOn(C, 1, 120, []);
  AssertEquals('Narrower', 2.81, Saved.Left.Filters[1].Q, 1e-9);
  AssertEquals('The table follows', 2.81, Field(1, 2).ValueD, 1e-9);
  WheelOn(C, 1, -120, []);
  WheelOn(C, 1, -120, []);
  AssertEquals('Wider', 2.23, Saved.Left.Filters[1].Q, 1e-9);
  WheelOn(C, 1, 120, [ssCtrl]);
  AssertEquals('Ctrl: finer', 2.30, Saved.Left.Filters[1].Q, 1e-9);
  { a shelf stops at its limit }
  for N := 1 to 30 do WheelOn(C, 0, 120, []);
  AssertEquals('A shelf at most', EQ_MAX_SHELF_Q, Saved.Left.Filters[0].Q, 1e-9);
  { beside the points }
  N := FSounds;
  AssertFalse('Not taken', C.DoMouseWheel([], 120, Point(2, 2)));
  AssertEquals(N, FSounds);
  { a double click: 0 dB, the point stays }
  DoubleClickOn(C, 1);
  AssertEquals('0 dB', 0.0, Saved.Left.Filters[1].GainDB, 1e-9);
  AssertEquals('0 dB in the table', 0.0, Field(1, 1).ValueD, 1e-9);
  AssertTrue('The point stays', PointOf(C, 1) >= 0);
  AssertEquals('At 0 dB', 0.0, C.Handles[PointOf(C, 1)].Db, 1e-9);
end;

{ A pass filter has no gain: its point lies on the curve and moves across
  only. A filter that is off has no point (the other keeps its number); the
  points are those of the channel in the table; a greyed view has none. }
procedure TTestToneWindow.APassFilterMovesAcrossAndAnOffFilterHasNoPoint;
var
  C: TAuToneCurveAccess;
  Kind: TAuCombo;
  Hz: Double;
  I: Integer;
begin
  WriteText(FDir + 'HD.txt', HD650);
  Drop(FDir + 'HD.txt');
  C := TheCurve(FForm);
  Kind := TAuCombo(Find(TAuCombo, '', 1));
  Kind.ItemIndex := Ord(ekHighPass);
  AssertEquals('High-pass', Ord(ekHighPass), Ord(FForm.Profile.Left.Filters[1].Kind));
  Hz := FForm.Profile.Left.Filters[1].Hz;
  DragPoint(C, 1, -30, -40, []);
  AssertTrue('Across', Saved.Left.Filters[1].Hz < Hz);
  { (a pass filter is saved without a gain: the window's own value is looked at) }
  AssertEquals('The gain is not dragged', -3.4, FForm.Profile.Left.Filters[1].GainDB, 1e-9);
  AssertEquals('On the curve', EqResponseDB(FForm.Profile, False, 44100, Saved.Left.Filters[1].Hz, False),
    C.Handles[PointOf(C, 1)].Db, 1e-6);
  { the first filter off: one point, numbered 2 }
  TAuCheckBox(Find(TAuCheckBox, 'Switch this filter on or off.', 0)).Checked := False;
  AssertEquals('One point', 1, Length(C.Handles));
  AssertEquals('Numbered as its row', 2, C.Handles[0].Num);
  { the right channel apart, shown: its filters' points }
  for I := 0 to FForm.ComponentCount - 1 do
    if (FForm.Components[I] is TAuSwitch) and (TAuSwitch(FForm.Components[I]).Caption = 'Left and right separately') then
      TAuSwitch(FForm.Components[I]).Checked := True;
  TAuSegmented(Find(TAuSegmented, 'The channel whose filters the table shows.')).ItemIndex := 1;
  TAuCheckBox(Find(TAuCheckBox, 'Switch this filter on or off.', 0)).Checked := True;
  AssertEquals('The right channel''s', 2, Length(C.Handles));
  DragPoint(C, 0, 40, 0, []);
  AssertTrue('The right one moved', Saved.Right.Filters[0].Hz > 105.0);
  AssertEquals('The left one stays', 105.0, Saved.Left.Filters[0].Hz, 1e-9);
  { off: none }
  ModeSwitch.ItemIndex := SOUND_OFF;
  AssertEquals('Greyed: no points', 0, Length(C.Handles));
end;

{ The tone control's five points, numbered as the bands: up and down by the
  sliders' 0.5 dB steps, across to the nearest frequency the band offers
  (the bass and the low mid keep their order), the wheel on a middle band
  its width, a double click 0 dB. }
procedure TTestToneWindow.TheBandsAreDraggedWithinTheirSteps;
var
  C: TAuToneCurveAccess;
  T: TToneState;
  G, Hz, W: TToneInts;
  B: Integer;
begin
  T := Default(TToneState);
  T.DirectMode := False;
  FForm.SetValues(T);
  C := TheCurve(FForm);
  AssertEquals('Five points', TONE_BANDS, Length(C.Handles));
  for B := 0 to TONE_BANDS - 1 do
    AssertEquals('Numbered as the bands', B + 1, C.Handles[PointOf(C, B)].Num);
  { the mid up, on the grid, its frequency kept with Shift }
  DragPoint(C, 2, 30, -30, [ssShift]);
  G := ToneGainsOf(FForm.Values);
  Hz := ToneFreqsOf(FForm.Values);
  AssertTrue('Up', G[2] > 0);
  AssertEquals('On the 0.5 dB grid', 0, G[2] mod 5);
  AssertEquals('Shift: the frequency stays', 1000, Hz[2]);
  AssertEquals('The point follows', G[2] / 10, C.Handles[PointOf(C, 2)].Db, 1e-9);
  { a little right: the next of its own choices (1 kHz to 1.5 kHz) }
  DragPoint(C, 2, 27, 0, []);
  AssertEquals('The next choice of the mid', 1500, ToneFreqsOf(FForm.Values)[2]);
  { far right: its highest choice }
  DragPoint(C, 2, 300, 0, []);
  AssertEquals('The highest of the mid', 2500, ToneFreqsOf(FForm.Values)[2]);
  { the bass to its highest, then the low mid to its lowest: the bass gives way }
  DragPoint(C, 0, 300, 0, []);
  AssertEquals(250, ToneFreqsOf(FForm.Values)[0]);
  DragPoint(C, 1, -300, 0, []);
  Hz := ToneFreqsOf(FForm.Values);
  AssertEquals(220, Hz[1]);
  AssertTrue('In order', Hz[0] < Hz[1]);
  { the wheel: a middle band narrower and wider, a shelf has no width }
  WheelOn(C, 2, 120, []);
  AssertEquals('Narrow', TONE_WIDTH_NARROW, ToneWidthsOf(FForm.Values)[2]);
  WheelOn(C, 2, 120, []);
  AssertEquals('Stays narrow', TONE_WIDTH_NARROW, ToneWidthsOf(FForm.Values)[2]);
  WheelOn(C, 2, -120, []);
  WheelOn(C, 2, -120, []);
  AssertEquals('Wide', TONE_WIDTH_WIDE, ToneWidthsOf(FForm.Values)[2]);
  W := ToneWidthsOf(FForm.Values);
  WheelOn(C, 0, 120, []);
  AssertEquals('A shelf: nothing', W[0], ToneWidthsOf(FForm.Values)[0]);
  { a double click: 0 dB }
  DoubleClickOn(C, 2);
  AssertEquals('0 dB', 0, ToneGainsOf(FForm.Values)[2]);
  { the tone control off: no points }
  ModeSwitch.ItemIndex := SOUND_OFF;
  AssertEquals('Off: no points', 0, Length(C.Handles));
end;

initialization
  RegisterTest(TTestToneWindow);

end.
