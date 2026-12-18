unit AuToneForm;

{ ==============================================================================
  AulumicNS - AuToneForm
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tone control window: five bands (bass, low mid, mid, high mid,
  treble), each with a selectable frequency and a vertical slider
  (-10 .. +10 dB in 0.1 dB steps); a "semi Baxandall" tone control with
  three bands between the two shelves. Changes apply at
  once (OnChange); Enabled off, or all bands at 0 dB, keeps the playback
  bit-perfect. Above the bands: the curve of all bands together
  (TAuToneCurve), from the coefficients the engine uses, and a line that
  says how much the automatic headroom lowered the level (SetHeadroom).
  The values are a TToneState (ALAudioTypes; DirectMode = disabled, gains
  in tenths of a dB).

  What plays is chosen at the top: Off, Tone control or Equalizer (SoundMode,
  SOUND_* of uEqStore), for the output device named beside it. Equalizer
  shows the parametric equalizer in place of the bands: a profile of the
  store (its menu imports, exports, makes, renames, puts back and deletes
  profiles; files dropped on the window are imported), the preamp, the same
  curve and a table of filters for one channel or each. A change is saved to
  the profile's file and heard at once (OnSoundChange). The top line also
  holds the profile's crossfeed (off, light, medium, strong). Off
  shows the view that was chosen last, greyed.

  Slider keys: Up / Down 0.5 dB (Ctrl 0.1 dB), Page Up / Down 2 dB,
  Home or a double click = 0 dB; the mouse wheel moves 0.5 dB. The steps
  and a mouse drag land on the 0.5 dB grid (Ctrl: 0.1 dB).
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Controls, Forms, Dialogs, LCLType,
  AuGfx, AuTheme, AuIcons, AuControls, AuMenus, AuForms, AuExtra, AuDialogs, ALAudioTypes, uToneControl, uTonePresets,
  AuParamEq, uEqStore;

const
  ToneMaxDb = 100;                        // tenths: +-10.0 dB
  { the frequencies each band offers (as TONE_..._HZ_OPTIONS in uAppStrings).
    The three middle bands share out the range of the one Mid band of before,
    so they never cross; only bass and low mid meet (250 / 220 Hz). }
  ToneBandHz: array[0..TONE_BANDS - 1, 0..4] of Integer = (
    (80, 120, 150, 200, 250),
    (220, 300, 400, 500, 700),
    (800, 1000, 1500, 2000, 2500),
    (3000, 4000, 5000, 6000, 8000),
    (4000, 6000, 8000, 10000, 12000));
  { the row of the default frequency of each band (VAL_DEF_...HZ) }
  ToneBandDefRow: array[0..TONE_BANDS - 1] of Integer = (2, 2, 1, 1, 1);

type
  { TAuToneSlider - vertical slider, value in tenths of a dB }

  TAuToneSlider = class(TAuControl)
  private
    FValue: Integer;
    FDragging: Boolean;
    FOnChange: TNotifyEvent;
    procedure SetValue(V: Integer);
    function TrackTop: Single;
    function TrackBottom: Single;
    function ValueAtY(Y: Integer): Integer;
    function YOf(V: Integer): Single;
  protected
    procedure DoPaint(G: TGfx); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure DblClick; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    function GesturePan: Integer; override;   // a touch drag moves the knob
  public
    constructor Create(AOwner: TComponent); override;
    property Value: Integer read FValue write SetValue;
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

  { TAuToneCurve - what the three bands do together: gain over frequency
    (20 Hz .. 20 kHz, -12 .. +12 dB), computed from the filters the play
    thread runs at the sample rate of the stream (ToneResponseDB). Greyed
    when the tone control is off: the curve of the settings, not in effect. }

  { a point of the curve that is dragged: a band of the tone control or a
    filter of the equalizer. Num is the number drawn in it, Tag what the
    events hand back (the band, the row of the table) }
  TCurveHandle = record
    Hz, Db: Double;
    Num, Tag: Integer;
    Text: string;     // its values, shown beside it while it is pointed at
  end;
  TCurveHandles = array of TCurveHandle;

  { a point dragged to AHz / ADb (from where it was pressed: the point does
    not jump to the pointer; Shift keeps the frequency) }
  TCurveDragEvent = procedure(Sender: TObject; ATag: Integer; AHz, ADb: Double; AShift: TShiftState) of object;
  { the mouse wheel on a point: ADir +1 narrower, -1 wider }
  TCurveWheelEvent = procedure(Sender: TObject; ATag, ADir: Integer; AShift: TShiftState) of object;
  TCurvePointEvent = procedure(Sender: TObject; ATag: Integer) of object;

  TAuToneCurve = class(TAuControl)
  private
    FCurve: TToneCurve;
    FLive: Boolean;
    { the equalizer's curve in place of the tone control's (SetEq) }
    FEqMode: Boolean;
    FEq: TEqProfile;
    { the points that are dragged (none while the curve is greyed) }
    FHandles: TCurveHandles;
    FHot: Integer;               // the point under the pointer, -1: none
    FDrag: Integer;              // the point being dragged, -1: none
    FDragTag: Integer;
    FStartX, FStartY: Integer;
    FStartHz, FStartDb: Double;
    FOnPointDrag: TCurveDragEvent;
    FOnPointWheel: TCurveWheelEvent;
    FOnPointReset: TCurvePointEvent;
    FOnPointDone: TCurvePointEvent;
    function ResponseDB(Hz: Double; ARight: Boolean): Double;
    function PlotLeft: Single;
    function PlotRight: Single;
    function PlotTop: Single;
    function PlotBottom: Single;
    function XOfHz(Hz: Double): Single;
    function YOfDb(Db: Double): Single;
    procedure SetHot(AIndex: Integer);
    procedure EndDrag;
    procedure DrawHandles(G: TGfx);
    procedure PaintCurve(G: TGfx);
  protected
    procedure DoPaint(G: TGfx); override;
    procedure MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseMove(Shift: TShiftState; X, Y: Integer); override;
    procedure MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer); override;
    procedure MouseLeave; override;
    procedure DblClick; override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    function GesturePan: Integer; override;   // a finger drags a point
  public
    constructor Create(AOwner: TComponent); override;
    { the points to drag; the one being dragged is known by its Tag }
    procedure SetHandles(const AHandles: TCurveHandles);
    { the point at X, Y (a finger reaches further than the mouse), -1: none }
    function HandleAt(X, Y: Integer; AReach: Integer = 0): Integer;
    { where a point is drawn }
    function HandleX(AIndex: Integer): Single;
    function HandleY(AIndex: Integer): Single;
    property Handles: TCurveHandles read FHandles;
    property DragIndex: Integer read FDrag;
    property OnPointDrag: TCurveDragEvent read FOnPointDrag write FOnPointDrag;
    property OnPointWheel: TCurveWheelEvent read FOnPointWheel write FOnPointWheel;
    property OnPointReset: TCurvePointEvent read FOnPointReset write FOnPointReset;
    property OnPointDone: TCurvePointEvent read FOnPointDone write FOnPointDone;
    procedure SetCurve(const C: TToneState; ALive: Boolean);
    { the curve of an equalizer profile (the filters, without the preamp;
      left and right each with its own line when they differ) }
    procedure SetEq(const AProfile: TEqProfile; ALive: Boolean);
    procedure SetRate(ARate: Integer);
    property Curve: TToneCurve read FCurve;
    property EqMode: Boolean read FEqMode;
  end;

  { TEqField - a number of the equalizer: typed, or stepped with the arrow
    keys and the mouse wheel - a frequency by a twelfth of an octave (Ctrl:
    a 48th), a gain by 0.1 dB (Ctrl: 1 dB), a Q by 0.05 (Ctrl: 0.01).
    OnValue comes with every change that leaves a number in range in the
    field (ValueD); leaving the field shows the value in its own form. }

  TEqField = class(TAuEdit)
  private
    FKind: Integer;
    FValueD, FMinD, FMaxD: Double;
    FSetting: Boolean;
    FOnValue: TNotifyEvent;
    procedure FieldTextChanged(Sender: TObject);
    procedure StepBy(ADir: Integer; AFine: Boolean);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    function DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean; override;
    procedure DoExit; override;
  public
    constructor CreateKind(AOwner: TComponent; AKind: Integer; AMin, AMax: Double);
    procedure SetValueD(V: Double);
    property ValueD: Double read FValueD;
    property OnValue: TNotifyEvent read FOnValue write FOnValue;
  end;

  { one row of the equalizer's table }
  TEqRow = record
    Num: TAuLabel;               // the number of its point on the curve
    On: TAuCheckBox;
    Kind: TAuCombo;
    Hz, Gain, Q: TEqField;
    Del: TAuIconButton;
  end;

  TEqRenameEvent = procedure(Sender: TObject; const AOld, ANew: string) of object;
  PEqSide = ^TEqSide;

  { TAuToneForm }

  TAuToneForm = class(TAuForm)
  private
    FMode: TAuSegmented;         // Off, Tone control, Equalizer
    FDeviceNote: TAuLabel;       // the device the choice is for
    FSoundMode: Integer;         // SOUND_*
    FView: Integer;              // SOUND_TONE or SOUND_EQ: what is shown (Off greys the last)
    FOnSoundChange: TNotifyEvent;
    FOnProfileRenamed: TEqRenameEvent;
    FBandNames: array[0..TONE_BANDS - 1] of TAuLabel;
    { the equalizer's view }
    FStore: TEqStore;            // not owned; nil: only the profile set from outside
    FEqName: string;             // '' = no profile
    FEq: TEqProfile;
    FEditRight: Boolean;         // with Split: the table shows the right channel
    FProfileBtn: TAuDropButton;
    FProfileMenu: TAuMenu;
    FProfileNames: TStringList;  // the names the menu lists
    FFeedLabel: TAuLabel;
    FFeed: TAuCombo;             // the profile's crossfeed: Off, Light, Medium, Strong
    FPreampLabel: TAuLabel;
    FPreamp: TEqField;
    FHeads: array[0..4] of TAuLabel;
    FTable: TAuScrollBox;
    FRows: array[0..EQ_MAX_FILTERS - 1] of TEqRow;
    FEmptyNote: TAuLabel;
    FAddBtn: TAuButton;
    FCountLabel: TAuLabel;
    FSide: TAuSegmented;         // Left / Right, with Split
    FSplit: TAuSwitch;
    FCurve: TAuToneCurve;
    FSliders: array[0..TONE_BANDS - 1] of TAuToneSlider;
    FFreqs: array[0..TONE_BANDS - 1] of TAuCombo;
    FWidths: array[0..TONE_BANDS - 1] of TAuDropButton;   // the three middle bands; nil for the shelves
    FWidthRow: array[0..TONE_BANDS - 1] of Integer;       // the row of WidthNames each shows
    FWidthMenu: TAuMenu;
    FValues: array[0..TONE_BANDS - 1] of TAuLabel;
    FHeadNote: TAuLabel;         // what the automatic headroom takes off now
    FHeadTenths: Integer;
    FPreset: TAuDropButton;      // the preset in use; its menu chooses, saves, renames, deletes
    FPresetMenu: TAuMenu;
    FPresets: TTonePresets;
    FOnPresetsChange: TNotifyEvent;
    FUpdating: Boolean;
    FDsd: Boolean;               // DSD goes out as DSD: nothing here applies
    FCurveDrag: Boolean;         // a point of the equalizer is dragged: saved when it is let go
    FOnChange: TNotifyEvent;
    procedure ModeChanged(Sender: TObject);
    procedure SoundChanged;
    procedure ShowView;
    function EditSide: PEqSide;
    procedure RefreshRows;
    procedure PlaceBottomLine;
    procedure BuildEqView;
    procedure EqEdited;
    procedure SaveProfile;
    function LoadProfile(const AName: string): Boolean;
    procedure RowOnChange(Sender: TObject);
    procedure RowKindChange(Sender: TObject);
    procedure RowValue(Sender: TObject);
    procedure RowDelete(Sender: TObject);
    procedure AddFilterClick(Sender: TObject);
    procedure PreampValue(Sender: TObject);
    procedure FeedChange(Sender: TObject);
    procedure SplitChange(Sender: TObject);
    procedure SideChange(Sender: TObject);
    procedure ProfileClick(Sender: TObject);
    procedure ProfilePick(Sender: TObject);
    procedure ProfileImport(Sender: TObject);
    procedure ProfileImportChannel(Sender: TObject);
    function ChannelImportCaption(ARight: Boolean): string;
    procedure ProfileExport(Sender: TObject);
    procedure ProfileFiles(const AFiles: array of string);
    procedure FormDrop(Sender: TObject; const FileNames: array of string);
    procedure UseProfile(const AName: string);
    procedure Changed(Sender: TObject);
    procedure FreqChanged(Sender: TObject);
    procedure SetFlat;
    procedure SetWidthRow(B, ARow: Integer);
    procedure WidthClick(Sender: TObject);
    procedure WidthPick(Sender: TObject);
    procedure PresetClick(Sender: TObject);
    procedure PresetPick(Sender: TObject);
    procedure PresetSave(Sender: TObject);
    procedure PresetRename(Sender: TObject);
    procedure PresetDelete(Sender: TObject);
    procedure PresetsChanged;
    function AskPresetName(const ATitle: string; var AName: string; ARenamed: Integer): Boolean;
    procedure UpdateLabels;
    procedure RefreshHandles;
    procedure CurvePointDrag(Sender: TObject; ATag: Integer; AHz, ADb: Double; AShift: TShiftState);
    procedure CurvePointWheel(Sender: TObject; ATag, ADir: Integer; AShift: TShiftState);
    procedure CurvePointReset(Sender: TObject; ATag: Integer);
    procedure CurvePointDone(Sender: TObject; ATag: Integer);
  protected
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    { what the profile menu does (protected: the tests call them) }
    procedure ProfileNew(Sender: TObject);
    procedure ProfileDuplicate(Sender: TObject);
    procedure ProfileRename(Sender: TObject);
    procedure ProfileRestore(Sender: TObject);
    procedure ProfileDelete(Sender: TObject);
    { the filters of a file in place of those of the left or the right channel
      (only with left and right apart); the table then shows that channel }
    procedure ImportChannelFile(const AFile: string; ARight: Boolean);
    { the profile menu as it is shown now }
    function FillProfileMenu: TAuMenu;
  public
    constructor CreateTone(AOwner: TComponent);
    destructor Destroy; override;
    procedure SetValues(const C: TToneState);
    { the saved presets (a copy each way); OnPresetsChange after the list was
      changed in the window }
    procedure SetPresets(const L: TTonePresets);
    function Presets: TTonePresets;
    { what the preset button shows for the bands as they are: the name of the
      preset they match, "Flat" with all bands at 0 dB, else "Custom" }
    function PresetText: string;
    function Values: TToneState;
    { a DSD stream sent as DSD (DoP / native): the tone control cannot apply.
      The title says so, the switch, the sliders
      and the frequencies are disabled; the settings stay as they are for PCM }
    procedure SetDsdNote(Dsd: Boolean);
    { the sample rate the stream goes out at: the curve is drawn for it }
    procedure SetCurveRate(ARate: Integer);
    { what the automatic headroom takes off at the moment, in dB (0 or
      negative): shown under the curve, nothing at 0 }
    procedure SetHeadroom(ADb: Double);
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
    property OnPresetsChange: TNotifyEvent read FOnPresetsChange write FOnPresetsChange;
    { what plays (SOUND_*) and the equalizer's profile, by its name in the
      store ('' or one that cannot be read: none) }
    procedure SetSound(AMode: Integer; const AProfileName: string);
    { a profile from outside the store (the pictures of the window) }
    procedure SetSoundProfile(AMode: Integer; const AName: string; const AProfile: TEqProfile);
    { the device the choice is for, named in the top line }
    procedure SetDeviceName(const AName: string);
    function SoundMode: Integer;
    property ProfileName: string read FEqName;
    property Profile: TEqProfile read FEq;
    property Store: TEqStore read FStore write FStore;
    { the mode, the profile or the profile's filters changed in the window }
    property OnSoundChange: TNotifyEvent read FOnSoundChange write FOnSoundChange;
    { a profile was renamed, or deleted (ANew = '') }
    property OnProfileRenamed: TEqRenameEvent read FOnProfileRenamed write FOnProfileRenamed;
  end;

function DbText(Tenths: Integer): string;
function FreqText(Hz: Integer): string;

type
  TToneFormTell = procedure(const AText: string);
  TToneFormAsk = function(const AText: string): Boolean;
  TToneFormInput = function(var AValue: string): Boolean;

var
  { tests: the window's messages, questions and the name it asks for go
    here instead of a window (nil: the windows) }
  ToneFormTell: TToneFormTell = nil;
  ToneFormAsk: TToneFormAsk = nil;
  ToneFormInput: TToneFormInput = nil;

implementation

uses
  AuLog, AuEqText;

function FreqText(Hz: Integer): string;
begin
  if Hz >= 1000 then
  begin
    if Hz mod 1000 = 0 then Result := IntToStr(Hz div 1000) + ' kHz'
    else Result := FormatFloat('0.#', Hz / 1000) + ' kHz';
  end
  else Result := IntToStr(Hz) + ' Hz';
end;

function DbText(Tenths: Integer): string;
begin
  if Tenths > 0 then Result := '+' else Result := '';
  Result := Result + FormatFloat('0.0', Tenths / 10) + ' dB';
end;

{ ---- TAuToneSlider ---- }

constructor TAuToneSlider.Create(AOwner: TComponent);
begin
  inherited Create(AOwner);
  TabStop := True;
  FWantKeys := True;
  Cursor := crHandPoint;
end;

procedure TAuToneSlider.SetValue(V: Integer);
begin
  V := EnsureRange(V, -ToneMaxDb, ToneMaxDb);
  if V = FValue then Exit;
  FValue := V;
  Invalidate;
  if Assigned(FOnChange) then FOnChange(Self);
end;

function TAuToneSlider.TrackTop: Single;
begin
  Result := S(14);
end;

function TAuToneSlider.TrackBottom: Single;
begin
  Result := Height - S(14);
end;

function TAuToneSlider.YOf(V: Integer): Single;
begin
  Result := TrackTop + (ToneMaxDb - V) / (2 * ToneMaxDb) * (TrackBottom - TrackTop);
end;

function TAuToneSlider.ValueAtY(Y: Integer): Integer;
begin
  Result := Round(ToneMaxDb - (Y - TrackTop) / Max(1, TrackBottom - TrackTop) * 2 * ToneMaxDb);
end;

{ Steps land on the 0.5 dB grid (Value + Step, then rounded to it), so the
  keys and the wheel always reach 0 dB; Ctrl keeps the 0.1 dB steps }
function OnGrid(Tenths: Integer): Integer;
begin
  Result := Round(Tenths / 5) * 5;
end;

{ a value from the mouse: on the 0.5 dB grid (Ctrl: 0.1 dB), and 0 dB a
  little wider than the others (within 0.4 dB), so a drag finds it easily }
function MouseValue(Raw: Integer; Shift: TShiftState): Integer;
begin
  if ssCtrl in Shift then Exit(Raw);
  if Abs(Raw) < 4 then Result := 0 else Result := OnGrid(Raw);
end;

procedure TAuToneSlider.DoPaint(G: TGfx);
var
  CX, Y0, YV, T, B: Single;
  Fill, Track, Thumb: TARGB;
  I: Integer;
begin
  G.FillRect(0, 0, Width, Height, EffBack);
  CX := Width / 2;
  T := TrackTop;
  B := TrackBottom;
  Y0 := YOf(0);
  YV := YOf(FValue);
  if Enabled then
  begin
    Track := Blend(EffBack, clText, 0.16);
    Fill := clAccent;
    Thumb := clAccent;
  end
  else
  begin
    Track := Blend(EffBack, clText, 0.08);
    Fill := Blend(EffBack, clText, 0.25);
    Thumb := Blend(EffBack, clText, 0.3);
  end;
  { scale: a tick every 2 dB, longer at 0 dB }
  for I := -5 to 5 do
    if I = 0 then G.FillRect(CX - S(16), YOf(0) - SF(0.5), S(32), SF(1), Blend(EffBack, clText, 0.45))
    else G.FillRect(CX - S(10), YOf(I * 20) - SF(0.5), S(6), SF(1), Blend(EffBack, clText, 0.22));
  G.FillRound(CX - S(3), T, S(6), B - T, S(3), Track);
  if YV < Y0 then G.FillRound(CX - S(3), YV, S(6), Y0 - YV, S(3), Fill)
  else if YV > Y0 then G.FillRound(CX - S(3), Y0, S(6), YV - Y0, S(3), Fill);
  G.FillCircle(CX, YV, S(10), Thumb);
  G.FillCircle(CX, YV, S(4), clOnAccent);
  if ShowFocus then G.StrokeRound(CX - S(16), YV - S(16), S(32), S(32), S(16), SF(1.6), clAccent);
end;

procedure TAuToneSlider.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or not Enabled then Exit;
  if CanFocus then SetFocus;
  FDragging := True;
  Value := MouseValue(ValueAtY(Y), Shift);
end;

procedure TAuToneSlider.MouseMove(Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseMove(Shift, X, Y);
  if FDragging then Value := MouseValue(ValueAtY(Y), Shift);
end;

procedure TAuToneSlider.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  FDragging := False;
end;

procedure TAuToneSlider.DblClick;
begin
  inherited DblClick;
  FDragging := False;
  if Enabled then Value := 0;
end;

procedure TAuToneSlider.KeyDown(var Key: Word; Shift: TShiftState);
var
  Step: Integer;
begin
  inherited KeyDown(Key, Shift);
  if not Enabled then Exit;
  if ssCtrl in Shift then Step := 1 else Step := 5;
  case Key of
    VK_UP, VK_RIGHT: if Step = 1 then Value := FValue + 1 else Value := OnGrid(FValue + Step);
    VK_DOWN, VK_LEFT: if Step = 1 then Value := FValue - 1 else Value := OnGrid(FValue - Step);
    VK_PRIOR: Value := OnGrid(FValue + 20);
    VK_NEXT: Value := OnGrid(FValue - 20);
    VK_HOME, Ord('0'), VK_NUMPAD0: Value := 0;
  else
    Exit;
  end;
  Key := 0;
end;

function TAuToneSlider.GesturePan: Integer;
begin
  Result := GESTURE_PAN_NONE;
end;

function TAuToneSlider.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := True;
  if not Enabled then Exit;
  if ssCtrl in Shift then
  begin
    if WheelDelta > 0 then Value := FValue + 1 else Value := FValue - 1;
  end
  else if WheelDelta > 0 then Value := OnGrid(FValue + 5)
  else Value := OnGrid(FValue - 5);
end;

{ ---- TAuToneCurve ---- }

const
  CurveLoHz = 20.0;
  CurveHiHz = 20000.0;
  CurveMaxDb = 12.0;
  CurveDefaultRate = 44100;

constructor TAuToneCurve.Create(AOwner: TComponent);
var
  B: Integer;
begin
  inherited Create(AOwner);
  FHot := -1;
  FDrag := -1;
  FCurve.Rate := CurveDefaultRate;
  for B := 0 to TONE_BANDS - 1 do
    FCurve.Hz[B] := ToneBandHz[B, ToneBandDefRow[B]];
end;

procedure TAuToneCurve.SetCurve(const C: TToneState; ALive: Boolean);
var
  N: TToneCurve;
  B: Integer;
  Same: Boolean;
begin
  N := FCurve;
  N.Hz := ToneFreqsOf(C);
  N.Tenths := ToneGainsOf(C);
  N.Width := ToneWidthsOf(C);
  Same := ALive = FLive;
  for B := 0 to TONE_BANDS - 1 do
    Same := Same and (N.Hz[B] = FCurve.Hz[B]) and (N.Tenths[B] = FCurve.Tenths[B]) and (N.Width[B] = FCurve.Width[B]);
  if Same and not FEqMode then Exit;
  FCurve := N;
  FLive := ALive;
  FEqMode := False;
  Invalidate;
end;

procedure TAuToneCurve.SetEq(const AProfile: TEqProfile; ALive: Boolean);
begin
  if FEqMode and (ALive = FLive) and EqSameProfile(AProfile, FEq) then Exit;
  FEq := AProfile;
  FLive := ALive;
  FEqMode := True;
  Invalidate;
end;

{ what the filters do to a tone of Hz at the stream's rate, in dB }
function TAuToneCurve.ResponseDB(Hz: Double; ARight: Boolean): Double;
begin
  if FEqMode then Result := EqResponseDB(FEq, ARight, FCurve.Rate, Hz, False)
  else Result := ToneResponseDB(FCurve, Hz);
end;

procedure TAuToneCurve.SetRate(ARate: Integer);
begin
  if ARate <= 0 then ARate := CurveDefaultRate;
  if ARate = FCurve.Rate then Exit;
  FCurve.Rate := ARate;
  Invalidate;
end;

function TAuToneCurve.PlotLeft: Single;
begin
  Result := S(34);
end;

function TAuToneCurve.PlotRight: Single;
begin
  Result := Width - S(10);
end;

function TAuToneCurve.PlotTop: Single;
begin
  Result := S(8);
end;

function TAuToneCurve.PlotBottom: Single;
begin
  Result := Height - S(20);
end;

function TAuToneCurve.XOfHz(Hz: Double): Single;
begin
  Result := PlotLeft + Ln(Hz / CurveLoHz) / Ln(CurveHiHz / CurveLoHz) * (PlotRight - PlotLeft);
end;

function TAuToneCurve.YOfDb(Db: Double): Single;
begin
  Db := EnsureRange(Db, -CurveMaxDb, CurveMaxDb);
  Result := PlotTop + (CurveMaxDb - Db) / (2 * CurveMaxDb) * (PlotBottom - PlotTop);
end;

procedure TAuToneCurve.DoPaint(G: TGfx);
begin
  PaintCurve(G);
  DrawHandles(G);
end;

procedure TAuToneCurve.PaintCurve(G: TGfx);
const
  GridHz: array[0..2] of Integer = (100, 1000, 10000);
  GridHzText: array[0..2] of string = ('100 Hz', '1 kHz', '10 kHz');
  GridDb: array[0..2] of Integer = (10, 0, -10);
  GridDbText: array[0..2] of string = ('+10', '0 dB', '-10');
var
  Line, Fill: array of TGfxPoint;
  I, N, B: Integer;
  L, R, T, Bt, X, Y0: Single;
  Hz: Double;
  Ink, Ink2, Faint, Mark: TARGB;
  F: TGfxFont;
  Both: Boolean;
  Side: TEqSide;
begin
  G.FillRect(0, 0, Width, Height, EffBack);
  G.FillRound(0, 0, Width, Height, S(8), Blend(EffBack, clText, 0.045));
  L := PlotLeft;
  R := PlotRight;
  T := PlotTop;
  Bt := PlotBottom;
  Y0 := YOfDb(0);
  F := UIFont(10);
  Faint := Blend(EffBack, clText, 0.10);
  Mark := Blend(EffBack, clText, 0.50);
  if FLive then Ink := clAccent else Ink := Blend(EffBack, clText, 0.30);

  { the grid: a line per decade and at +10 / 0 / -10 dB, with their names }
  for I := 0 to 2 do
  begin
    X := XOfHz(GridHz[I]);
    G.FillRect(X - SF(0.5), T, SF(1), Bt - T, Faint);
    G.Text(GridHzText[I], X - S(30), Bt + S(2), S(60), S(16), F, Mark, 1, 1);
  end;
  for I := 0 to 2 do
  begin
    if GridDb[I] = 0 then G.FillRect(L, Y0 - SF(0.5), R - L, SF(1), Blend(EffBack, clText, 0.28))
    else G.FillRect(L, YOfDb(GridDb[I]) - SF(0.5), R - L, SF(1), Faint);
    G.Text(GridDbText[I], 0, YOfDb(GridDb[I]) - S(8), L - S(5), S(16), F, Mark, 2, 1);
  end;

  { the curve: a point every two pixels, and the area between it and 0 dB }
  N := Max(2, Round((R - L) / SF(2)) + 1);
  Line := nil;
  SetLength(Line, N);
  Fill := nil;
  SetLength(Fill, N + 2);
  for I := 0 to N - 1 do
  begin
    Hz := CurveLoHz * Power(CurveHiHz / CurveLoHz, I / (N - 1));
    Line[I] := GPt(L + (R - L) * I / (N - 1), YOfDb(ResponseDB(Hz, False)));
    Fill[I] := Line[I];
  end;
  Fill[N] := GPt(R, Y0);
  Fill[N + 1] := GPt(L, Y0);
  Both := FEqMode and FEq.Split and not EqSameSide(FEq.Left, FEq.Right);
  if not Both then G.FillPoly(Fill, WithAlpha(Ink, IfThen(FLive, 46, 26)));
  G.StrokePoly(Line, SF(1.8), Ink, False);

  if not FEqMode then
  begin
    { where each band that is set sits (the points to drag take their place) }
    if FHandles = nil then
      for B := 0 to TONE_BANDS - 1 do
        if FCurve.Tenths[B] <> 0 then
          G.FillCircle(XOfHz(FCurve.Hz[B]), YOfDb(ToneResponseDB(FCurve, FCurve.Hz[B])), SF(3.2), Ink);
    Exit;
  end;

  { the equalizer: where each filter that works sits; with two channels that
    differ, the right one is a second, thinner line, and each line ends in
    its letter (not the colour alone tells them apart) }
  Side := FEq.Left;
  if FHandles = nil then
  for B := 0 to Side.Count - 1 do
    if EqFilterWorks(Side.Filters[B], FCurve.Rate) and (Side.Filters[B].Hz >= CurveLoHz) and
       (Side.Filters[B].Hz <= CurveHiHz) then
      G.FillCircle(XOfHz(Side.Filters[B].Hz), YOfDb(ResponseDB(Side.Filters[B].Hz, False)), SF(3.2), Ink);
  if not Both then Exit;
  Ink2 := Blend(Ink, clText, 0.45);
  for I := 0 to N - 1 do
  begin
    Hz := CurveLoHz * Power(CurveHiHz / CurveLoHz, I / (N - 1));
    Line[I] := GPt(L + (R - L) * I / (N - 1), YOfDb(ResponseDB(Hz, True)));
  end;
  G.StrokePoly(Line, SF(1.2), Ink2, False);
  G.Text('L', R - S(12), YOfDb(ResponseDB(CurveHiHz, False)) - S(20), S(12), S(14), F, Ink, 1, 1);
  G.Text('R', R - S(12), YOfDb(ResponseDB(CurveHiHz, True)) + S(2), S(12), S(14), F, Ink2, 1, 1);
end;

{ ---- the points of the curve ---- }

const
  HANDLE_R = 8.0;            // a point's radius
  HANDLE_TOUCH_REACH = 10;   // how much further a finger reaches

procedure TAuToneCurve.SetHandles(const AHandles: TCurveHandles);
var
  I: Integer;
begin
  FHandles := Copy(AHandles);
  { the point being dragged is the one with the same tag (its place in the
    list may change, as when a filter is switched off) }
  if FDrag >= 0 then
  begin
    FDrag := -1;
    for I := 0 to High(FHandles) do
      if FHandles[I].Tag = FDragTag then FDrag := I;
  end;
  if FHot > High(FHandles) then FHot := -1;
  Invalidate;
end;

function TAuToneCurve.HandleX(AIndex: Integer): Single;
begin
  Result := EnsureRange(XOfHz(Max(1.0, FHandles[AIndex].Hz)), PlotLeft, PlotRight);
end;

function TAuToneCurve.HandleY(AIndex: Integer): Single;
begin
  Result := YOfDb(FHandles[AIndex].Db);
end;

{ the nearest point within reach; the last drawn wins a tie (it lies on top) }
function TAuToneCurve.HandleAt(X, Y: Integer; AReach: Integer): Integer;
var
  I: Integer;
  D, Best, Reach: Single;
begin
  Result := -1;
  Reach := SF(HANDLE_R) + S(2) + S(AReach);
  Best := Reach * Reach;
  for I := 0 to High(FHandles) do
  begin
    D := Sqr(X - HandleX(I)) + Sqr(Y - HandleY(I));
    if D <= Best then
    begin
      Best := D;
      Result := I;
    end;
  end;
end;

procedure TAuToneCurve.SetHot(AIndex: Integer);
begin
  if AIndex = FHot then Exit;
  FHot := AIndex;
  if FHot >= 0 then Cursor := crHandPoint else Cursor := crDefault;
  Invalidate;
end;

procedure TAuToneCurve.EndDrag;
var
  T: Integer;
begin
  if FDrag < 0 then Exit;
  FDrag := -1;
  T := FDragTag;
  Invalidate;
  if Assigned(FOnPointDone) then FOnPointDone(Self, T);
end;

procedure TAuToneCurve.MouseDown(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
var
  I: Integer;
begin
  inherited MouseDown(Button, Shift, X, Y);
  if (Button <> mbLeft) or not Enabled then Exit;
  EndDrag;
  if MouseFromTouch then I := HandleAt(X, Y, HANDLE_TOUCH_REACH) else I := HandleAt(X, Y);
  if I < 0 then Exit;
  FDrag := I;
  FDragTag := FHandles[I].Tag;
  FStartX := X;
  FStartY := Y;
  FStartHz := FHandles[I].Hz;
  FStartDb := FHandles[I].Db;
  SetHot(I);
  Invalidate;
end;

{ the point moves as far as the pointer moved: across, by the curve's
  frequency scale; up and down, by its decibel scale }
procedure TAuToneCurve.MouseMove(Shift: TShiftState; X, Y: Integer);
var
  Hz, Db, W, H: Double;
begin
  inherited MouseMove(Shift, X, Y);
  if FDrag < 0 then
  begin
    if MouseFromTouch then SetHot(HandleAt(X, Y, HANDLE_TOUCH_REACH)) else SetHot(HandleAt(X, Y));
    Exit;
  end;
  if (X = FStartX) and (Y = FStartY) then Exit;
  W := Max(1.0, PlotRight - PlotLeft);
  H := Max(1.0, PlotBottom - PlotTop);
  if ssShift in Shift then Hz := FStartHz
  else Hz := FStartHz * Exp((X - FStartX) / W * Ln(CurveHiHz / CurveLoHz));
  Db := FStartDb - (Y - FStartY) / H * 2 * CurveMaxDb;
  if Assigned(FOnPointDrag) then FOnPointDrag(Self, FDragTag, Hz, Db, Shift);
end;

procedure TAuToneCurve.MouseUp(Button: TMouseButton; Shift: TShiftState; X, Y: Integer);
begin
  inherited MouseUp(Button, Shift, X, Y);
  EndDrag;
end;

procedure TAuToneCurve.MouseLeave;
begin
  inherited MouseLeave;
  if FDrag < 0 then SetHot(-1);
end;

procedure TAuToneCurve.DblClick;
var
  T: Integer;
begin
  inherited DblClick;
  if FHot < 0 then Exit;
  T := FHandles[FHot].Tag;
  EndDrag;
  if Assigned(FOnPointReset) then FOnPointReset(Self, T);
end;

function TAuToneCurve.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
var
  I: Integer;
begin
  Result := False;
  if not Enabled then Exit;
  I := HandleAt(MousePos.X, MousePos.Y);
  if (I < 0) or not Assigned(FOnPointWheel) then Exit;
  FOnPointWheel(Self, FHandles[I].Tag, Sign(WheelDelta), Shift);
  Result := True;
end;

function TAuToneCurve.GesturePan: Integer;
begin
  Result := GESTURE_PAN_NONE;
end;

{ every point as a numbered disc; the one pointed at or dragged larger, with
  its values in a box beside it }
procedure TAuToneCurve.DrawHandles(G: TGfx);
var
  I, Shown: Integer;
  X, Y, R, BW, BH, BX, BY: Single;
  F, FB: TGfxFont;
begin
  if FHandles = nil then Exit;
  F := UIFont(10);
  FB := UIFont(9, True);
  Shown := FDrag;
  if Shown < 0 then Shown := FHot;
  for I := 0 to High(FHandles) do
  begin
    X := HandleX(I);
    Y := HandleY(I);
    if I = Shown then R := SF(HANDLE_R + 1.5) else R := SF(HANDLE_R);
    G.FillCircle(X, Y, R + SF(1.5), EffBack);
    G.FillCircle(X, Y, R, clAccent);
    G.Text(IntToStr(FHandles[I].Num), X - R, Y - R, 2 * R, 2 * R, FB, clOnAccent, 1, 1);
  end;
  if (Shown < 0) or (Shown > High(FHandles)) or (FHandles[Shown].Text = '') then Exit;
  X := HandleX(Shown);
  Y := HandleY(Shown);
  BW := TextWidth(FHandles[Shown].Text, F) + S(16);
  BH := S(22);
  { beside the point, inside the plot: right of it, else left; above it,
    else below }
  BX := X + SF(HANDLE_R) + S(8);
  if BX + BW > PlotRight then BX := X - SF(HANDLE_R) - S(8) - BW;
  BX := Max(BX, S(2));
  BY := Y - SF(HANDLE_R) - BH - S(2);
  if BY < S(2) then BY := Y + SF(HANDLE_R) + S(4);
  if BY + BH > Height - S(2) then BY := Height - S(2) - BH;
  G.FillRound(BX, BY, BW, BH, S(5), Blend(EffBack, clText, 0.85));
  G.Text(FHandles[Shown].Text, BX, BY, BW, BH, F, EffBack, 1, 1);
end;

{ ---- TEqField ---- }

const
  EQF_HZ = 0;
  EQF_DB = 1;
  EQF_Q  = 2;
  EQ_NUM_FMT: TFormatSettings = (
    CurrencyFormat: 0; NegCurrFormat: 0; ThousandSeparator: #0; DecimalSeparator: '.';
    CurrencyDecimals: 2; DateSeparator: '-'; TimeSeparator: ':'; ListSeparator: ',';
    CurrencyString: ''; ShortDateFormat: ''; LongDateFormat: ''; TimeAMString: ''; TimePMString: '';
    ShortTimeFormat: ''; LongTimeFormat: '';
    ShortMonthNames: ('', '', '', '', '', '', '', '', '', '', '', '');
    LongMonthNames: ('', '', '', '', '', '', '', '', '', '', '', '');
    ShortDayNames: ('', '', '', '', '', '', '');
    LongDayNames: ('', '', '', '', '', '', '');
    TwoDigitYearCenturyWindow: 50);

{ a value as the field shows it }
function EqValueText(AKind: Integer; V: Double): string;
begin
  case AKind of
    EQF_HZ:
      if V >= 1000.0 then Result := FormatFloat('0.##', V / 1000.0, EQ_NUM_FMT) + ' kHz'
      else Result := FormatFloat('0.#', V, EQ_NUM_FMT) + ' Hz';
    EQF_DB: Result := FormatFloat('+0.0;-0.0;0.0', V, EQ_NUM_FMT) + ' dB';
  else
    Result := FormatFloat('0.00#', V, EQ_NUM_FMT);
  end;
end;

{ What was typed, as a number: "1450", "1.45 kHz", "1,45k", "-2,5 dB" ...
  False when it is none. }
function EqParseValue(AKind: Integer; const AText: string; out V: Double): Boolean;
var
  S: string;
  K: Double;
begin
  V := 0.0;
  S := LowerCase(StringReplace(Trim(AText), ',', '.', [rfReplaceAll]));
  S := StringReplace(S, ' ', '', [rfReplaceAll]);
  K := 1.0;
  if AKind = EQF_HZ then
  begin
    if Copy(S, Length(S) - 1, 2) = 'hz' then SetLength(S, Length(S) - 2);
    if Copy(S, Length(S), 1) = 'k' then
    begin
      SetLength(S, Length(S) - 1);
      K := 1000.0;
    end;
  end
  else if (AKind = EQF_DB) and (Copy(S, Length(S) - 1, 2) = 'db') then SetLength(S, Length(S) - 2);
  if (S = '') or (Length(S) > 20) then Exit(False);
  Result := TryStrToFloat(S, V, EQ_NUM_FMT) and not (IsNan(V) or IsInfinite(V));
  if Result then V := V * K;
end;

constructor TEqField.CreateKind(AOwner: TComponent; AKind: Integer; AMin, AMax: Double);
begin
  inherited Create(AOwner);
  FKind := AKind;
  FMinD := AMin;
  FMaxD := AMax;
  FValueD := AMin;
  AllowedChars := '0123456789.,-+ kKhHzZdDbB';
  inherited OnChange := @FieldTextChanged;
end;

procedure TEqField.SetValueD(V: Double);
begin
  V := EnsureRange(V, FMinD, FMaxD);
  FValueD := V;
  FSetting := True;
  try
    Text := EqValueText(FKind, V);
  finally
    FSetting := False;
  end;
end;

procedure TEqField.FieldTextChanged(Sender: TObject);
var
  V: Double;
begin
  if FSetting then Exit;
  if not EqParseValue(FKind, Text, V) then Exit;
  if (V < FMinD) or (V > FMaxD) then Exit;
  FValueD := V;
  if Assigned(FOnValue) then FOnValue(Self);
end;

procedure TEqField.StepBy(ADir: Integer; AFine: Boolean);
var
  V: Double;
begin
  V := FValueD;
  case FKind of
    EQF_HZ:
      if AFine then V := V * Power(2.0, ADir / 48.0) else V := V * Power(2.0, ADir / 12.0);
    EQF_DB:
      if AFine then V := V + ADir * 1.0 else V := V + ADir * 0.1;
  else
    if AFine then V := V + ADir * 0.01 else V := V + ADir * 0.05;
  end;
  { a gain lands on its tenths, a Q on its hundredths, a frequency on its tenths }
  case FKind of
    EQF_HZ: V := Round(V * 10.0) / 10.0;
    EQF_DB: V := Round(V * 10.0) / 10.0;
  else
    V := Round(V * 100.0) / 100.0;
  end;
  V := EnsureRange(V, FMinD, FMaxD);
  if V = FValueD then Exit;
  SetValueD(V);
  SelectAll;
  if Assigned(FOnValue) then FOnValue(Self);
end;

procedure TEqField.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key in [VK_UP, VK_DOWN]) and (Shift - [ssCtrl] = []) then
  begin
    if Key = VK_UP then StepBy(1, ssCtrl in Shift) else StepBy(-1, ssCtrl in Shift);
    Key := 0;
    Exit;
  end;
  inherited KeyDown(Key, Shift);
end;

function TEqField.DoMouseWheel(Shift: TShiftState; WheelDelta: Integer; MousePos: TPoint): Boolean;
begin
  Result := False;
  if not (Focused and Enabled) then Exit;
  StepBy(Sign(WheelDelta), ssCtrl in Shift);
  Result := True;
end;

procedure TEqField.DoExit;
begin
  inherited DoExit;
  if Enabled then SetValueD(FValueD);
end;

{ ---- TAuToneForm ---- }

const
  BandNames: array[0..TONE_BANDS - 1] of string = ('Bass', 'Low mid', 'Mid', 'High mid', 'Treble');
  ColW = 128;                           // a band's column
  FW = 2 * 16 + TONE_BANDS * ColW;
  FH = 566;
  ModeY = 14;                           // Off / Tone control / Equalizer and the device
  ModeW = 312;
  TopY = 58;                            // the preset (the profile and the preamp)
  CurveY = 104;
  CurveH = 140;
  NoteY = CurveY + CurveH + 6;          // the headroom line
  BandsY = NoteY + 26;                  // the band names; all below follows
  PresetW = 250;                        // the preset button
  { the equalizer's top line: the profile, its crossfeed, its preamp }
  EqProfileW = PresetW;
  FeedLabelX = 20 + EqProfileW + 14;
  FeedLabelW = 74;
  FeedX = FeedLabelX + FeedLabelW + 6;
  FeedW = 108;
  PreampLabelX = FeedX + FeedW + 8;
  FeedNames: array[EQ_XFEED_OFF..EQ_XFEED_STRONG] of string = ('Off', 'Light', 'Medium', 'Strong');
  { the equalizer's table: its heading, the rows (six show, the rest
    scroll), the columns and the line under it }
  EqHeadY = BandsY;
  EqTableY = EqHeadY + 22;
  EqRowH = 34;
  EqRowsShown = 6;
  EqBottomY = EqTableY + EqRowsShown * EqRowH + 12;
  EqNumW = 20;                          // the number in front of a row
  EqColX: array[0..5] of Integer = (28, 58, 226, 364, 476, 576);
  EqColW: array[0..5] of Integer = (24, 162, 132, 106, 94, 30);
  EqHeadText: array[0..4] of string = ('On', 'Type', 'Frequency', 'Gain', 'Q');
  EqKindNames: array[TEqKind] of string = ('Peak', 'Low shelf', 'High shelf', 'Low-pass', 'High-pass', 'Notch');
  ModeNames: array[SOUND_OFF..SOUND_EQ] of string = ('Off', '5-band EQ', 'Parametric EQ');
  { the rows of the width drop-down, and the width each stands for }
  WidthNames: array[0..2] of string = ('Narrow', 'Normal', 'Wide');
  WidthOfRow: array[0..2] of Integer = (TONE_WIDTH_NARROW, TONE_WIDTH_NORMAL, TONE_WIDTH_WIDE);
  WidthDefRow = 1;

function FreqItems(Band: Integer): TStringArray;
var
  I: Integer;
begin
  Result := nil;
  SetLength(Result, 5);
  for I := 0 to 4 do
    Result[I] := FreqText(ToneBandHz[Band, I]);
end;

constructor TAuToneForm.CreateTone(AOwner: TComponent);
var
  B, X: Integer;
  L: TAuLabel;
begin
  CreateAu(AOwner, 'EQ', FW, FH);
  HelpKeyword := 'EQ';
  IsDialog := True;
  { top line: the preset at the left, the switch at the right }
  FPreset := TAuDropButton.Create(Self);
  FPreset.Parent := Body;
  FPreset.SetBounds(S(20), S(TopY), S(PresetW), S(32));
  FPreset.Hint := 'Choose a preset, or save the bands as one.';
  FPreset.ShowHint := True;
  FPreset.OnClick := @PresetClick;
  FPresetMenu := TAuMenu.Create;
  FWidthMenu := TAuMenu.Create;
  { the top line: what plays, and for which device }
  FMode := TAuSegmented.Create(Self);
  FMode.Parent := Body;
  FMode.SetItems(ModeNames);
  FMode.SetBounds(S(20), S(ModeY), S(ModeW), S(32));
  FMode.ItemIndex := SOUND_OFF;
  FMode.Hint := 'Choose what changes the sound: nothing, the 5-band EQ or the parametric EQ.';
  FMode.ShowHint := True;
  FMode.OnChange := @ModeChanged;
  FSoundMode := SOUND_OFF;
  FView := SOUND_TONE;
  FDeviceNote := AddLabel(Self, '', 20 + ModeW + 10, ModeY, FW - 40 - ModeW - 10, True);
  FDeviceNote.Height := S(32);
  FDeviceNote.HAlign := 2;
  FDeviceNote.FontSize := 12;
  FCurve := TAuToneCurve.Create(Self);
  FCurve.Parent := Body;
  FCurve.SetBounds(S(20), S(CurveY), S(FW - 40), S(CurveH));
  FCurve.OnPointDrag := @CurvePointDrag;
  FCurve.OnPointWheel := @CurvePointWheel;
  FCurve.OnPointReset := @CurvePointReset;
  FCurve.OnPointDone := @CurvePointDone;
  FHeadNote := AddLabel(Self, '', 20, NoteY, FW - 40, True);
  FHeadNote.HAlign := 1;
  for B := 0 to TONE_BANDS - 1 do
  begin
    X := 16 + B * ColW;
    L := AddLabel(Self, BandNames[B], X, BandsY, ColW, False);
    L.Bold := True;
    L.HAlign := 1;
    FBandNames[B] := L;
    FFreqs[B] := AddCombo(Self, X + 4, BandsY + 26, ColW - 8, FreqItems(B), ToneBandDefRow[B]);
    FFreqs[B].OnChange := @FreqChanged;
    FWidthRow[B] := WidthDefRow;
    { the width of a middle band: its name alone, as a caption of the
      frequency above it (a shelf has none) }
    if (B > 0) and (B < TONE_BANDS - 1) then
    begin
      FWidths[B] := TAuDropButton.Create(Self);
      FWidths[B].Parent := Body;
      FWidths[B].Flat := True;
      FWidths[B].Dim := True;
      FWidths[B].TextSize := 12;
      FWidths[B].Tag := B;
      FWidths[B].Hint := 'How wide the band works around its frequency.';
      FWidths[B].ShowHint := True;
      FWidths[B].OnClick := @WidthClick;
      SetWidthRow(B, WidthDefRow);
    end;
    FSliders[B] := TAuToneSlider.Create(Self);
    FSliders[B].Parent := Body;
    FSliders[B].SetBounds(S(X + (ColW - 60) div 2), S(BandsY + 92), S(60), S(190));
    FSliders[B].OnChange := @Changed;
    FValues[B] := AddLabel(Self, '0.0 dB', X, BandsY + 286, ColW, False);
    FValues[B].HAlign := 1;
  end;
  BuildEqView;
  FMode.TabOrder := 0;
  FPreset.TabOrder := 1;
  for B := 0 to TONE_BANDS - 1 do
  begin
    FFreqs[B].TabOrder := 2 + 3 * B;
    if FWidths[B] <> nil then FWidths[B].TabOrder := 3 + 3 * B;
    FSliders[B].TabOrder := 4 + 3 * B;
  end;
  FProfileBtn.TabOrder := 20;
  FFeed.TabOrder := 21;
  FPreamp.TabOrder := 22;
  FTable.TabOrder := 23;
  FAddBtn.TabOrder := 24;
  FSide.TabOrder := 25;
  FSplit.TabOrder := 26;
  AllowDropFiles := True;
  OnDropFiles := @FormDrop;
  ActiveControl := FMode;
  ShowView;
end;

{ the equalizer's view: built once, shown in place of the bands }
procedure TAuToneForm.BuildEqView;
var
  I, C: Integer;
  K: TEqKind;
begin
  FProfileNames := TStringList.Create;
  FProfileMenu := TAuMenu.Create;
  FEq := EqFlatProfile;
  FProfileBtn := TAuDropButton.Create(Self);
  FProfileBtn.Parent := Body;
  FProfileBtn.SetBounds(S(20), S(TopY), S(EqProfileW), S(32));
  FProfileBtn.Hint := 'Choose a profile, or import, export, rename or delete one.';
  FProfileBtn.ShowHint := True;
  FProfileBtn.OnClick := @ProfileClick;
  FPreamp := TEqField.CreateKind(Self, EQF_DB, EQ_MIN_PREAMP_DB, EQ_MAX_PREAMP_DB);
  FPreamp.Parent := Body;
  FPreamp.SetBounds(S(FW - 20 - 96), S(TopY), S(96), S(32));
  FPreamp.Hint := 'The level before the filters, to make room for a boost.';
  FPreamp.ShowHint := True;
  FPreamp.OnValue := @PreampValue;
  FFeedLabel := AddLabel(Self, 'Crossfeed', FeedLabelX, TopY, FeedLabelW, True);
  FFeedLabel.Height := S(32);
  FFeedLabel.HAlign := 2;
  FFeed := TAuCombo.Create(Self);
  FFeed.Parent := Body;
  for I := EQ_XFEED_OFF to EQ_XFEED_STRONG do FFeed.Items.Add(FeedNames[I]);
  FFeed.ItemIndex := EQ_XFEED_OFF;
  FFeed.SetBounds(S(FeedX), S(TopY), S(FeedW), S(32));
  FFeed.Hint := 'Crossfeed for headphones: a little of each channel goes to the other, as from speakers.';
  FFeed.ShowHint := True;
  FFeed.OnChange := @FeedChange;
  FPreampLabel := AddLabel(Self, 'Preamp', PreampLabelX, TopY, FW - 20 - 96 - 8 - PreampLabelX, True);
  FPreampLabel.Height := S(32);
  FPreampLabel.HAlign := 2;
  for C := 0 to 4 do
  begin
    FHeads[C] := AddLabel(Self, EqHeadText[C], 16 + EqColX[C], EqHeadY, EqColW[C] + 4, True);
    FHeads[C].FontSize := 12;
  end;
  FTable := TAuScrollBox.Create(Self);
  FTable.Parent := Body;
  FTable.SetBounds(S(16), S(EqTableY), S(FW - 32), S(EqRowsShown * EqRowH));
  for I := 0 to EQ_MAX_FILTERS - 1 do
  begin
    FRows[I].Num := TAuLabel.Create(Self);
    FRows[I].Num.Parent := FTable.Content;
    FRows[I].Num.Caption := IntToStr(I + 1);
    FRows[I].Num.HAlign := 2;
    FRows[I].Num.FontSize := 12;
    FRows[I].Num.TextRole := crTextFaint;
    FRows[I].On := TAuCheckBox.Create(Self);
    FRows[I].On.Parent := FTable.Content;
    FRows[I].On.Tag := I;
    FRows[I].On.Hint := 'Switch this filter on or off.';
    FRows[I].On.ShowHint := True;
    FRows[I].On.OnChange := @RowOnChange;
    FRows[I].Kind := TAuCombo.Create(Self);
    FRows[I].Kind.Parent := FTable.Content;
    for K := Low(TEqKind) to High(TEqKind) do FRows[I].Kind.Items.Add(EqKindNames[K]);
    FRows[I].Kind.Tag := I;
    FRows[I].Kind.OnChange := @RowKindChange;
    FRows[I].Hz := TEqField.CreateKind(Self, EQF_HZ, EQ_MIN_HZ, EQ_MAX_HZ);
    FRows[I].Gain := TEqField.CreateKind(Self, EQF_DB, -EQ_MAX_GAIN_DB, EQ_MAX_GAIN_DB);
    FRows[I].Q := TEqField.CreateKind(Self, EQF_Q, EQ_MIN_Q, EQ_MAX_Q);
    FRows[I].Hz.Parent := FTable.Content;
    FRows[I].Gain.Parent := FTable.Content;
    FRows[I].Q.Parent := FTable.Content;
    FRows[I].Hz.Tag := I;
    FRows[I].Gain.Tag := I;
    FRows[I].Q.Tag := I;
    FRows[I].Hz.OnValue := @RowValue;
    FRows[I].Gain.OnValue := @RowValue;
    FRows[I].Q.OnValue := @RowValue;
    FRows[I].Del := TAuIconButton.Create(Self);
    FRows[I].Del.Parent := FTable.Content;
    FRows[I].Del.Icon := icTrash;
    FRows[I].Del.Tag := I;
    FRows[I].Del.Hint := 'Delete this filter';
    FRows[I].Del.ShowHint := True;
    FRows[I].Del.OnClick := @RowDelete;
  end;
  FEmptyNote := AddLabel(Self, 'No filters yet. Import a profile from the profile button, drop one on ' +
    'this window, or add a filter.', 40, EqTableY + 40, FW - 80, True);
  FEmptyNote.WordWrap := True;
  FEmptyNote.HAlign := 1;
  FEmptyNote.Height := S(60);
  FAddBtn := AddButton(Self, 'Add filter', 20, EqBottomY, 130, bkNormal, @AddFilterClick);
  FAddBtn.Icon := icPlus;
  { how many filters the channel has, at the right of the heading }
  FCountLabel := AddLabel(Self, '', FW - 16 - 100, EqHeadY, 96, True);
  FCountLabel.HAlign := 2;
  FCountLabel.FontSize := 12;
  FSide := TAuSegmented.Create(Self);
  FSide.Parent := Body;
  FSide.SetItems(['Left', 'Right']);
  FSide.ItemIndex := 0;
  FSide.Hint := 'The channel whose filters the table shows.';
  FSide.ShowHint := True;
  FSide.OnChange := @SideChange;
  FSplit := AddSwitch(Self, 'Left and right separately', '', FW - 20 - 230, EqBottomY, 230, False);
  FSplit.OnChange := @SplitChange;
  PlaceBottomLine;
end;

{ the width button of band B shows row ARow, as wide as its text and centred
  in the band's column }
procedure TAuToneForm.SetWidthRow(B, ARow: Integer);
var
  W: Integer;
begin
  ARow := EnsureRange(ARow, 0, High(WidthNames));
  FWidthRow[B] := ARow;
  if FWidths[B] = nil then Exit;
  FWidths[B].Caption := WidthNames[ARow];
  W := FWidths[B].PreferredWidth;
  FWidths[B].SetBounds(S(16 + B * ColW) + (S(ColW) - W) div 2, S(BandsY + 60), W, S(26));
end;

procedure TAuToneForm.WidthClick(Sender: TObject);
var
  B, I: Integer;
  It: TAuMenuItem;
begin
  B := TControl(Sender).Tag;
  if (B < 0) or (B >= TONE_BANDS) then Exit;
  FWidthMenu.Clear;
  for I := 0 to High(WidthNames) do
  begin
    It := FWidthMenu.Add(WidthNames[I], @WidthPick, icNone, '', B * 8 + I);
    It.Checked := I = FWidthRow[B];
  end;
  FWidthMenu.PopupBelow(FWidths[B]);
end;

procedure TAuToneForm.WidthPick(Sender: TObject);
var
  T: PtrInt;
begin
  T := TAuMenuItem(Sender).Tag;
  if (T < 0) or (T div 8 >= TONE_BANDS) or (T mod 8 > High(WidthNames)) then Exit;
  if FWidthRow[T div 8] = T mod 8 then Exit;
  SetWidthRow(T div 8, T mod 8);
  Changed(nil);
end;

procedure TAuToneForm.SetValues(const C: TToneState);
var
  Hz, Db, Wd: TToneInts;
  B, I, Row: Integer;
begin
  Hz := ToneFreqsOf(C);
  Db := ToneGainsOf(C);
  Wd := ToneWidthsOf(C);
  FUpdating := True;
  try
    { the tone control's switch: on is its mode; off leaves another mode alone }
    if not C.DirectMode then FSoundMode := SOUND_TONE
    else if FSoundMode = SOUND_TONE then FSoundMode := SOUND_OFF;
    if FSoundMode <> SOUND_OFF then FView := FSoundMode;
    FMode.ItemIndex := FSoundMode;
    for B := 0 to TONE_BANDS - 1 do
    begin
      FSliders[B].Value := Db[B];
      Row := ToneBandDefRow[B];
      for I := 0 to 4 do
        if ToneBandHz[B, I] = Hz[B] then Row := I;
      FFreqs[B].ItemIndex := Row;
      if FWidths[B] <> nil then
      begin
        Row := WidthDefRow;
        for I := 0 to High(WidthOfRow) do
          if WidthOfRow[I] = Wd[B] then Row := I;
        SetWidthRow(B, Row);
      end;
    end;
    { an overlapping pair (bass at or above the low mid): the low mid moves up }
    if ToneBandHz[0, FFreqs[0].ItemIndex] >= ToneBandHz[1, FFreqs[1].ItemIndex] then FFreqs[1].ItemIndex := 1;
  finally
    FUpdating := False;
  end;
  UpdateLabels;
end;

function TAuToneForm.Values: TToneState;
var
  Hz, Db, Wd: TToneInts;
  B: Integer;
begin
  Result := Default(TToneState);
  Result.DirectMode := FSoundMode <> SOUND_TONE;
  for B := 0 to TONE_BANDS - 1 do
  begin
    Db[B] := FSliders[B].Value;
    Hz[B] := ToneBandHz[B, EnsureRange(FFreqs[B].ItemIndex, 0, 4)];
    Wd[B] := TONE_WIDTH_NORMAL;
    if FWidths[B] <> nil then Wd[B] := WidthOfRow[EnsureRange(FWidthRow[B], 0, High(WidthOfRow))];
  end;
  SetToneWidths(Result, Wd);
  SetToneGains(Result, Db);
  SetToneFreqs(Result, Hz);
end;

procedure TAuToneForm.UpdateLabels;
var
  B: Integer;
  On: Boolean;
begin
  FMode.Enabled := not FDsd;
  if FDsd then Caption := 'EQ (disabled for DSD)'
  else Caption := 'EQ';
  On := (FSoundMode = SOUND_TONE) and not FDsd;
  for B := 0 to TONE_BANDS - 1 do
  begin
    FValues[B].Caption := DbText(FSliders[B].Value);
    FSliders[B].Enabled := On;
    FSliders[B].Invalidate;
    FFreqs[B].Enabled := On;
    if FWidths[B] <> nil then FWidths[B].Enabled := On;
    if On then FValues[B].TextRole := crText else FValues[B].TextRole := crTextFaint;
  end;
  FPreset.Enabled := On;
  FPreset.Caption := PresetText;
  if FView = SOUND_EQ then FCurve.SetEq(FEq, (FSoundMode = SOUND_EQ) and not FDsd)
  else FCurve.SetCurve(Values, On);
  RefreshHandles;
end;

procedure TAuToneForm.SetDsdNote(Dsd: Boolean);
begin
  if Dsd = FDsd then Exit;
  FDsd := Dsd;
  UpdateLabels;
end;

procedure TAuToneForm.SetHeadroom(ADb: Double);
var
  T: Integer;
begin
  T := Round(-ADb * 10);
  if T < 1 then T := 0;
  if T = FHeadTenths then Exit;
  FHeadTenths := T;
  if T = 0 then FHeadNote.Caption := ''
  else FHeadNote.Caption := 'Level lowered by ' + FormatFloat('0.0', T / 10) + ' dB to avoid clipping';
end;

procedure TAuToneForm.SetCurveRate(ARate: Integer);
begin
  FCurve.SetRate(ARate);
end;

procedure TAuToneForm.Changed(Sender: TObject);
begin
  UpdateLabels;
  if FUpdating then Exit;
  if Assigned(FOnChange) then FOnChange(Self);
end;

{ the bands stay in order. Only bass and low mid can meet (250 Hz bass and
  220 Hz low mid would overlap): the other of the two moves to the nearest
  choice that keeps the order. }
procedure TAuToneForm.FreqChanged(Sender: TObject);
var
  I: Integer;
begin
  if not FUpdating then
  begin
    FUpdating := True;
    try
      if (Sender = FFreqs[0]) and (ToneBandHz[0, FFreqs[0].ItemIndex] >= ToneBandHz[1, FFreqs[1].ItemIndex]) then
      begin
        for I := 0 to 4 do
          if ToneBandHz[1, I] > ToneBandHz[0, FFreqs[0].ItemIndex] then
          begin
            FFreqs[1].ItemIndex := I;
            Break;
          end;
      end
      else if (Sender = FFreqs[1]) and (ToneBandHz[1, FFreqs[1].ItemIndex] <= ToneBandHz[0, FFreqs[0].ItemIndex]) then
      begin
        for I := 4 downto 0 do
          if ToneBandHz[0, I] < ToneBandHz[1, FFreqs[1].ItemIndex] then
          begin
            FFreqs[0].ItemIndex := I;
            Break;
          end;
      end;
    finally
      FUpdating := False;
    end;
  end;
  Changed(Sender);
end;

{ all bands to 0 dB; frequencies and widths stay }
procedure TAuToneForm.SetFlat;
var
  B: Integer;
begin
  FUpdating := True;
  try
    for B := 0 to TONE_BANDS - 1 do FSliders[B].Value := 0;
  finally
    FUpdating := False;
  end;
  Changed(nil);
end;

{ ---- the mode and the equalizer ---- }

procedure Tell(const AText, ATitle: string; AKind: TAuMsgKind = amError);
begin
  if Assigned(ToneFormTell) then ToneFormTell(AText)
  else AuMessage(AText, AKind, abOK, ATitle);
end;

function Ask(const ATitle, AText: string): Boolean;
begin
  if Assigned(ToneFormAsk) then Result := ToneFormAsk(AText)
  else Result := ALMessageDlg(ATitle, AText, [mbYes, mbNo], mbNo, mkQuestion) = mrYes;
end;

function AskName(var AName: string): Boolean;
begin
  if Assigned(ToneFormInput) then Result := ToneFormInput(AName)
  else Result := AuInput('Rename profile', 'Name of the profile:', AName);
end;

const
  CAP_PROFILE_IMPORT  = 'Import profile';
  CAP_PROFILE_EXPORT  = 'Export profile';
  CAP_PROFILE_RENAME  = 'Rename profile';
  CAP_PROFILE_RESTORE = 'Restore imported version';
  CAP_PROFILE_DELETE  = 'Delete profile';
  CAP_PROFILE_SPLIT   = 'Left and right separately';
  PROFILE_NEW_NAME    = 'New profile';
  MSG_PROFILE_NAME    = 'Name of the profile:';
  MSG_PROFILE_DELETE  = 'Are you sure you want to delete the profile "%s"?';
  MSG_PROFILE_RESTORE = 'Do you want to put "%s" back to the profile as it was imported? The changes made to it are lost.';
  MSG_PROFILE_UNREAD  = 'The profile "%s" cannot be read: %s';
  MSG_PROFILE_NOT_IN  = 'These files could not be imported:';
  MSG_PROFILE_LEFT_OUT = 'Imported. Some lines of the file are not used:';
  CAP_PROFILE_CHANNEL = 'Import for the %s channel';
  ChannelNames: array[Boolean] of string = ('left', 'right');
  MSG_PROFILE_PREAMPS = 'The two files have different preamps (%s and %s). The lower one, %s, is used for both channels.';
  MSG_PROFILE_JOIN    = 'Use the left channel''s filters for both channels? The right channel''s filters are removed.';
  DIALOG_FILTER_EQ    = 'EQ profiles (*.txt)|*.txt|All files (*.*)|*.*';

function TAuToneForm.SoundMode: Integer;
begin
  Result := FSoundMode;
end;

procedure TAuToneForm.SetDeviceName(const AName: string);
begin
  if AName = '' then FDeviceNote.Caption := ''
  else FDeviceNote.Caption := 'For: ' + AName;
end;

procedure TAuToneForm.SetSound(AMode: Integer; const AProfileName: string);
var
  P: TEqProfile;
  Why: string;
begin
  if (AProfileName <> '') and (FStore <> nil) and FStore.Load(AProfileName, P, Why) then
    SetSoundProfile(AMode, AProfileName, P)
  else
    SetSoundProfile(AMode, '', EqFlatProfile);
end;

procedure TAuToneForm.SetSoundProfile(AMode: Integer; const AName: string; const AProfile: TEqProfile);
begin
  FUpdating := True;
  try
    FSoundMode := EnsureRange(AMode, SOUND_OFF, SOUND_EQ);
    if FSoundMode <> SOUND_OFF then FView := FSoundMode;
    FMode.ItemIndex := FSoundMode;
    if not SameText(AName, FEqName) then FEditRight := False;
    FEqName := AName;
    FEq := AProfile;
    EqSanitize(FEq);
    if not FEq.Split then FEditRight := False;
  finally
    FUpdating := False;
  end;
  ShowView;
end;

procedure TAuToneForm.ModeChanged(Sender: TObject);
begin
  if FUpdating then Exit;
  FSoundMode := EnsureRange(FMode.ItemIndex, SOUND_OFF, SOUND_EQ);
  if FSoundMode <> SOUND_OFF then FView := FSoundMode;
  { the equalizer chosen while no profile is open: the first of the store }
  if (FSoundMode = SOUND_EQ) and (FEqName = '') and (FStore <> nil) then
  begin
    FStore.List(FProfileNames);
    if FProfileNames.Count > 0 then LoadProfile(FProfileNames[0]);
  end;
  ShowView;
  SoundChanged;
end;

procedure TAuToneForm.SoundChanged;
begin
  if FUpdating then Exit;
  if Assigned(FOnSoundChange) then FOnSoundChange(Self);
end;

{ the bands or the equalizer, as the mode (or, for Off, the mode before) says }
procedure TAuToneForm.ShowView;
var
  B, C: Integer;
  Tone, Eq: Boolean;
begin
  Tone := FView = SOUND_TONE;
  Eq := not Tone;
  FPreset.Visible := Tone;
  for B := 0 to TONE_BANDS - 1 do
  begin
    FBandNames[B].Visible := Tone;
    FFreqs[B].Visible := Tone;
    if FWidths[B] <> nil then FWidths[B].Visible := Tone;
    FSliders[B].Visible := Tone;
    FValues[B].Visible := Tone;
  end;
  FProfileBtn.Visible := Eq;
  FFeedLabel.Visible := Eq;
  FFeed.Visible := Eq;
  FPreampLabel.Visible := Eq;
  FPreamp.Visible := Eq;
  for C := 0 to High(FHeads) do FHeads[C].Visible := Eq;
  FTable.Visible := Eq;
  FAddBtn.Visible := Eq;
  FCountLabel.Visible := Eq;
  FSplit.Visible := Eq;
  RefreshRows;
  UpdateLabels;
end;

function TAuToneForm.EditSide: PEqSide;
begin
  if FEq.Split and FEditRight then Result := @FEq.Right
  else Result := @FEq.Left;
end;

{ the table from the profile; the fields of a filter that is off, and the
  gain of a filter that has none, are greyed }
procedure TAuToneForm.RefreshRows;
var
  Side: PEqSide;
  I, Y: Integer;
  On, Vis, FOn: Boolean;
  F: TEqFilter;
begin
  Side := EditSide;
  On := (FSoundMode = SOUND_EQ) and not FDsd;
  Vis := FView = SOUND_EQ;
  FUpdating := True;
  try
    if FEqName = '' then FProfileBtn.Caption := 'No profile'
    else FProfileBtn.Caption := FEqName;
    FProfileBtn.Enabled := On;
    FPreamp.Enabled := On;
    FPreamp.SetValueD(FEq.PreampDB);
    FFeed.Enabled := On;
    FFeed.ItemIndex := EnsureRange(FEq.Crossfeed, EQ_XFEED_OFF, EQ_XFEED_STRONG);
    for I := 0 to EQ_MAX_FILTERS - 1 do
      if I < Side^.Count then
      begin
        F := Side^.Filters[I];
        FOn := On and F.Enabled;
        Y := I * EqRowH + (EqRowH - 28) div 2;
        FRows[I].Num.SetBounds(S(EqColX[0] - EqNumW - 6), S(Y), S(EqNumW), S(28));
        FRows[I].On.SetBounds(S(EqColX[0]), S(Y + 3), S(EqColW[0]), S(22));
        FRows[I].Kind.SetBounds(S(EqColX[1]), S(Y), S(EqColW[1]), S(28));
        FRows[I].Hz.SetBounds(S(EqColX[2]), S(Y), S(EqColW[2]), S(28));
        FRows[I].Gain.SetBounds(S(EqColX[3]), S(Y), S(EqColW[3]), S(28));
        FRows[I].Q.SetBounds(S(EqColX[4]), S(Y), S(EqColW[4]), S(28));
        FRows[I].Del.SetBounds(S(EqColX[5]), S(Y), S(EqColW[5]), S(28));
        FRows[I].On.Checked := F.Enabled;
        FRows[I].On.Enabled := On;
        FRows[I].Kind.ItemIndex := Ord(F.Kind);
        FRows[I].Kind.Enabled := FOn;
        FRows[I].Hz.SetValueD(F.Hz);
        FRows[I].Hz.Enabled := FOn;
        if F.Kind in [ekPeak, ekLowShelf, ekHighShelf] then
        begin
          FRows[I].Gain.SetValueD(F.GainDB);
          FRows[I].Gain.Enabled := FOn;
        end
        else
        begin
          FRows[I].Gain.Text := '';
          FRows[I].Gain.Enabled := False;
        end;
        FRows[I].Q.SetValueD(F.Q);
        FRows[I].Q.Enabled := FOn;
        FRows[I].Del.Enabled := On;
        FRows[I].Num.Visible := True;
        FRows[I].On.Visible := True;
        FRows[I].Kind.Visible := True;
        FRows[I].Hz.Visible := True;
        FRows[I].Gain.Visible := True;
        FRows[I].Q.Visible := True;
        FRows[I].Del.Visible := True;
      end
      else
      begin
        FRows[I].Num.Visible := False;
        FRows[I].On.Visible := False;
        FRows[I].Kind.Visible := False;
        FRows[I].Hz.Visible := False;
        FRows[I].Gain.Visible := False;
        FRows[I].Q.Visible := False;
        FRows[I].Del.Visible := False;
      end;
    FTable.ContentHeight := S(Side^.Count * EqRowH);
    FEmptyNote.Visible := Vis and (Side^.Count = 0);
    FAddBtn.Enabled := On and (Side^.Count < EQ_MAX_FILTERS);
    FCountLabel.Caption := Format('%d of %d', [Side^.Count, EQ_MAX_FILTERS]);
    FSplit.Checked := FEq.Split;
    FSplit.Enabled := On;
    FSide.Visible := Vis and FEq.Split;
    FSide.ItemIndex := Ord(FEditRight);
    FSide.Enabled := On;
  finally
    FUpdating := False;
  end;
  PlaceBottomLine;
  RefreshHandles;
end;

{ the bottom line: Add filter at the left, the switch at the right as wide as
  its caption, the channel choice in front of it }
procedure TAuToneForm.PlaceBottomLine;
var
  W: Integer;
begin
  W := Ceil(TextWidth(FSplit.Caption, UIFont(13))) + S(12 + 36 + 6 + 2);
  FSplit.SetBounds(S(FW - 20) - W, S(EqBottomY), W, S(32));
  FSide.SetBounds(FSplit.Left - S(12) - S(120), S(EqBottomY), S(120), S(32));
end;

procedure TAuToneForm.SaveProfile;
var
  N, Why: string;
begin
  if FStore = nil then Exit;
  if FEqName = '' then
  begin
    if not FStore.NewProfile(PROFILE_NEW_NAME, N, Why) then
    begin
      AddLog('[Equalizer] The profile could not be made: ' + Why);
      Exit;
    end;
    FEqName := N;
    FProfileBtn.Caption := N;
  end;
  if not FStore.Save(FEqName, FEq, Why) then
    AddLog('[Equalizer] The profile "' + FEqName + '" could not be saved: ' + Why);
end;

{ a value of the profile changed: into its file, the curve and the sound }
procedure TAuToneForm.EqEdited;
begin
  { more than the automatic headroom can take off: the preamp comes down,
    and the table shows what the profile now is }
  if EqSanitize(FEq) then RefreshRows;
  if not FCurveDrag then SaveProfile;
  UpdateLabels;
  SoundChanged;
end;

function TAuToneForm.LoadProfile(const AName: string): Boolean;
var
  P: TEqProfile;
  Why: string;
begin
  Result := (FStore <> nil) and FStore.Load(AName, P, Why);
  if not Result then
  begin
    if FStore <> nil then
      Tell(Format(MSG_PROFILE_UNREAD, [AName, Why]), 'Parametric EQ');
    Exit;
  end;
  FEqName := AName;
  FEq := P;
  FEditRight := False;
end;

procedure TAuToneForm.UseProfile(const AName: string);
begin
  if not LoadProfile(AName) then Exit;
  ShowView;
  SoundChanged;
end;

procedure TAuToneForm.RowOnChange(Sender: TObject);
var
  I: Integer;
begin
  if FUpdating then Exit;
  I := TControl(Sender).Tag;
  if (I < 0) or (I >= EditSide^.Count) then Exit;
  EditSide^.Filters[I].Enabled := TAuCheckBox(Sender).Checked;
  RefreshRows;
  EqEdited;
end;

procedure TAuToneForm.RowKindChange(Sender: TObject);
var
  I, K: Integer;
begin
  if FUpdating then Exit;
  I := TControl(Sender).Tag;
  K := TAuCombo(Sender).ItemIndex;
  if (I < 0) or (I >= EditSide^.Count) or (K < Ord(Low(TEqKind))) or (K > Ord(High(TEqKind))) then Exit;
  EditSide^.Filters[I].Kind := TEqKind(K);
  RefreshRows;
  EqEdited;
end;

{ a number typed or stepped: the field keeps what is typed in it }
procedure TAuToneForm.RowValue(Sender: TObject);
var
  I: Integer;
  F: TEqField;
begin
  if FUpdating then Exit;
  F := TEqField(Sender);
  I := F.Tag;
  if (I < 0) or (I >= EditSide^.Count) then Exit;
  if F = FRows[I].Hz then EditSide^.Filters[I].Hz := F.ValueD
  else if F = FRows[I].Gain then EditSide^.Filters[I].GainDB := F.ValueD
  else if F = FRows[I].Q then EditSide^.Filters[I].Q := F.ValueD
  else Exit;
  EqEdited;
end;

procedure TAuToneForm.RowDelete(Sender: TObject);
var
  I, J: Integer;
  Side: PEqSide;
begin
  if FUpdating then Exit;
  I := TControl(Sender).Tag;
  Side := EditSide;
  if (I < 0) or (I >= Side^.Count) then Exit;
  for J := I to Side^.Count - 2 do Side^.Filters[J] := Side^.Filters[J + 1];
  Dec(Side^.Count);
  RefreshRows;
  EqEdited;
  { the keyboard stays in the table: the row that took the place, or Add }
  if not Showing then Exit;
  if I < Side^.Count then FRows[I].Del.SetFocus
  else if I > 0 then FRows[I - 1].Del.SetFocus
  else if FAddBtn.CanFocus then FAddBtn.SetFocus;
end;

{ a new filter does nothing until its gain is set: a peak at 1 kHz, 0 dB }
procedure TAuToneForm.AddFilterClick(Sender: TObject);
var
  Side: PEqSide;
  I: Integer;
begin
  Side := EditSide;
  if not EqAdd(Side^, EqFilter(ekPeak, 1000.0, 0.0, 1.0)) then Exit;
  I := Side^.Count - 1;
  RefreshRows;
  EqEdited;
  FTable.ScrollIntoView(FRows[I].Del);
  if Showing and FRows[I].Gain.CanFocus then
  begin
    FRows[I].Gain.SetFocus;
    FRows[I].Gain.SelectAll;
  end;
end;

procedure TAuToneForm.FeedChange(Sender: TObject);
begin
  if FUpdating then Exit;
  FEq.Crossfeed := EnsureRange(FFeed.ItemIndex, EQ_XFEED_OFF, EQ_XFEED_STRONG);
  EqEdited;
end;

procedure TAuToneForm.PreampValue(Sender: TObject);
begin
  if FUpdating then Exit;
  FEq.PreampDB := FPreamp.ValueD;
  EqEdited;
end;

{ apart: both channels begin with the filters they had; together again: the
  left channel's filters for both, after a question when the right ones
  differ }
procedure TAuToneForm.SplitChange(Sender: TObject);
begin
  if FUpdating then Exit;
  if FSplit.Checked then
  begin
    FEq.Right := FEq.Left;
    FEq.Split := True;
  end
  else
  begin
    if not EqSameSide(FEq.Left, FEq.Right) and
       (not Ask(CAP_PROFILE_SPLIT, MSG_PROFILE_JOIN)) then
    begin
      RefreshRows;
      Exit;
    end;
    FEq.Split := False;
    FEq.Right := Default(TEqSide);
  end;
  FEditRight := False;
  RefreshRows;
  EqEdited;
end;

procedure TAuToneForm.SideChange(Sender: TObject);
begin
  if FUpdating then Exit;
  FEditRight := FSide.ItemIndex = 1;
  RefreshRows;
end;

{ the profiles of the store (the one in use ticked), then what can be done }
procedure TAuToneForm.ProfileClick(Sender: TObject);
begin
  FillProfileMenu.PopupBelow(FProfileBtn);
end;

function TAuToneForm.FillProfileMenu: TAuMenu;
var
  I: Integer;
  It: TAuMenuItem;
  Has: Boolean;
begin
  Result := FProfileMenu;
  FProfileMenu.Clear;
  FProfileMenu.MinWidth := FProfileBtn.Width;
  if FStore <> nil then FStore.List(FProfileNames)
  else
  begin
    FProfileNames.Clear;
    if FEqName <> '' then FProfileNames.Add(FEqName);
  end;
  for I := 0 to FProfileNames.Count - 1 do
  begin
    It := FProfileMenu.Add(FProfileNames[I], @ProfilePick, icNone, '', I);
    It.Checked := SameText(FProfileNames[I], FEqName);
  end;
  if FProfileNames.Count = 0 then
  begin
    It := FProfileMenu.Add('No profiles yet', nil);
    It.Enabled := False;
  end;
  if FStore <> nil then
  begin
    Has := (FEqName <> '') and FStore.Exists(FEqName);
    FProfileMenu.AddSeparator;
    FProfileMenu.Add('Import...', @ProfileImport, icImport);
    { with left and right apart: a file for each channel }
    if Has and FEq.Split then
    begin
      FProfileMenu.Add(ChannelImportCaption(False) + '...', @ProfileImportChannel, icImport, '', 0);
      FProfileMenu.Add(ChannelImportCaption(True) + '...', @ProfileImportChannel, icImport, '', 1);
    end;
    It := FProfileMenu.Add('Export...', @ProfileExport, icExport);
    It.Enabled := Has;
    FProfileMenu.Add(PROFILE_NEW_NAME, @ProfileNew, icPlus);
    It := FProfileMenu.Add('Duplicate', @ProfileDuplicate, icCopy);
    It.Enabled := Has;
    It := FProfileMenu.Add('Rename...', @ProfileRename, icEdit);
    It.Enabled := Has;
    It := FProfileMenu.Add(CAP_PROFILE_RESTORE, @ProfileRestore, icRefresh);
    It.Enabled := Has and FStore.HasOriginal(FEqName);
    It := FProfileMenu.Add('Delete...', @ProfileDelete, icTrash);
    It.Enabled := Has;
  end;
end;

procedure TAuToneForm.ProfilePick(Sender: TObject);
var
  I: Integer;
begin
  I := TAuMenuItem(Sender).Tag;
  if (I < 0) or (I >= FProfileNames.Count) then Exit;
  if SameText(FProfileNames[I], FEqName) then Exit;
  UseProfile(FProfileNames[I]);
end;

{ files into the store; the last one that could be read is used, and the
  equalizer is what plays }
procedure TAuToneForm.ProfileFiles(const AFiles: array of string);
var
  I, J: Integer;
  Last, N, Why: string;
  Errs, Notes, LeftOut: TStringList;
begin
  if FStore = nil then Exit;
  Last := '';
  LeftOut := TStringList.Create;
  Errs := TStringList.Create;
  Notes := TStringList.Create;
  try
    for I := 0 to High(AFiles) do
    begin
      Notes.Clear;
      if FStore.ImportFile(AFiles[I], N, Why, Notes) then
      begin
        Last := N;
        AddLog('[Equalizer] Imported "' + ExtractFileName(AFiles[I]) + '" as "' + N + '"');
        for J := 0 to Notes.Count - 1 do
        begin
          AddLog('[Equalizer] ' + ExtractFileName(AFiles[I]) + ': ' + Notes[J]);
          { what the file asks for and the profile does not do is told, not
            only logged }
          if Pos(EQ_NOTE_NOT_APPLIED, Notes[J]) > 0 then
            LeftOut.Add(ExtractFileName(AFiles[I]) + ': ' + Notes[J]);
        end;
      end
      else
        Errs.Add(ExtractFileName(AFiles[I]) + ': ' + Why);
    end;
    if Last <> '' then
    begin
      FUpdating := True;
      try
        FSoundMode := SOUND_EQ;
        FView := SOUND_EQ;
        FMode.ItemIndex := SOUND_EQ;
      finally
        FUpdating := False;
      end;
      UseProfile(Last);
    end;
    if Errs.Count > 0 then
      Tell(MSG_PROFILE_NOT_IN + LineEnding + LineEnding + Trim(Errs.Text), CAP_PROFILE_IMPORT);
    if LeftOut.Count > 0 then
      Tell(MSG_PROFILE_LEFT_OUT + LineEnding + LineEnding + Trim(LeftOut.Text), CAP_PROFILE_IMPORT, amInfo);
  finally
    LeftOut.Free;
    Notes.Free;
    Errs.Free;
  end;
end;

procedure TAuToneForm.ProfileImport(Sender: TObject);
var
  D: TOpenDialog;
  A: array of string;
  I: Integer;
begin
  D := TOpenDialog.Create(Self);
  try
    D.Title := CAP_PROFILE_IMPORT;
    D.Filter := DIALOG_FILTER_EQ;
    D.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing, ofAllowMultiSelect];
    if not D.Execute then Exit;
    A := nil;
    SetLength(A, D.Files.Count);
    for I := 0 to D.Files.Count - 1 do A[I] := D.Files[I];
  finally
    D.Free;
  end;
  ProfileFiles(A);
end;

{ A room correction comes as a file for each speaker. With left and right
  apart, the filters of AFile (that channel of it, when it has two) take the
  place of those of the left or the right channel; the other channel stays,
  and the table shows the channel that was filled.
  A profile has one preamp: the lower of the two holds, so neither channel
  gets more level than its file meant. }
procedure TAuToneForm.ImportChannelFile(const AFile: string; ARight: Boolean);
var
  P: TEqProfile;
  Why, Msg: string;
  Notes: TStringList;
  J: Integer;
begin
  if (FStore = nil) or (FEqName = '') or not FEq.Split then Exit;
  Notes := TStringList.Create;
  try
    if not FStore.ReadFile(AFile, P, Why, Notes) then
    begin
      Tell(MSG_PROFILE_NOT_IN + LineEnding + LineEnding + ExtractFileName(AFile) + ': ' + Why,
        ChannelImportCaption(ARight));
      Exit;
    end;
    Msg := '';
    for J := 0 to Notes.Count - 1 do
    begin
      AddLog('[Equalizer] ' + ExtractFileName(AFile) + ': ' + Notes[J]);
      if Pos(EQ_NOTE_NOT_APPLIED, Notes[J]) > 0 then
        Msg := Msg + ExtractFileName(AFile) + ': ' + Notes[J] + LineEnding;
    end;
    if Msg <> '' then Msg := MSG_PROFILE_LEFT_OUT + LineEnding + LineEnding + Msg;
    if Abs(P.PreampDB - FEq.PreampDB) > 0.0005 then
    begin
      if Msg <> '' then Msg := Msg + LineEnding;
      Msg := Msg + Format(MSG_PROFILE_PREAMPS, [EqValueText(EQF_DB, FEq.PreampDB), EqValueText(EQF_DB, P.PreampDB),
        EqValueText(EQF_DB, Min(FEq.PreampDB, P.PreampDB))]);
      FEq.PreampDB := Min(FEq.PreampDB, P.PreampDB);
    end;
    if ARight then
    begin
      if P.Split then FEq.Right := P.Right else FEq.Right := P.Left;
    end
    else
      FEq.Left := P.Left;
    AddLog('[Equalizer] "' + ExtractFileName(AFile) + '" replaces the filters of the ' +
      ChannelNames[ARight] + ' channel of "' + FEqName + '"');
    FEditRight := ARight;
    RefreshRows;
    EqEdited;
    if Msg <> '' then Tell(Trim(Msg), ChannelImportCaption(ARight), amInfo);
  finally
    Notes.Free;
  end;
end;

{ the menu entry of a channel and the title of its windows }
function TAuToneForm.ChannelImportCaption(ARight: Boolean): string;
begin
  Result := Format(CAP_PROFILE_CHANNEL, [ChannelNames[ARight]]);
end;

procedure TAuToneForm.ProfileImportChannel(Sender: TObject);
var
  D: TOpenDialog;
  F: string;
  Right: Boolean;
begin
  if (FStore = nil) or (FEqName = '') or not FEq.Split then Exit;
  { the entry's tag: 0 the left channel, 1 the right one }
  Right := TAuMenuItem(Sender).Tag = 1;
  D := TOpenDialog.Create(Self);
  try
    D.Title := ChannelImportCaption(Right);
    D.Filter := DIALOG_FILTER_EQ;
    D.Options := [ofFileMustExist, ofPathMustExist, ofEnableSizing];
    if not D.Execute then Exit;
    F := D.FileName;
  finally
    D.Free;
  end;
  ImportChannelFile(F, Right);
end;

procedure TAuToneForm.FormDrop(Sender: TObject; const FileNames: array of string);
begin
  ProfileFiles(FileNames);
end;

procedure TAuToneForm.ProfileExport(Sender: TObject);
var
  D: TSaveDialog;
  Why: string;
begin
  if (FStore = nil) or (FEqName = '') then Exit;
  D := TSaveDialog.Create(Self);
  try
    D.Title := CAP_PROFILE_EXPORT;
    D.Filter := DIALOG_FILTER_EQ;
    D.DefaultExt := 'txt';
    D.FileName := FEqName + EQ_FILE_EXT;
    D.Options := [ofOverwritePrompt, ofPathMustExist, ofEnableSizing];
    if not D.Execute then Exit;
    if FStore.ExportTo(FEqName, D.FileName, Why) then
      Tell('The profile is saved as ' + ExtractFileName(D.FileName) + '.', CAP_PROFILE_EXPORT, amInfo)
    else
      Tell('The profile could not be exported: ' + Why, CAP_PROFILE_EXPORT);
  finally
    D.Free;
  end;
end;

procedure TAuToneForm.ProfileNew(Sender: TObject);
var
  N, Why: string;
begin
  if FStore = nil then Exit;
  if FStore.NewProfile(PROFILE_NEW_NAME, N, Why) then UseProfile(N)
  else Tell('A new profile could not be made: ' + Why, 'Parametric EQ');
end;

procedure TAuToneForm.ProfileDuplicate(Sender: TObject);
var
  N, Why: string;
begin
  if (FStore = nil) or (FEqName = '') then Exit;
  if FStore.Duplicate(FEqName, N, Why) then UseProfile(N)
  else Tell('The profile could not be copied: ' + Why, 'Parametric EQ');
end;

procedure TAuToneForm.ProfileRename(Sender: TObject);
var
  Old, N, Why: string;
begin
  if (FStore = nil) or (FEqName = '') then Exit;
  Old := FEqName;
  N := Old;
  if not AskName(N) then Exit;
  if Trim(N) = '' then Exit;
  N := EqCleanName(N);
  if N = Old then Exit;
  if not FStore.Rename(Old, N, Why) then
  begin
    Tell(Why, CAP_PROFILE_RENAME, amInfo);
    Exit;
  end;
  FEqName := N;
  if Assigned(FOnProfileRenamed) then FOnProfileRenamed(Self, Old, N);
  RefreshRows;
  SoundChanged;
end;

procedure TAuToneForm.ProfileRestore(Sender: TObject);
var
  Why: string;
begin
  if (FStore = nil) or (FEqName = '') then Exit;
  if not Ask(CAP_PROFILE_RESTORE, Format(MSG_PROFILE_RESTORE, [FEqName])) then
    Exit;
  if FStore.RestoreOriginal(FEqName, Why) then UseProfile(FEqName)
  else Tell(Why, CAP_PROFILE_RESTORE);
end;

procedure TAuToneForm.ProfileDelete(Sender: TObject);
var
  Old, Why: string;
begin
  if (FStore = nil) or (FEqName = '') then Exit;
  Old := FEqName;
  if not Ask(CAP_PROFILE_DELETE, Format(MSG_PROFILE_DELETE, [Old])) then
    Exit;
  if not FStore.Delete(Old, Why) then
  begin
    Tell(Why, CAP_PROFILE_DELETE);
    Exit;
  end;
  if Assigned(FOnProfileRenamed) then FOnProfileRenamed(Self, Old, '');
  { the next profile of the store takes its place, or none }
  FEqName := '';
  FEq := EqFlatProfile;
  FEditRight := False;
  FStore.List(FProfileNames);
  if FProfileNames.Count > 0 then LoadProfile(FProfileNames[0]);
  ShowView;
  SoundChanged;
end;

{ ---- presets ---- }

const
  CAP_PRESET_SAVE   = 'Save as preset';
  CAP_PRESET_RENAME = 'Rename preset';
  CAP_PRESET_DELETE = 'Delete preset';
  MSG_PRESET_NAME   = 'Name of the preset:';
  MSG_PRESET_RESERVED = '"%s" is a name the 5-band EQ uses itself. Choose another name.';
  MSG_PRESET_REPLACE  = 'A preset named "%s" already exists. Do you want to replace it?';
  MSG_PRESET_TAKEN    = 'Another preset is already named "%s". Choose another name.';
  MSG_PRESET_FULL     = 'No more than %d presets can be kept. Delete one first.';
  MSG_PRESET_IS_FLAT  = 'All bands are at 0 dB: that is Flat, which is always in the list.';
  MSG_PRESET_DELETE   = 'Are you sure you want to delete the preset "%s"?';

{ ---- the points on the curve ---- }

{ a dragged frequency on three significant digits (105 Hz, 3.21 kHz) }
function RoundHz(Hz: Double): Double;
var
  Step: Double;
begin
  Hz := EnsureRange(Hz, EQ_MIN_HZ, EQ_MAX_HZ);
  Step := Power(10.0, Floor(Log10(Hz)) - 2);
  Result := EnsureRange(Round(Hz / Step) * Step, EQ_MIN_HZ, EQ_MAX_HZ);
end;

{ the choice of band B nearest to Hz, on the curve's scale }
function NearestBandRow(B: Integer; Hz: Double): Integer;
var
  I: Integer;
  D, Best: Double;
begin
  Result := 0;
  Best := MaxDouble;
  Hz := Max(1.0, Hz);
  for I := 0 to 4 do
  begin
    D := Abs(Ln(Hz / ToneBandHz[B, I]));
    if D < Best then
    begin
      Best := D;
      Result := I;
    end;
  end;
end;

{ the points of what is shown: the five bands of the tone control, or the
  filters of the equalizer's channel in the table that are switched on.
  None while the view is greyed (it is not what plays). A filter with a gain
  sits at its gain, one without (a pass, a notch) on the curve. }
procedure TAuToneForm.RefreshHandles;
var
  H: TCurveHandles;
  B, I, N: Integer;
  Side: PEqSide;
  F: TEqFilter;
  Hz: Integer;
  T: string;
begin
  H := nil;
  if FDsd then
  else if (FView = SOUND_TONE) and (FSoundMode = SOUND_TONE) then
  begin
    SetLength(H, TONE_BANDS);
    for B := 0 to TONE_BANDS - 1 do
    begin
      Hz := ToneBandHz[B, EnsureRange(FFreqs[B].ItemIndex, 0, 4)];
      H[B].Hz := Hz;
      H[B].Db := FSliders[B].Value / 10;
      H[B].Num := B + 1;
      H[B].Tag := B;
      T := BandNames[B] + '   ' + FreqText(Hz) + '   ' + DbText(FSliders[B].Value);
      if FWidths[B] <> nil then T := T + '   ' + WidthNames[EnsureRange(FWidthRow[B], 0, High(WidthNames))];
      H[B].Text := T;
    end;
  end
  else if (FView = SOUND_EQ) and (FSoundMode = SOUND_EQ) then
  begin
    Side := EditSide;
    N := 0;
    SetLength(H, Side^.Count);
    for I := 0 to Side^.Count - 1 do
    begin
      F := Side^.Filters[I];
      if not F.Enabled then Continue;
      H[N].Hz := F.Hz;
      if F.Kind in [ekPeak, ekLowShelf, ekHighShelf] then
      begin
        H[N].Db := F.GainDB;
        T := EqValueText(EQF_HZ, F.Hz) + '   ' + EqValueText(EQF_DB, F.GainDB) + '   Q ' + EqValueText(EQF_Q, F.Q);
      end
      else
      begin
        H[N].Db := EqResponseDB(FEq, FEq.Split and FEditRight, FCurve.Curve.Rate, F.Hz, False);
        T := EqKindNames[F.Kind] + '   ' + EqValueText(EQF_HZ, F.Hz) + '   Q ' + EqValueText(EQF_Q, F.Q);
      end;
      H[N].Num := I + 1;
      H[N].Tag := I;
      H[N].Text := T;
      Inc(N);
    end;
    SetLength(H, N);
  end;
  FCurve.SetHandles(H);
end;

{ a band: its gain on the sliders' grid (Ctrl: 0.1 dB), its frequency the
  nearest of its choices. A filter: its frequency on three digits, its gain
  in tenths of a dB (none for a pass or a notch); the sound follows at once,
  the profile is saved when the point is let go }
procedure TAuToneForm.CurvePointDrag(Sender: TObject; ATag: Integer; AHz, ADb: Double; AShift: TShiftState);
var
  Side: PEqSide;
  F: TEqFilter;
  Row: Integer;
begin
  if FView = SOUND_TONE then
  begin
    if (ATag < 0) or (ATag >= TONE_BANDS) or not FSliders[ATag].Enabled then Exit;
    FSliders[ATag].Value := MouseValue(Round(EnsureRange(ADb, -ToneMaxDb / 10, ToneMaxDb / 10) * 10), AShift);
    if not (ssShift in AShift) then
    begin
      Row := NearestBandRow(ATag, AHz);
      if Row <> FFreqs[ATag].ItemIndex then FFreqs[ATag].ItemIndex := Row;
    end;
    Exit;
  end;
  Side := EditSide;
  if (ATag < 0) or (ATag >= Side^.Count) or (FSoundMode <> SOUND_EQ) then Exit;
  F := Side^.Filters[ATag];
  if not (ssShift in AShift) then F.Hz := RoundHz(AHz);
  if F.Kind in [ekPeak, ekLowShelf, ekHighShelf] then
    F.GainDB := EnsureRange(Round(ADb * 10) / 10, -EQ_MAX_GAIN_DB, EQ_MAX_GAIN_DB);
  if (F.Hz = Side^.Filters[ATag].Hz) and (F.GainDB = Side^.Filters[ATag].GainDB) then Exit;
  Side^.Filters[ATag] := F;
  FCurveDrag := True;
  RefreshRows;
  if FTable.Visible then FTable.ScrollIntoView(FRows[ATag].Del);
  EqEdited;
end;

{ the wheel: a filter's Q a sixth of an octave's worth higher (narrower) or
  lower (Ctrl: a quarter of that); a middle band's width a step }
procedure TAuToneForm.CurvePointWheel(Sender: TObject; ATag, ADir: Integer; AShift: TShiftState);
var
  Side: PEqSide;
  Q, Factor: Double;
begin
  if ADir = 0 then Exit;
  if FView = SOUND_TONE then
  begin
    if (ATag < 0) or (ATag >= TONE_BANDS) or (FWidths[ATag] = nil) or not FWidths[ATag].Enabled then Exit;
    if FWidthRow[ATag] - ADir = EnsureRange(FWidthRow[ATag] - ADir, 0, High(WidthNames)) then
    begin
      SetWidthRow(ATag, FWidthRow[ATag] - ADir);
      Changed(nil);
    end;
    Exit;
  end;
  Side := EditSide;
  if (ATag < 0) or (ATag >= Side^.Count) or (FSoundMode <> SOUND_EQ) then Exit;
  if ssCtrl in AShift then Factor := Power(2.0, 1 / 24) else Factor := Power(2.0, 1 / 6);
  Q := Side^.Filters[ATag].Q * Power(Factor, ADir);
  Q := EnsureRange(Round(Q * 100) / 100, EQ_MIN_Q, EqMaxQ(Side^.Filters[ATag].Kind));
  if Q = Side^.Filters[ATag].Q then Exit;
  Side^.Filters[ATag].Q := Q;
  RefreshRows;
  if FTable.Visible then FTable.ScrollIntoView(FRows[ATag].Del);
  EqEdited;
end;

{ a double click: the band or the filter back to 0 dB }
procedure TAuToneForm.CurvePointReset(Sender: TObject; ATag: Integer);
var
  Side: PEqSide;
begin
  if FView = SOUND_TONE then
  begin
    if (ATag >= 0) and (ATag < TONE_BANDS) and FSliders[ATag].Enabled then FSliders[ATag].Value := 0;
    Exit;
  end;
  Side := EditSide;
  if (ATag < 0) or (ATag >= Side^.Count) or (FSoundMode <> SOUND_EQ) then Exit;
  if not (Side^.Filters[ATag].Kind in [ekPeak, ekLowShelf, ekHighShelf]) or
     (Side^.Filters[ATag].GainDB = 0.0) then Exit;
  Side^.Filters[ATag].GainDB := 0.0;
  RefreshRows;
  EqEdited;
end;

procedure TAuToneForm.CurvePointDone(Sender: TObject; ATag: Integer);
begin
  if not FCurveDrag then Exit;
  FCurveDrag := False;
  SaveProfile;
end;

destructor TAuToneForm.Destroy;
begin
  if FCurveDrag then
  begin
    FCurveDrag := False;
    SaveProfile;
  end;
  FreeAndNil(FPresetMenu);
  FreeAndNil(FWidthMenu);
  FreeAndNil(FProfileMenu);
  FreeAndNil(FProfileNames);
  inherited Destroy;
end;

procedure TAuToneForm.SetPresets(const L: TTonePresets);
begin
  FPresets := Copy(L);
  if FPreset <> nil then FPreset.Caption := PresetText;
end;

function TAuToneForm.Presets: TTonePresets;
begin
  Result := Copy(FPresets);
end;

function TAuToneForm.PresetText: string;
var
  V: TToneState;
  I: Integer;
begin
  V := Values;
  I := MatchTonePreset(FPresets, V);
  if I >= 0 then Result := FPresets[I].Name
  else if not ToneAnyGain(V) then Result := TONE_PRESET_FLAT
  else Result := TONE_PRESET_CUSTOM;
end;

procedure TAuToneForm.PresetsChanged;
begin
  FPreset.Caption := PresetText;
  if Assigned(FOnPresetsChange) then FOnPresetsChange(Self);
end;

{ the menu: Flat, the saved presets (the one in use ticked), then what can be
  done with them. Rename and Delete work on the preset in use. }
procedure TAuToneForm.PresetClick(Sender: TObject);
var
  V: TToneState;
  I, Cur: Integer;
  It: TAuMenuItem;
begin
  V := Values;
  Cur := MatchTonePreset(FPresets, V);
  FPresetMenu.Clear;
  FPresetMenu.MinWidth := FPreset.Width;
  It := FPresetMenu.Add(TONE_PRESET_FLAT, @PresetPick, icNone, '', -1);
  It.Checked := not ToneAnyGain(V);
  for I := 0 to High(FPresets) do
  begin
    It := FPresetMenu.Add(FPresets[I].Name, @PresetPick, icNone, '', I);
    It.Checked := I = Cur;
  end;
  FPresetMenu.AddSeparator;
  FPresetMenu.Add(CAP_PRESET_SAVE + '...', @PresetSave);
  It := FPresetMenu.Add('Rename...', @PresetRename);
  It.Enabled := Cur >= 0;
  It := FPresetMenu.Add('Delete...', @PresetDelete);
  It.Enabled := Cur >= 0;
  FPresetMenu.PopupBelow(FPreset);
end;

{ a preset sets the gains and the frequencies of the bands; the switch stays }
procedure TAuToneForm.PresetPick(Sender: TObject);
var
  I: Integer;
  V: TToneState;
begin
  I := TAuMenuItem(Sender).Tag;
  if I < 0 then
  begin
    SetFlat;
    Exit;
  end;
  if I > High(FPresets) then Exit;
  V := Values;
  ApplyTonePreset(FPresets[I], V);
  SetValues(V);
  if Assigned(FOnChange) then FOnChange(Self);
end;

{ asks until the name can be used or the dialog is cancelled. ARenamed: the
  preset that gets the name (its own name is no clash), -1 for a new one -
  then a name that exists may be replaced after a question. }
function TAuToneForm.AskPresetName(const ATitle: string; var AName: string; ARenamed: Integer): Boolean;
var
  I: Integer;
begin
  Result := False;
  repeat
    if not AuInput(ATitle, MSG_PRESET_NAME, AName) then Exit;
    AName := CleanPresetName(AName);
    if AName = '' then Exit;
    if not TonePresetNameAllowed(AName) then
    begin
      ALMessageDlg(ATitle, Format(MSG_PRESET_RESERVED, [AName]), mkInfo);
      Continue;
    end;
    I := FindTonePreset(FPresets, AName);
    if (I < 0) or (I = ARenamed) then Break;
    if ARenamed >= 0 then
    begin
      ALMessageDlg(ATitle, Format(MSG_PRESET_TAKEN, [FPresets[I].Name]), mkInfo);
      Continue;
    end;
    if ALMessageDlg(ATitle, Format(MSG_PRESET_REPLACE, [FPresets[I].Name]), [mbYes, mbNo], mbYes, mkQuestion) = mrYes then Break;
  until False;
  Result := True;
end;

procedure TAuToneForm.PresetSave(Sender: TObject);
var
  V: TToneState;
  AName: string;
  I: Integer;
begin
  V := Values;
  if not ToneAnyGain(V) then
  begin
    ALMessageDlg(CAP_PRESET_SAVE, MSG_PRESET_IS_FLAT, mkInfo);
    Exit;
  end;
  AName := '';
  I := MatchTonePreset(FPresets, V);
  if I >= 0 then AName := FPresets[I].Name;
  if not AskPresetName(CAP_PRESET_SAVE, AName, -1) then Exit;
  if PutTonePreset(FPresets, TonePresetOf(AName, V)) < 0 then
  begin
    ALMessageDlg(CAP_PRESET_SAVE, Format(MSG_PRESET_FULL, [TONE_PRESET_MAX]), mkInfo);
    Exit;
  end;
  PresetsChanged;
end;

procedure TAuToneForm.PresetRename(Sender: TObject);
var
  I: Integer;
  AName: string;
begin
  I := MatchTonePreset(FPresets, Values);
  if I < 0 then Exit;
  AName := FPresets[I].Name;
  if not AskPresetName(CAP_PRESET_RENAME, AName, I) then Exit;
  if RenameTonePreset(FPresets, I, AName) then PresetsChanged;
end;

procedure TAuToneForm.PresetDelete(Sender: TObject);
var
  I: Integer;
begin
  I := MatchTonePreset(FPresets, Values);
  if I < 0 then Exit;
  if ALMessageDlg(CAP_PRESET_DELETE, Format(MSG_PRESET_DELETE, [FPresets[I].Name]), [mbYes, mbNo], mbNo, mkQuestion) <> mrYes then Exit;
  DeleteTonePreset(FPresets, I);
  PresetsChanged;
end;

procedure TAuToneForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  { Escape closes (hides) the window }
  if (Key = VK_ESCAPE) and (Shift = []) then
  begin
    Key := 0;
    Close;
    Exit;
  end;
  inherited KeyDown(Key, Shift);
end;

end.
