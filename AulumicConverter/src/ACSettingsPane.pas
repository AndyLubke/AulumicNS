unit ACSettingsPane;

{ ==============================================================================
  Aulumic Converter - ACSettingsPane
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The column of settings beside the file list, in two tabs: Format (the
  target format, the options of that format only, where the new files go) and
  Options (the settings that are set once). The Start button below both is
  the Cancel button while a job runs.

  The pane knows no job: it hands out TJobSettings (JobSettings) and calls
  OnStart / OnCancel; the window says when a job runs (Running).
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Controls, IniFiles,
  ALAudioTypes, AuTheme, AuIcons, AuControls, ALDecApe, ACConvert, ACJobs, ACFlacWriter;

type
  { TConvertSettingsPane }

  TConvertSettingsPane = class(TAuPanel)
  private
    FScroll: TAuScrollBox;
    FFoot: TAuPanel;
    FTabs, FFormat: TAuSegmented;
    FFormatLabel, FRateLabel, FBitsLabel, FLevelLabel, FApeLabel, FDsdLabel, FPlaceLabel, FFolderText, FSubLabel: TAuLabel;
    FRate, FBits, FLevel, FApe, FDsd, FPlace: TAuCombo;
    FSubName: TAuEdit;
    FChoose, FStart: TAuButton;
    FClip, FTags, FStereo: TAuSwitch;
    FDsdGainLabel, FExistsLabel, FQualityLabel, FThreadsLabel: TAuLabel;
    FDsdGain, FExists, FQuality, FThreads: TAuCombo;
    FFolder: string;
    FRunning: Boolean;
    FSetting: Boolean;             // the program sets the controls: nobody chose anything
    FOnStart, FOnCancel, FOnChange: TNotifyEvent;
    function NewLabel(const ACaption: string): TAuLabel;
    function NewCombo(const AItems: array of string): TAuCombo;
    function NewSwitch(const ACaption: string): TAuSwitch;
    procedure FillBits;
    procedure Changed(Sender: TObject);
    procedure TabChanged(Sender: TObject);
    procedure FormatChanged(Sender: TObject);
    procedure PlaceChanged(Sender: TObject);
    procedure ChooseClick(Sender: TObject);
    procedure StartClick(Sender: TObject);
    procedure PaneResize(Sender: TObject);
    procedure SetRunning(V: Boolean);
    procedure SetFolder(const V: string);
    function Target: TConvertTarget;
  public
    constructor Create(AOwner: TComponent); override;
    procedure Layout;
    { the settings as they stand; False with AWhy when they cannot be used yet }
    function JobSettings(out ASettings: TJobSettings; out AWhy: string): Boolean;
    procedure LoadFrom(AIni: TCustomIniFile);
    procedure SaveTo(AIni: TCustomIniFile);
    { for pictures of the window: a format (0 FLAC .. 3 DSF), the Options tab
      or the Format tab, and '' or a folder for "All in one folder" }
    procedure ShowAs(AFormat: Integer; AOptions: Boolean; const AFolder: string);
    { asks for the folder of "All in one folder"; False when none was chosen }
    function ChooseFolder: Boolean;
    { the height the longer tab needs, with the Start button (unscaled) }
    function NeededHeight: Integer;
    property Running: Boolean read FRunning write SetRunning;
    property Folder: string read FFolder write SetFolder;
    property StartButton: TAuButton read FStart;
    property OnStart: TNotifyEvent read FOnStart write FOnStart;
    property OnCancel: TNotifyEvent read FOnCancel write FOnCancel;
    { a setting was changed by the person }
    property OnChange: TNotifyEvent read FOnChange write FOnChange;
  end;

const
  { the rates the boxes offer, after "Same as original file" }
  PANE_RATES: array[0..7] of Integer = (44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000);
  PANE_DSD: array[0..3] of Integer = (64, 128, 256, 512);
  { the choices of "Save the new files", as they are stored }
  PLACE_BESIDE = 0;
  PLACE_FOLDER = 1;
  PLACE_SUB = 2;

implementation

uses
  AuFolderPicker;

const
  SEC = 'Convert';
  PAD = 16;
  GAP = 6;
  ROW_GAP = 12;
  LABEL_H = 20;
  BOX_H = 32;
  SWITCH_H = 28;
  FOOT_H = 68;
  BTN_H = 40;
  SCROLL_ROOM = 12;
  TAB_FORMAT = 0;
  TAB_OPTIONS = 1;
  { stored by position: a new format goes at the end }
  FORMATS: array[0..4] of TConvertTarget = (ctFlac, ctWav, ctAiff, ctDsf, ctApe);
  APE_LEVELS: array[0..3] of Integer = (APE_LEVEL_FAST, APE_LEVEL_NORMAL, APE_LEVEL_HIGH, APE_LEVEL_EXTRA_HIGH);
  APE_STANDARD = 1;
  DSD_GAINS: array[0..2] of Integer = (0, 3, 6);

function RateText(ARate: Integer): string;
begin
  if ARate mod 1000 = 0 then Result := Format('%d kHz', [ARate div 1000])
  else Result := FormatFloat('0.0', ARate / 1000, DefaultFormatSettings) + ' kHz';
end;

{ TConvertSettingsPane }

constructor TConvertSettingsPane.Create(AOwner: TComponent);
var
  Items: array of string;
  I: Integer;
begin
  inherited Create(AOwner);
  BackRole := crBg;
  BorderSides := 0;
  TabStop := False;

  { the Start button stays at the foot, whatever the column shows }
  FFoot := TAuPanel.Create(Self);
  FFoot.Parent := Self;
  FFoot.Align := alBottom;
  FFoot.Height := S(FOOT_H);
  FFoot.BackRole := crBg;
  FFoot.BorderSides := 0;
  FFoot.TabStop := False;
  FStart := TAuButton.Create(Self);
  FStart.Parent := FFoot;
  FStart.Kind := bkPrimary;
  FStart.Caption := 'Start';
  FStart.Icon := icPlay;
  FStart.Hint := 'Convert the files of the list.';
  FStart.ShowHint := True;
  FStart.OnClick := @StartClick;

  FScroll := TAuScrollBox.Create(Self);
  FScroll.Parent := Self;
  FScroll.Align := alClient;
  FScroll.BackRole := crBg;

  FTabs := TAuSegmented.Create(Self);
  FTabs.Parent := FScroll.Content;
  FTabs.SetItems(['Format', 'Options']);
  FTabs.ItemIndex := TAB_FORMAT;
  FTabs.OnChange := @TabChanged;

  { ---- Format ---- }
  FFormatLabel := NewLabel('Convert to');
  FFormat := TAuSegmented.Create(Self);
  FFormat.Parent := FScroll.Content;
  FFormat.SetItems(['FLAC', 'WAV', 'AIFF', 'DSF', 'APE']);
  FFormat.ItemIndex := 0;
  FFormat.OnChange := @FormatChanged;

  Items := nil;
  SetLength(Items, Length(PANE_RATES) + 1);
  Items[0] := 'Same as original file';
  for I := 0 to High(PANE_RATES) do Items[I + 1] := RateText(PANE_RATES[I]);
  FRateLabel := NewLabel('Sample rate');
  FRate := NewCombo(Items);
  FBitsLabel := NewLabel('Bit depth');
  FBits := NewCombo(['Same as original file']);
  FLevelLabel := NewLabel('FLAC compression');
  FLevel := NewCombo(['0 (fastest)', '1', '2', '3', '4', '5 (standard)', '6', '7', '8 (smallest)']);
  FLevel.ItemIndex := FLAC_LEVEL_DEFAULT;
  FLevel.Hint := 'Only the size and the time change; the sound is the same at every level.';
  FApeLabel := NewLabel('APE compression');
  FApe := NewCombo(['Fast', 'Normal (standard)', 'High', 'Extra high (smallest)']);
  FApe.ItemIndex := APE_STANDARD;
  FApe.Hint := 'Only the size and the time change; the sound is the same at every level.';
  FDsdLabel := NewLabel('DSD rate');
  FDsd := NewCombo(['Same as original file (PCM: DSD64)', 'DSD64', 'DSD128', 'DSD256', 'DSD512']);

  FPlaceLabel := NewLabel('Save the new files');
  { stored by position: a new choice goes at the end }
  FPlace := NewCombo(['In the same folder as the original', 'All in one folder', 'In a sub folder next to the original']);
  FPlace.OnChange := @PlaceChanged;
  FFolderText := NewLabel('');
  FFolderText.TextRole := crTextDim;
  FChoose := TAuButton.Create(Self);
  FChoose.Parent := FScroll.Content;
  FChoose.Caption := 'Choose...';
  FChoose.Icon := icFolder;
  FChoose.Hint := 'Choose the folder for the new files. Sub folders of the files are kept below it.';
  FChoose.ShowHint := True;
  FChoose.OnClick := @ChooseClick;
  FSubLabel := NewLabel('Name of the sub folder');
  FSubName := TAuEdit.Create(Self);
  FSubName.Parent := FScroll.Content;
  FSubName.Text := DEFAULT_SUB_FOLDER;
  FSubName.Placeholder := DEFAULT_SUB_FOLDER;
  FSubName.Hint := 'The sub folder is made in the folder of each original file.';
  FSubName.ShowHint := True;
  FSubName.OnChange := @Changed;

  { ---- Options ---- }
  FClip := NewSwitch('Prevent clipping');
  FClip.Hint := 'A file that would go above full scale is made again, lowered by what it needs.';
  FTags := NewSwitch('Copy tags and pictures');
  FStereo := NewSwitch('Mix more channels to stereo');
  FStereo.Hint := 'Off: files with more than two channels keep them where nothing is resampled.';
  FDsdGainLabel := NewLabel('Level of DSD files as PCM');
  FDsdGain := NewCombo(['0 dB', '+3 dB', '+6 dB (usual)']);
  FExistsLabel := NewLabel('If a file with the new name exists');
  FExists := NewCombo(['Skip this file', 'Replace the existing file', 'Add a number to the new name']);
  FExists.Hint := 'The original files are never replaced: a new file that would take an original''s name gets a number.';
  FQualityLabel := NewLabel('Resampler quality');
  FQuality := NewCombo(['Ultra high (32-bit precision)', 'Very high (28-bit precision)', 'High (24-bit precision)',
    'Medium (20-bit precision)', 'Standard (16-bit precision)']);
  FThreadsLabel := NewLabel('Files converted at the same time');
  SetLength(Items, MAX_JOB_THREADS + 1);
  Items[0] := Format('Automatic (%d)', [DefaultJobThreads]);
  for I := 1 to MAX_JOB_THREADS do Items[I] := IntToStr(I);
  FThreads := NewCombo(Items);
  FThreads.Hint := 'More is faster, but the PC is busier.';

  { the standard settings }
  FClip.Checked := True;
  FTags.Checked := True;
  FDsdGain.ItemIndex := 2;
  FQuality.ItemIndex := DefaultResamplerConfig.Quality;
  FillBits;

  OnResize := @PaneResize;
end;

function TConvertSettingsPane.NewLabel(const ACaption: string): TAuLabel;
begin
  Result := TAuLabel.Create(Self);
  Result.Parent := FScroll.Content;
  Result.Caption := ACaption;
  Result.FontSize := 12;
  Result.TextRole := crTextDim;
end;

function TConvertSettingsPane.NewCombo(const AItems: array of string): TAuCombo;
var
  I: Integer;
begin
  Result := TAuCombo.Create(Self);
  Result.Parent := FScroll.Content;
  for I := 0 to High(AItems) do Result.Items.Add(AItems[I]);
  Result.ItemIndex := 0;
  Result.ShowHint := True;
  Result.OnChange := @Changed;
end;

function TConvertSettingsPane.NewSwitch(const ACaption: string): TAuSwitch;
begin
  Result := TAuSwitch.Create(Self);
  Result.Parent := FScroll.Content;
  Result.Caption := ACaption;
  Result.ShowHint := True;
  Result.OnChange := @Changed;
end;

function TConvertSettingsPane.Target: TConvertTarget;
begin
  Result := FORMATS[EnsureRange(FFormat.ItemIndex, 0, High(FORMATS))];
end;

{ FLAC and APE hold 16 or 24 bits; WAV and AIFF also 32 }
procedure TConvertSettingsPane.FillBits;
var
  Was: Integer;
begin
  Was := FBits.ItemIndex;
  FBits.Items.Clear;
  if Target in [ctFlac, ctApe] then
  begin
    FBits.Items.Add('Same as original file');
    FBits.Items.Add('16 bit');
    FBits.Items.Add('24 bit');
    if Target = ctFlac then FBits.Hint := 'FLAC holds 16 or 24 bit: a 32-bit file becomes 24 bit.'
    else FBits.Hint := 'APE holds 16 or 24 bit here: a 32-bit file becomes 24 bit.';
  end
  else
  begin
    FBits.Hint := '';
    FBits.Items.Add('Same as original file');
    FBits.Items.Add('16 bit');
    FBits.Items.Add('24 bit');
    FBits.Items.Add('32 bit');
  end;
  if (Was < 0) or (Was >= FBits.Items.Count) then Was := 0;
  FBits.ItemIndex := -1;
  FBits.ItemIndex := Was;
end;

procedure TConvertSettingsPane.Changed(Sender: TObject);
begin
  if FSetting then Exit;
  if Assigned(FOnChange) then FOnChange(Self);
end;

procedure TConvertSettingsPane.TabChanged(Sender: TObject);
begin
  if FSetting then Exit;
  Layout;
  FScroll.ScrollTo(0);
end;

procedure TConvertSettingsPane.FormatChanged(Sender: TObject);
begin
  if FSetting then Exit;
  FillBits;
  Layout;
  Changed(Sender);
end;

procedure TConvertSettingsPane.PlaceChanged(Sender: TObject);
begin
  { a box that the program sets tells of it like one a person changed: only
    a person is asked for the folder }
  if FSetting then Exit;
  if (FPlace.ItemIndex = PLACE_FOLDER) and (FFolder = '') then
    if not ChooseFolder then FPlace.ItemIndex := PLACE_BESIDE;
  Layout;
  Changed(Sender);
end;

procedure TConvertSettingsPane.ChooseClick(Sender: TObject);
begin
  if ChooseFolder then Changed(Sender);
end;

function TConvertSettingsPane.ChooseFolder: Boolean;
var
  Dir: string;
begin
  Dir := FFolder;
  Result := AuPickFolder('Folder for the new files', Dir);
  if Result then Folder := IncludeTrailingPathDelimiter(Dir);
end;

procedure TConvertSettingsPane.SetFolder(const V: string);
begin
  FFolder := V;
  if FFolder = '' then FFolderText.Caption := 'No folder chosen'
  else FFolderText.Caption := ExcludeTrailingPathDelimiter(FFolder);
  FFolderText.Hint := FFolderText.Caption;
  FFolderText.ShowHint := True;
end;

procedure TConvertSettingsPane.StartClick(Sender: TObject);
begin
  if FRunning then
  begin
    if Assigned(FOnCancel) then FOnCancel(Self);
  end
  else if Assigned(FOnStart) then FOnStart(Self);
end;

procedure TConvertSettingsPane.SetRunning(V: Boolean);
var
  I: Integer;
begin
  FRunning := V;
  if V then
  begin
    FStart.Caption := 'Cancel';
    FStart.Icon := icClose;
    FStart.Kind := bkNormal;
    FStart.Hint := 'Stop. Files that are done stay; the one being written is taken away.';
  end
  else
  begin
    FStart.Caption := 'Start';
    FStart.Icon := icPlay;
    FStart.Kind := bkPrimary;
    FStart.Hint := 'Convert the files of the list.';
  end;
  FStart.Invalidate;
  { the settings stay as the job was started with; the tabs can still be looked at }
  for I := 0 to FScroll.Content.ControlCount - 1 do
    if FScroll.Content.Controls[I] <> FTabs then
      FScroll.Content.Controls[I].Enabled := not V;
end;

procedure TConvertSettingsPane.PaneResize(Sender: TObject);
begin
  Layout;
end;

function TConvertSettingsPane.NeededHeight: Integer;
begin
  { the Options tab: the tabs, three switches, four boxes with their names }
  Result := 4 + BOX_H + ROW_GAP + 3 * (SWITCH_H + GAP + 2) + ROW_GAP +
    4 * (LABEL_H + 2 + BOX_H + ROW_GAP) + FOOT_H;
end;

procedure TConvertSettingsPane.Layout;
var
  Y, W, X: Integer;

  procedure Put(C: TControl; H: Integer; AAfter: Integer);
  begin
    if not C.Visible then Exit;
    C.SetBounds(X, Y, W, S(H));
    Inc(Y, S(H) + S(AAfter));
  end;

  procedure Pair(L: TAuLabel; C: TControl; AOn: Boolean);
  begin
    L.Visible := AOn;
    C.Visible := AOn;
    Put(L, LABEL_H, 2);
    Put(C, BOX_H, ROW_GAP);
  end;

  procedure Single(C: TControl; AOn: Boolean; AAfter: Integer);
  begin
    C.Visible := AOn;
    Put(C, SWITCH_H, AAfter);
  end;

var
  Fmt, Opt, Pcm, InFolder, InSub: Boolean;
  BW: Integer;
begin
  if FScroll = nil then Exit;
  X := S(PAD);
  { room at the right for the scroll bar }
  W := Math.Max(S(120), FScroll.Content.Width - S(PAD) - S(PAD + SCROLL_ROOM));
  Y := S(4);
  Fmt := FTabs.ItemIndex = TAB_FORMAT;
  Opt := not Fmt;
  Pcm := Target <> ctDsf;
  InFolder := Fmt and (FPlace.ItemIndex = PLACE_FOLDER);
  InSub := Fmt and (FPlace.ItemIndex = PLACE_SUB);

  FTabs.SetBounds(X, Y, W, S(BOX_H));
  Inc(Y, S(BOX_H) + S(ROW_GAP));

  Pair(FFormatLabel, FFormat, Fmt);
  Pair(FRateLabel, FRate, Fmt and Pcm);
  Pair(FBitsLabel, FBits, Fmt and Pcm);
  Pair(FLevelLabel, FLevel, Fmt and (Target = ctFlac));
  Pair(FApeLabel, FApe, Fmt and (Target = ctApe));
  Pair(FDsdLabel, FDsd, Fmt and not Pcm);

  FPlaceLabel.Visible := Fmt;
  FPlace.Visible := Fmt;
  Put(FPlaceLabel, LABEL_H, 2);
  if InFolder or InSub then Put(FPlace, BOX_H, GAP) else Put(FPlace, BOX_H, ROW_GAP);
  FFolderText.Visible := InFolder;
  FChoose.Visible := InFolder;
  if InFolder then
  begin
    BW := Math.Max(S(100), FChoose.PreferredWidth);
    FFolderText.SetBounds(X, Y + S(6), W - BW - S(GAP), S(LABEL_H));
    FChoose.SetBounds(X + W - BW, Y, BW, S(BOX_H));
    Inc(Y, S(BOX_H) + S(ROW_GAP));
  end;
  FSubLabel.Visible := InSub;
  FSubName.Visible := InSub;
  Put(FSubLabel, LABEL_H, 2);
  Put(FSubName, BOX_H, ROW_GAP);

  Single(FClip, Opt, GAP + 2);
  Single(FTags, Opt, GAP + 2);
  Single(FStereo, Opt, ROW_GAP);
  Pair(FDsdGainLabel, FDsdGain, Opt);
  Pair(FExistsLabel, FExists, Opt);
  Pair(FQualityLabel, FQuality, Opt);
  Pair(FThreadsLabel, FThreads, Opt);

  FScroll.ContentHeight := Y;
  FScroll.Relayout;

  FStart.SetBounds(S(PAD), (FFoot.Height - S(BTN_H)) div 2, Math.Max(S(120), FFoot.Width - S(PAD) * 2), S(BTN_H));
end;

procedure TConvertSettingsPane.ShowAs(AFormat: Integer; AOptions: Boolean; const AFolder: string);
begin
  FSetting := True;
  try
    FFormat.ItemIndex := EnsureRange(AFormat, 0, High(FORMATS));
    FillBits;
    if AOptions then FTabs.ItemIndex := TAB_OPTIONS else FTabs.ItemIndex := TAB_FORMAT;
    if AFolder <> '' then
    begin
      Folder := IncludeTrailingPathDelimiter(AFolder);
      FPlace.ItemIndex := PLACE_FOLDER;
    end;
  finally
    FSetting := False;
  end;
  Layout;
end;

function TConvertSettingsPane.JobSettings(out ASettings: TJobSettings; out AWhy: string): Boolean;
var
  O: TConvertOptions;
begin
  AWhy := '';
  ASettings := DefaultJobSettings;
  O := ASettings.Options;
  O.Target := Target;
  O.SampleRate := 0;
  if FRate.ItemIndex > 0 then O.SampleRate := PANE_RATES[FRate.ItemIndex - 1];
  O.Bits := 0;
  case FBits.ItemIndex of
    1: O.Bits := 16;
    2: O.Bits := 24;
    3: O.Bits := 32;
  end;
  O.FlacLevel := EnsureRange(FLevel.ItemIndex, 0, 8);
  O.ApeLevel := APE_LEVELS[EnsureRange(FApe.ItemIndex, 0, High(APE_LEVELS))];
  O.DsdRate := 0;
  if FDsd.ItemIndex > 0 then O.DsdRate := PANE_DSD[FDsd.ItemIndex - 1];
  O.PreventClipping := FClip.Checked;
  O.CopyTags := FTags.Checked;
  O.Stereo := FStereo.Checked;
  O.DsdGainDB := DSD_GAINS[EnsureRange(FDsdGain.ItemIndex, 0, High(DSD_GAINS))];
  O.IfExists := TIfExists(EnsureRange(FExists.ItemIndex, 0, Ord(High(TIfExists))));
  O.Resampler.Quality := EnsureRange(FQuality.ItemIndex, 0, 4);
  ASettings.Options := O;
  ASettings.Threads := FThreads.ItemIndex;
  case FPlace.ItemIndex of
    PLACE_FOLDER:
      begin
        ASettings.Place := opFolder;
        ASettings.Folder := FFolder;
        if FFolder = '' then AWhy := 'Choose the folder for the new files first.';
      end;
    PLACE_SUB:
      begin
        ASettings.Place := opSubFolder;
        ASettings.SubFolder := CleanFolderName(FSubName.Text);
      end;
  else
    ASettings.Place := opBeside;
  end;
  Result := AWhy = '';
end;

procedure TConvertSettingsPane.LoadFrom(AIni: TCustomIniFile);

  procedure Pick(C: TAuCombo; const AKey: string; ADefault: Integer);
  var
    V: Integer;
  begin
    V := AIni.ReadInteger(SEC, AKey, ADefault);
    if (V < 0) or (V >= C.Items.Count) then V := ADefault;
    C.ItemIndex := V;
  end;

var
  F: Integer;
begin
  FSetting := True;
  try
  F := AIni.ReadInteger(SEC, 'Format', 0);
  if (F < 0) or (F > High(FORMATS)) then F := 0;
  FFormat.ItemIndex := F;
  FillBits;
  Pick(FRate, 'Rate', 0);
  Pick(FBits, 'Bits', 0);
  Pick(FLevel, 'FlacLevel', FLAC_LEVEL_DEFAULT);
  Pick(FApe, 'ApeLevel', APE_STANDARD);
  Pick(FDsd, 'DsdRate', 0);
  Folder := AIni.ReadString(SEC, 'Folder', '');
  Pick(FPlace, 'Place', PLACE_BESIDE);
  if (FPlace.ItemIndex = PLACE_FOLDER) and (FFolder = '') then FPlace.ItemIndex := PLACE_BESIDE;
  FSubName.Text := CleanFolderName(AIni.ReadString(SEC, 'SubFolder', DEFAULT_SUB_FOLDER));
  FClip.Checked := AIni.ReadBool(SEC, 'PreventClipping', True);
  FTags.Checked := AIni.ReadBool(SEC, 'CopyTags', True);
  FStereo.Checked := AIni.ReadBool(SEC, 'Stereo', False);
  Pick(FDsdGain, 'DsdGain', 2);
  Pick(FExists, 'IfExists', 0);
  Pick(FQuality, 'Quality', DefaultResamplerConfig.Quality);
  Pick(FThreads, 'Threads', 0);
  finally
    FSetting := False;
  end;
  Layout;
end;

procedure TConvertSettingsPane.SaveTo(AIni: TCustomIniFile);
begin
  AIni.WriteInteger(SEC, 'Format', FFormat.ItemIndex);
  AIni.WriteInteger(SEC, 'Rate', FRate.ItemIndex);
  AIni.WriteInteger(SEC, 'Bits', FBits.ItemIndex);
  AIni.WriteInteger(SEC, 'FlacLevel', FLevel.ItemIndex);
  AIni.WriteInteger(SEC, 'ApeLevel', FApe.ItemIndex);
  AIni.WriteInteger(SEC, 'DsdRate', FDsd.ItemIndex);
  AIni.WriteInteger(SEC, 'Place', FPlace.ItemIndex);
  AIni.WriteString(SEC, 'Folder', FFolder);
  AIni.WriteString(SEC, 'SubFolder', CleanFolderName(FSubName.Text));
  AIni.WriteBool(SEC, 'PreventClipping', FClip.Checked);
  AIni.WriteBool(SEC, 'CopyTags', FTags.Checked);
  AIni.WriteBool(SEC, 'Stereo', FStereo.Checked);
  AIni.WriteInteger(SEC, 'DsdGain', FDsdGain.ItemIndex);
  AIni.WriteInteger(SEC, 'IfExists', FExists.ItemIndex);
  AIni.WriteInteger(SEC, 'Quality', FQuality.ItemIndex);
  AIni.WriteInteger(SEC, 'Threads', FThreads.ItemIndex);
end;

end.
