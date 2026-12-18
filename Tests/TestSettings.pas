unit TestSettings;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestSettings
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Last.fm key file (uSettingsManager.ReadLastFmKeyFile): the key is the
  first line that is not empty and not a comment; a byte order mark, spaces
  and line ends around it are ignored; anything that is not 16 to 64 letters
  and digits, a missing file and an oversized file give no key.
  Only files in a temporary folder are used.

  A remembered window position (uSettingsManager.FitWindowToWorkAreas) with
  made-up monitor layouts: a window inside a work area is left alone; one
  that hangs over an edge, lies in a corner no monitor shows, or was on a
  monitor that is gone comes wholly onto the monitor it covers most or the
  nearest one; a window larger than the work area is made as small as it.

  The settings as a first start has them (DefaultData), and what "Reset this
  page" of Preferences puts back: the settings of that page and no others,
  never the output device, the volume lock or the Last.fm key.

  The settings file in a temporary folder: a save that fails, a file cut
  off, held by another program or written by another version, the save of
  a change once it has come to rest; and the question of Scan now in
  Preferences before a folder leaves the library.
  =============================================================================}

interface

uses
  Classes, SysUtils, IniFiles, Forms, fpcunit, testregistry, uSettingsManager, uTonePresets, uEqStore, uLibraryManager, AuForms,
  AuPrefs, TestHelpers;

type
  TTestLastFmKeyFile = class(TTestCase)
  private
    FDir: string;
    function KeyOf(const AContent: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure APlainKeyIsRead;
    procedure SpacesLineEndsAndTheByteOrderMarkAreIgnored;
    procedure CommentsAndEmptyLinesAreSkipped;
    procedure OnlyTheFirstLineCounts;
    procedure WhatIsNoKeyGivesNone;
    procedure AMissingFileGivesNone;
    procedure AnOversizedFileGivesNone;
    procedure ASettingsFileInUseIsNotReplacedByItsBackup;
  end;

  { What a save of the settings file answers when the file cannot be replaced }
  TTestSettingsStore = class(TTestCase)
  private
    FDir: string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ASaveThatFailsSaysSoAndWhy;
    procedure TheFileIsReadAgainAfterWaitingForAnotherCopy;
    procedure ACutOffFileLosesToItsBackup;
    procedure AFailedSaveIsNotWrittenInPlaceAtTheEnd;
    procedure ASaveKeepsWhatThisVersionDoesNotKnow;
    procedure ASettingsFileInUseAtTheStartIsNotAnError;
    procedure AValueOfALaterBuildIsKeptAsItWasRead;
    procedure AFileOfAnEarlierVersionGetsItsBuildKeyFirst;
    procedure AChangeIsSavedOnceItHasSettled;
    procedure TheSilenceAtANewRateIsStoredAndChecked;
    procedure TheSecondLanguageIsStoredAndChecked;
    procedure TheSoundChoicesAreStoredAndChecked;
  end;

  { Scan now in Preferences > Library applies the folder list at once: a
    folder that would leave the library that way is asked about first }
  TTestPrefsFolders = class(TTestCase)
  private
    FDir: string;
    FLib: TLibraryManager;
    FScans: Integer;
    procedure TakeFolders(AFolders: TStrings; FullRebuild: Boolean);
    function StoredFolders: string;
    procedure ClickScanWith(const AFolders: array of string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure WhichFoldersAListTakesOut;
    procedure ScanAsksBeforeAFolderLeavesTheLibrary;
  end;

  { A setting that is changed elsewhere while Preferences is open }
  TTestPrefsOpen = class(TTestCase)
  private
    FKept: TAppSettingsData;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheResampleAnswerSurvivesOkOfAnOpenDialog;
  end;

  { The tabs of a page of Preferences: one tab's rows at a time, and the
    "Related settings" buttons that lead to a tab }
  TTestPrefsTabs = class(TTestCase)
  private
    FKept: TAppSettingsData;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure APageShowsTheRowsOfOneTab;
    procedure EveryTabHasAnIdOfItsOwn;
    procedure EveryLinkLeadsToAPageAndATabThatAreThere;
    procedure ALinkToATabShowsThatTab;
    procedure TheTabsShownAreRememberedWhileTheProgramRuns;
    procedure TheDialogCanBeMadeWithATabShown;
  end;
  TTestWindowFit = class(TTestCase)
  private
    function Fit(const AAreas: array of TRect; L, T, W, H: Integer): string;
  published
    procedure AWindowInsideIsLeftAlone;
    procedure AWindowOverAnEdgeComesBack;
    procedure AWindowOfAMonitorThatIsGoneGoesToTheNearest;
    procedure ACornerNoMonitorShowsIsNoPlace;
    procedure AWindowLargerThanTheScreenIsMadeToFit;
    procedure AMonitorLeftOfThePrimaryHasNegativePositions;
    procedure WithoutMonitorsNothingChanges;
  end;

  TTestSettingsDefaults = class(TTestCase)
  private
    FKept: TAppSettingsData;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheDefaultsAreThoseOfAFirstStart;
    procedure AskingForTheDefaultsChangesNothing;
    procedure AResetTouchesOnlyItsPage;
    procedure AResetKeepsDeviceVolumeLockAndKey;
    procedure TheShortcutsPageHasNothingToReset;
    procedure EveryPageHasItsTopicInTheHelp;
  end;

implementation

{ ---- TTestSettingsDefaults ---- }

procedure TTestSettingsDefaults.SetUp;
begin
  FKept := AppSettings.Data;
end;

procedure TTestSettingsDefaults.TearDown;
begin
  AppSettings.Data := FKept;
end;

procedure TTestSettingsDefaults.TheDefaultsAreThoseOfAFirstStart;
var
  D: TAppSettingsData;
begin
  D := AppSettings.DefaultData;
  AssertFalse('No check for updates at start', D.CheckUpdatesAtStart);
  AssertEquals('Nothing skipped', '', D.SkippedVersion);
  AssertTrue('Work headings on', D.WorkHeadings);
  AssertFalse('Composers group off', D.ShowLibComposer);
  AssertEquals('The plain album', '%album%', D.DefaultHeaderFormat);
  AssertEquals('The plain title', '%title%', D.DefaultTrackFormat);
  AssertEquals('PCM buffer', 250, D.Audio.PCMBufferMs);
  AssertEquals('No silence at a new sample rate', 0, D.Audio.StartSilenceMs);
  AssertEquals('DSD buffer', 500, D.Audio.DSDBufferMs);
  AssertTrue('Automatic headroom', D.Audio.AutoHeadroom);
  AssertFalse('Volume not locked', D.Audio.VolumeLocked);
end;

procedure TTestSettingsDefaults.AskingForTheDefaultsChangesNothing;
var
  D: TAppSettingsData;
begin
  AppSettings.Data.CheckUpdatesAtStart := True;
  AppSettings.Data.Audio.PCMBufferMs := 1000;
  AppSettings.Data.DefaultHeaderFormat := '[%year% • ]%album%';
  D := AppSettings.DefaultData;
  AssertFalse('The defaults', D.CheckUpdatesAtStart);
  AssertTrue('The settings in use are as they were', AppSettings.Data.CheckUpdatesAtStart);
  AssertEquals(1000, AppSettings.Data.Audio.PCMBufferMs);
  AssertEquals('[%year% • ]%album%', AppSettings.Data.DefaultHeaderFormat);
end;

procedure TTestSettingsDefaults.AResetTouchesOnlyItsPage;
var
  Def, D: TAppSettingsData;
begin
  Def := AppSettings.DefaultData;
  D := Def;
  D.Audio.ResamplePCM := not Def.Audio.ResamplePCM;
  D.Audio.ResampleQuality := Def.Audio.ResampleQuality + 1;
  D.Audio.PCMBufferMs := 1000;
  D.Audio.StartSilenceMs := 500;
  D.Audio.DSDBufferMs := 1000;
  D.CheckUpdatesAtStart := True;
  D.ArtistInfoLanguage := 'nl';
  D.RemoteEnabled := True;
  D.RemotePort := 9000;
  D.ShowLibComposer := True;
  D.DefaultHeaderFormat := '[%year% • ]%album%';
  CopyPageDefaults(PREFS_RESAMPLER, Def, D);
  AssertEquals('The resampler is back', Def.Audio.ResamplePCM, D.Audio.ResamplePCM);
  AssertEquals(Def.Audio.ResampleQuality, D.Audio.ResampleQuality);
  AssertEquals('The Output page is untouched', 1000, D.Audio.PCMBufferMs);
  AssertEquals('Its silence too', 500, D.Audio.StartSilenceMs);
  AssertEquals('The DSD page', 1000, D.Audio.DSDBufferMs);
  AssertTrue('The Network page', D.CheckUpdatesAtStart);
  AssertEquals('nl', D.ArtistInfoLanguage);
  CopyPageDefaults(PREFS_NETWORK, Def, D);
  AssertEquals('The second language is back on automatic', 'auto', D.ArtistInfoLanguage);
  AssertFalse(D.CheckUpdatesAtStart);
  D.CheckUpdatesAtStart := True;
  AssertTrue('The Appearance page', D.ShowLibComposer);
  AssertEquals('The Playlists page', '[%year% • ]%album%', D.DefaultHeaderFormat);
  CopyPageDefaults(PREFS_OUTPUT, Def, D);
  AssertEquals('Now the PCM buffer', Def.Audio.PCMBufferMs, D.Audio.PCMBufferMs);
  AssertEquals('And the silence at a new sample rate', 0, D.Audio.StartSilenceMs);
  AssertEquals('Not the DSD buffer', 1000, D.Audio.DSDBufferMs);
  CopyPageDefaults(PREFS_DSD, Def, D);
  AssertEquals(Def.Audio.DSDBufferMs, D.Audio.DSDBufferMs);
  CopyPageDefaults(PREFS_SYSTEM, Def, D);
  AssertTrue('Not with the System page', D.CheckUpdatesAtStart);
  AssertFalse('The remote control is off unless it is switched on', Def.RemoteEnabled);
  AssertTrue('Not with the System page either', D.RemoteEnabled);
  CopyPageDefaults(PREFS_NETWORK, Def, D);
  AssertFalse(D.CheckUpdatesAtStart);
  AssertTrue('Not with the Network page: the remote control has its own', D.RemoteEnabled);
  CopyPageDefaults(PREFS_REMOTE, Def, D);
  AssertFalse('The remote control', D.RemoteEnabled);
  AssertEquals('Its port', Def.RemotePort, D.RemotePort);
  CopyPageDefaults(PREFS_APPEARANCE, Def, D);
  AssertTrue('Not with the Appearance page: the main window has its own', D.ShowLibComposer);
  CopyPageDefaults(PREFS_MAINWINDOW, Def, D);
  AssertFalse(D.ShowLibComposer);
  CopyPageDefaults(PREFS_PLAYLISTS, Def, D);
  AssertEquals(Def.DefaultHeaderFormat, D.DefaultHeaderFormat);
end;

procedure TTestSettingsDefaults.AResetKeepsDeviceVolumeLockAndKey;
var
  Def, D: TAppSettingsData;
  P: Integer;
begin
  Def := AppSettings.DefaultData;
  D := Def;
  D.OutputApi := 1;
  D.WasapiDeviceID := 'a device';
  D.AsioDriverID := 'a driver';
  D.Audio.VolumeLocked := not Def.Audio.VolumeLocked;
  D.LastFmApiKey := 'a key';
  D.RemoteCode := '135790';
  D.RemoteDevices := 'a device line';
  for P := PREFS_LIBRARY to PREFS_SHORTCUTS do CopyPageDefaults(P, Def, D);
  AssertEquals('The code of the remote control', '135790', D.RemoteCode);
  AssertEquals('Its devices', 'a device line', D.RemoteDevices);
  AssertEquals('The output interface', 1, D.OutputApi);
  AssertEquals('The device', 'a device', D.WasapiDeviceID);
  AssertEquals('The driver', 'a driver', D.AsioDriverID);
  AssertTrue('The volume lock', D.Audio.VolumeLocked <> Def.Audio.VolumeLocked);
  AssertEquals('The Last.fm key', 'a key', D.LastFmApiKey);
end;

procedure TTestSettingsDefaults.TheShortcutsPageHasNothingToReset;
var
  P: Integer;
begin
  for P := PREFS_LIBRARY to PREFS_REMOTE do AssertTrue(PageHasSettings(P));
  AssertFalse(PageHasSettings(PREFS_SHORTCUTS));
  AssertFalse(PageHasSettings(-1));
end;

{ the help button of Preferences and F1 open the help at a heading named
  by PrefsPageTopic: each page's heading must be in the help text as it is }
procedure TTestSettingsDefaults.EveryPageHasItsTopicInTheHelp;
var
  Help: TStringList;
  P: Integer;
begin
  Help := TStringList.Create;
  try
    { the test program is in Tests\lib\<target>, the help text in help }
    Help.LoadFromFile(ExpandFileName(ExtractFilePath(ParamStr(0)) + '..\..\..\help\AulumicNS_help.md'));
    for P := 0 to PREFS_PAGE_COUNT - 1 do
      AssertTrue('the help has no heading ' + PrefsPageTopic(P), Help.IndexOf('## ' + PrefsPageTopic(P)) >= 0);
    AssertEquals('1. Library page', PrefsPageTopic(PREFS_LIBRARY));
    AssertEquals('3. Main window page', PrefsPageTopic(PREFS_MAINWINDOW));
    AssertEquals('11. Remote control page', PrefsPageTopic(PREFS_REMOTE));
    AssertEquals('12. Shortcuts page', PrefsPageTopic(PREFS_SHORTCUTS));
  finally
    Help.Free;
  end;
end;

const
  SAMPLE_KEY = '0123456789abcdef0123456789ABCDEF';

procedure TTestLastFmKeyFile.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestLastFmKeyFile.TearDown;
begin
  RemoveTestDir(FDir);
end;

function TTestLastFmKeyFile.KeyOf(const AContent: string): string;
var
  B: TBytes;
begin
  B := nil;
  SetLength(B, Length(AContent));
  if Length(AContent) > 0 then Move(AContent[1], B[0], Length(AContent));
  WriteFileBytes(FDir + 'LastFmKey.txt', B);
  Result := ReadLastFmKeyFile(FDir + 'LastFmKey.txt');
end;

procedure TTestLastFmKeyFile.APlainKeyIsRead;
begin
  AssertEquals(SAMPLE_KEY, KeyOf(SAMPLE_KEY));
end;

procedure TTestLastFmKeyFile.SpacesLineEndsAndTheByteOrderMarkAreIgnored;
begin
  AssertEquals('line end', SAMPLE_KEY, KeyOf(SAMPLE_KEY + #13#10));
  AssertEquals('spaces', SAMPLE_KEY, KeyOf('  ' + SAMPLE_KEY + '  ' + #10));
  AssertEquals('byte order mark', SAMPLE_KEY, KeyOf(#$EF#$BB#$BF + SAMPLE_KEY + #13#10));
end;

procedure TTestLastFmKeyFile.CommentsAndEmptyLinesAreSkipped;
begin
  AssertEquals(SAMPLE_KEY, KeyOf('# the Last.fm API key' + #13#10 + #13#10 + '; another note' + #13#10 +
    SAMPLE_KEY + #13#10));
end;

procedure TTestLastFmKeyFile.OnlyTheFirstLineCounts;
begin
  AssertEquals('the first of two', SAMPLE_KEY, KeyOf(SAMPLE_KEY + #13#10 + 'ffffffffffffffffffffffffffffffff'));
  AssertEquals('a first line that is no key hides a later one', '',
    KeyOf('paste the key below' + #13#10 + SAMPLE_KEY));
end;

procedure TTestLastFmKeyFile.WhatIsNoKeyGivesNone;
begin
  AssertEquals('empty', '', KeyOf(''));
  AssertEquals('only a comment', '', KeyOf('# nothing here'));
  AssertEquals('too short', '', KeyOf('0123456789abcde'));
  AssertEquals('too long', '', KeyOf(StringOfChar('a', 65)));
  AssertEquals('a space inside', '', KeyOf('0123456789abcdef 0123456789abcdef'));
  AssertEquals('other characters', '', KeyOf('0123456789abcdef-0123456789abcdef'));
  AssertEquals('key=value', '', KeyOf('key=' + SAMPLE_KEY));
end;

procedure TTestLastFmKeyFile.AMissingFileGivesNone;
begin
  AssertEquals('', ReadLastFmKeyFile(FDir + 'NoSuchFile.txt'));
end;

{ The backup takes the place of a settings file that is missing or damaged -
  not of one that another program holds open at the start }
procedure TTestLastFmKeyFile.ASettingsFileInUseIsNotReplacedByItsBackup;
var
  Ini, Bak: string;
  Hold: TFileStream;
  SL: TStringList;
begin
  Ini := FDir + 'Settings.ini';
  Bak := Ini + '.bak';
  SL := TStringList.Create;
  try
    SL.Add('[Window]');
    SL.Add('Left=10');
    SL.SaveToFile(Ini);
    SL.SaveToFile(Bak);
  finally
    SL.Free;
  end;
  AssertFalse('A good file needs no backup', IniNeedsItsBackup(Ini, Bak));
  Hold := TFileStream.Create(Ini, fmOpenRead or fmShareExclusive);
  try
    AssertFalse('A file in use is not a damaged file', IniNeedsItsBackup(Ini, Bak));
  finally
    Hold.Free;
  end;
  Hold := TFileStream.Create(Ini, fmCreate);    // emptied, as by a crash
  Hold.Free;
  AssertTrue('An empty file is replaced', IniNeedsItsBackup(Ini, Bak));
  DeleteFile(Ini);
  AssertTrue('A missing file is replaced', IniNeedsItsBackup(Ini, Bak));
  DeleteFile(Bak);
  AssertFalse('Nothing to take without a backup', IniNeedsItsBackup(Ini, Bak));
end;

procedure TTestLastFmKeyFile.AnOversizedFileGivesNone;
begin
  AssertEquals('', KeyOf(SAMPLE_KEY + #13#10 + StringOfChar('x', 5000)));
end;

{ ---- the settings file ---- }

procedure TTestSettingsStore.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestSettingsStore.TearDown;
begin
  RemoveTestTree(FDir);
end;

{ The settings file is read-only (copied back from a backup medium): the save
  answers that it failed, with the reason, and leaves the file as it was. With
  the file writable again the same save puts the value into it }
procedure TTestSettingsStore.ASaveThatFailsSaysSoAndWhy;
var
  Ini, Seen: TMemIniFile;
  F, Err: string;
begin
  F := FDir + 'Settings.ini';
  Ini := TMemIniFile.Create(F);
  try
    Ini.WriteInteger('Window', 'Left', 10);
    AssertTrue('A first save', SaveIniAtomic(Ini, F, Err));
    AssertEquals('Without a reason', '', Err);
    AssertTrue(FileSetAttr(F, faReadOnly) = 0);
    Ini.WriteInteger('Window', 'Left', 20);
    AssertFalse('The save says that it failed', SaveIniAtomic(Ini, F, Err));
    AssertTrue('With a reason', Err <> '');
    AssertFalse('No temporary file is left', FileExists(F + '.tmp'));
    Seen := TMemIniFile.Create(F);
    try
      AssertEquals('The file is as it was', 10, Seen.ReadInteger('Window', 'Left', 0));
    finally
      Seen.Free;
    end;
    FileSetAttr(F, 0);
    AssertTrue('Writable again: saved', SaveIniAtomic(Ini, F, Err));
    Seen := TMemIniFile.Create(F);
    try
      AssertEquals('The value is in the file', 20, Seen.ReadInteger('Window', 'Left', 0));
    finally
      Seen.Free;
    end;
  finally
    Ini.Free;
  end;
end;

{ A start reads the settings file, then waits for a copy that is closing; that
  copy saves its settings while it closes. What the waiting start loads must be
  what the file holds then - or it would write the older settings back at its
  own end }
procedure TTestSettingsStore.TheFileIsReadAgainAfterWaitingForAnotherCopy;
var
  Waiting: TAppSettings;
  Ini: TMemIniFile;
  F, Err: string;
begin
  F := FDir + 'AulumicNS.ini';
  Ini := TMemIniFile.Create(F);
  try
    Ini.WriteInteger('UI', 'ThemeMode', 1);
    AssertTrue(SaveIniAtomic(Ini, F, Err));
    Waiting := TAppSettings.CreateFor(F);
    try
      Waiting.Load;
      AssertEquals('As the file was', 1, Waiting.Data.ThemeMode);
      { the closing copy saves }
      Ini.WriteInteger('UI', 'ThemeMode', 2);
      AssertTrue(SaveIniAtomic(Ini, F, Err));
      Waiting.ReadFileAgain;
      Waiting.Load;
      AssertEquals('As the file is now', 2, Waiting.Data.ThemeMode);
      { a file that is gone meanwhile comes back from its backup, as at a start }
      AssertTrue(SysUtils.DeleteFile(F));
      Waiting.ReadFileAgain;
      Waiting.Load;
      AssertEquals('From the backup', 1, Waiting.Data.ThemeMode);
    finally
      Waiting.Free;
    end;
  finally
    Ini.Free;
  end;
end;

procedure WriteLines(const AFile: string; const ALines: array of string);
var
  SL: TStringList;
  I: Integer;
begin
  SL := TStringList.Create;
  try
    for I := 0 to High(ALines) do SL.Add(ALines[I]);
    SL.SaveToFile(AFile);
  finally
    SL.Free;
  end;
end;

function FileText(const AFile: string): string;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    SL.LoadFromFile(AFile);
    Result := SL.Text;
  finally
    SL.Free;
  end;
end;

function SamplePreset(const AName: string): TTonePreset;
begin
  Result := Default(TTonePreset);
  TAssert.AssertTrue(TonePresetFromText('3,0,0,0,-2;100,300,1000,3000,10000;0,0,0,0,0;' + AName, Result));
end;

{ a window for Save to take its place from }
function PlainWindow: TForm;
begin
  Result := TForm.CreateNew(nil);
  Result.SetBounds(100, 80, 1200, 800);
end;

{ The settings file holds only its first lines - a write in place that was
  interrupted - and the backup is complete: the backup is read, and the cut
  file never takes the backup's place }
procedure TTestSettingsStore.ACutOffFileLosesToItsBackup;
var
  S: TAppSettings;
  W: TForm;
  F: string;
begin
  F := FDir + 'AulumicNS.ini';
  W := PlainWindow;
  try
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      SetLength(S.Data.TonePresets, 1);
      S.Data.TonePresets[0] := SamplePreset('Evening');
      AssertTrue(S.Save(W));
      AssertTrue('Twice: the backup is the complete file too', S.Save(W));
    finally
      S.Free;
    end;
    AssertTrue(FileExists(F + '.bak'));
    WriteLines(F, ['[Main]', 'SettingsOfBuild=28', 'ModificationVersion=2', '[Window]']);
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertEquals('The presets of the backup', 1, Length(S.Data.TonePresets));
      AssertEquals('Evening', S.Data.TonePresets[0].Name);
    finally
      S.Free;
    end;
    { a cut file with no good backup beside it is read as far as it goes, and
      a save does not make it the backup }
    WriteLines(F, ['[Main]', 'SettingsOfBuild=28', 'ModificationVersion=2', '[Window]']);
    WriteLines(F + '.bak', ['kept']);
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    AssertEquals('The backup is not replaced by a cut file', 'kept', Trim(FileText(F + '.bak')));
  finally
    W.Free;
  end;
end;

{ A save whose temporary file cannot be written leaves the settings file as
  it was - also when the settings are freed afterwards (no write in place) }
procedure TTestSettingsStore.AFailedSaveIsNotWrittenInPlaceAtTheEnd;
var
  S: TAppSettings;
  W: TForm;
  F, Before: string;
begin
  F := FDir + 'AulumicNS.ini';
  W := PlainWindow;
  try
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      S.Data.Volume := 500;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    Before := FileText(F);
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      S.Data.Volume := 700;
      { a folder where the temporary file would be }
      AssertTrue(CreateDir(F + '.tmp'));
      AssertFalse('The save fails', S.Save(W));
      AssertTrue(S.SaveFailed);
    finally
      S.Free;
    end;
    RemoveDir(F + '.tmp');
    AssertEquals('The file is as it was', Before, FileText(F));
  finally
    W.Free;
  end;
end;

{ Sections and keys this version does not know - written by a later one -
  are still in the file after a save, and a preset that was deleted is gone }
procedure TTestSettingsStore.ASaveKeepsWhatThisVersionDoesNotKnow;
var
  S: TAppSettings;
  Seen: TMemIniFile;
  W: TForm;
  F: string;
begin
  F := FDir + 'AulumicNS.ini';
  W := PlainWindow;
  try
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      SetLength(S.Data.TonePresets, 2);
      S.Data.TonePresets[0] := SamplePreset('Evening');
      S.Data.TonePresets[1] := SamplePreset('Night');
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    Seen := TMemIniFile.Create(F);
    try
      Seen.WriteString('Future', 'Key', '1');
      Seen.WriteString('Audio', 'CrossfeedLevel', '3');
      Seen.UpdateFile;
    finally
      Seen.Free;
    end;
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertEquals(2, Length(S.Data.TonePresets));
      SetLength(S.Data.TonePresets, 1);
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    Seen := TMemIniFile.Create(F);
    try
      AssertEquals('The unknown section', '1', Seen.ReadString('Future', 'Key', ''));
      AssertEquals('The unknown key of a known section', '3', Seen.ReadString('Audio', 'CrossfeedLevel', ''));
      AssertTrue('The preset that stayed', Seen.ValueExists('TonePresets', 'Preset1'));
      AssertFalse('The preset that was deleted', Seen.ValueExists('TonePresets', 'Preset2'));
      AssertFalse('A key no longer stored', Seen.ValueExists('UI', 'PrefsPage'));
    finally
      Seen.Free;
    end;
    AssertTrue('The end marker is the last line',
      Copy(TrimRight(FileText(F)), Length(TrimRight(FileText(F))) - 9, 10) = 'Complete=1');
  finally
    W.Free;
  end;
end;

{ Another program holds the settings file while the program starts: no
  error, the file is not written while it is held, and it is read once it
  is free }
procedure TTestSettingsStore.ASettingsFileInUseAtTheStartIsNotAnError;
var
  S: TAppSettings;
  Hold: TFileStream;
  W: TForm;
  F, Before: string;
begin
  F := FDir + 'AulumicNS.ini';
  W := PlainWindow;
  try
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      S.Data.Volume := 500;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    Before := FileText(F);
    Hold := TFileStream.Create(F, fmOpenRead or fmShareExclusive);
    try
      S := TAppSettings.CreateFor(F);
    except
      Hold.Free;
      raise;
    end;
    try
      try
        S.Load;
        AssertTrue('Known as in use', S.FileInUse);
        S.Data.Volume := 900;
        AssertTrue('Held: no failed save', S.Save(W));
        AssertFalse(S.SaveFailed);
        S.ReadFileAgain;
        AssertTrue('Still in use', S.FileInUse);
      finally
        Hold.Free;
      end;
      AssertEquals('Nothing was written', Before, FileText(F));
      S.ReadFileAgain;
      AssertFalse('Free again', S.FileInUse);
      S.Load;
      AssertEquals('As the file holds it', 500, S.Data.Volume);
    finally
      S.Free;
    end;
  finally
    W.Free;
  end;
end;

{ A later build wrote the file, with a choice this build does not have: the
  value is read as a default and goes back into the file as it was - unless
  it is changed here. A file of this build's own gets no such care. }
procedure TTestSettingsStore.TheSilenceAtANewRateIsStoredAndChecked;
var
  S: TAppSettings;
  Ini: TMemIniFile;
  F: string;
begin
  F := FDir + 'AulumicNS.ini';
  { no file: off }
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('Off without a file', 0, S.Data.Audio.StartSilenceMs);
    S.Data.Audio.StartSilenceMs := 500;
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  Ini := TMemIniFile.Create(F);
  try
    AssertEquals('Written', 500, Ini.ReadInteger('Audio', 'StartSilenceMs', -1));
    { a value that is none of the choices }
    Ini.WriteInteger('Audio', 'StartSilenceMs', 300);
    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('No such choice: off', 0, S.Data.Audio.StartSilenceMs);
    S.Data.Audio.StartSilenceMs := 1000;
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('Read back after a restart', 1000, S.Data.Audio.StartSilenceMs);
  finally
    S.Free;
  end;
end;

{ The second language of artist texts: automatic without a file, written,
  a value that is no choice becomes automatic again, read back after a restart }
procedure TTestSettingsStore.TheSecondLanguageIsStoredAndChecked;
var
  S: TAppSettings;
  Ini: TMemIniFile;
  F: string;
begin
  F := FDir + 'AulumicNS.ini';
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('Automatic without a file', 'auto', S.Data.ArtistInfoLanguage);
    S.Data.ArtistInfoLanguage := 'nl';
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  Ini := TMemIniFile.Create(F);
  try
    AssertEquals('Written', 'nl', Ini.ReadString('Advanced', 'ArtistInfoLanguage', '?'));
    Ini.WriteString('Advanced', 'ArtistInfoLanguage', 'evil.example/x');
    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('No such choice: automatic', 'auto', S.Data.ArtistInfoLanguage);
    S.Data.ArtistInfoLanguage := 'none';
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('Read back after a restart', 'none', S.Data.ArtistInfoLanguage);
    { a value set to nonsense while the program runs is not written }
    S.Data.ArtistInfoLanguage := 'xx yy';
    AssertTrue(S.SaveValues);
    AssertEquals('auto', S.Data.ArtistInfoLanguage);
  finally
    S.Free;
  end;
end;

{ What plays through each output device: written as a section of its own,
  read back after a restart, a choice taken out is gone from the file, and
  lines that are no choice are passed over }
procedure TTestSettingsStore.TheSoundChoicesAreStoredAndChecked;
var
  S: TAppSettings;
  Ini: TMemIniFile;
  F: string;
begin
  F := FDir + 'AulumicNS.ini';
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('None without a file', 0, Length(S.Data.SoundChoices));
    SetSoundChoice(S.Data.SoundChoices, SoundDeviceKey(0, '{0.0.0.00000000}.{8d5b}'), SOUND_EQ, 'HD 650');
    SetSoundChoice(S.Data.SoundChoices, SoundDeviceKey(1, 'FiiO ASIO Driver'), SOUND_TONE, '');
    SetSoundChoice(S.Data.SoundChoices, SoundDeviceKey(0, 'tv'), SOUND_OFF, '');
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  Ini := TMemIniFile.Create(F);
  try
    AssertEquals('2|HD 650|0|{0.0.0.00000000}.{8d5b}', Ini.ReadString('SoundChoices', 'Device1', ''));
    AssertEquals('1||1|FiiO ASIO Driver', Ini.ReadString('SoundChoices', 'Device2', ''));
    AssertEquals('0||0|tv', Ini.ReadString('SoundChoices', 'Device3', ''));
  finally
    Ini.Free;
  end;
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('Read back after a restart', 3, Length(S.Data.SoundChoices));
    AssertEquals('HD 650', SoundChoiceFor(S.Data.SoundChoices, '0|{0.0.0.00000000}.{8d5b}', False).Profile);
    AssertEquals(SOUND_EQ, SoundChoiceFor(S.Data.SoundChoices, '0|{0.0.0.00000000}.{8d5b}', False).Mode);
    AssertEquals(SOUND_TONE, SoundChoiceFor(S.Data.SoundChoices, '1|FiiO ASIO Driver', False).Mode);
    AssertEquals(SOUND_OFF, SoundChoiceFor(S.Data.SoundChoices, '0|tv', True).Mode);
    { one fewer: its key leaves the file }
    SetLength(S.Data.SoundChoices, 2);
    AssertTrue(S.SaveValues);
  finally
    S.Free;
  end;
  Ini := TMemIniFile.Create(F);
  try
    AssertTrue(Ini.ValueExists('SoundChoices', 'Device2'));
    AssertFalse('The choice that was taken out', Ini.ValueExists('SoundChoices', 'Device3'));
    { a file changed by hand: nonsense, the same device twice, the equalizer without a profile }
    Ini.WriteString('SoundChoices', 'Device1', 'nonsense');
    Ini.WriteString('SoundChoices', 'Device2', '2||0|dac');
    Ini.WriteString('SoundChoices', 'Device3', '1|x/y|0|dac');
    Ini.WriteString('SoundChoices', 'Device4', '7|A|0|amp');
    Ini.WriteString('SoundChoices', 'Device5', '2|Room|0|speakers');
    Ini.UpdateFile;
  finally
    Ini.Free;
  end;
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertEquals('The two that are choices', 2, Length(S.Data.SoundChoices));
    AssertEquals('0|dac', S.Data.SoundChoices[0].Device);
    AssertEquals('Of two for one device the later one', SOUND_TONE, S.Data.SoundChoices[0].Mode);
    AssertEquals('Its name cleaned', 'x y', S.Data.SoundChoices[0].Profile);
    AssertEquals('0|speakers', S.Data.SoundChoices[1].Device);
    AssertEquals('Room', S.Data.SoundChoices[1].Profile);
  finally
    S.Free;
  end;
end;

procedure TTestSettingsStore.AValueOfALaterBuildIsKeptAsItWasRead;

  procedure PutIntoFile(const AFile, ABuild: string);
  var
    Ini: TMemIniFile;
  begin
    Ini := TMemIniFile.Create(AFile);
    try
      Ini.WriteString('Main', 'SettingsOfBuild', ABuild);
      Ini.WriteString('Library', 'CueCodePage', '99999');
      Ini.WriteString('Audio', 'TargetRate44Family', '123456');
      Ini.UpdateFile;
    finally
      Ini.Free;
    end;
  end;

  function InFile(const AFile, ASection, AKey: string): string;
  var
    Ini: TMemIniFile;
  begin
    Ini := TMemIniFile.Create(AFile);
    try
      Result := Ini.ReadString(ASection, AKey, '');
    finally
      Ini.Free;
    end;
  end;

var
  S: TAppSettings;
  W: TForm;
  F: string;
  KeptBuild: Integer;
begin
  F := FDir + 'AulumicNS.ini';
  KeptBuild := SettingsWriterBuild;
  W := PlainWindow;
  try
    SettingsWriterBuild := 28;
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    AssertEquals('The file names its build', '28', InFile(F, 'Main', 'SettingsOfBuild'));

    PutIntoFile(F, '30');
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertEquals('Read as a value this build has', 0, S.Data.CueCodePage);
      S.Data.Volume := 640;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    AssertEquals('Kept as read', '99999', InFile(F, 'Library', 'CueCodePage'));
    AssertEquals('Kept as read', '123456', InFile(F, 'Audio', 'TargetRate44Family'));
    AssertEquals('What was changed is written', '640', InFile(F, 'Audio', 'MasterVolume'));
    AssertEquals('The file stays one of the later build', '30', InFile(F, 'Main', 'SettingsOfBuild'));

    { a second start of the earlier build: still kept; a value set here wins }
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      S.Data.CueCodePage := 1252;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    AssertEquals('Set here', '1252', InFile(F, 'Library', 'CueCodePage'));
    AssertEquals('Still as read', '123456', InFile(F, 'Audio', 'TargetRate44Family'));

    { the same values in a file of this build are mistakes, and are put right }
    PutIntoFile(F, '28');
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    AssertEquals('0', InFile(F, 'Library', 'CueCodePage'));
  finally
    SettingsWriterBuild := KeptBuild;
    W.Free;
  end;
end;

{ A settings file of a version that wrote no build key: the first save puts
  the key at the top, so that a cut anywhere below it shows, and keeps the
  values }
procedure TTestSettingsStore.AFileOfAnEarlierVersionGetsItsBuildKeyFirst;
var
  S: TAppSettings;
  SL: TStringList;
  W: TForm;
  F: string;
begin
  F := FDir + 'AulumicNS.ini';
  WriteLines(F, ['[Main]', 'ModificationVersion=2', '', '[Window]', 'Left=10', '', '[Audio]', 'MasterVolume=400',
    'HeadroomMerged=1']);
  W := PlainWindow;
  try
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertEquals('Read: no backup took its place', 400, S.Data.Volume);
      AssertTrue(S.Save(W));
    finally
      S.Free;
    end;
    SL := TStringList.Create;
    try
      SL.LoadFromFile(F);
      AssertEquals('[Main]', SL[0]);
      AssertEquals('The key is the first one', 'SettingsOfBuild=', Copy(SL[1], 1, 16));
      AssertEquals('The marker is the last line', 'Complete=1', SL[SL.Count - 1]);
      AssertEquals('[End]', SL[SL.Count - 2]);
    finally
      SL.Free;
    end;
    S := TAppSettings.CreateFor(F);
    try
      S.Load;
      AssertEquals(400, S.Data.Volume);
    finally
      S.Free;
    end;
  finally
    W.Free;
  end;
end;

{ A setting changed while the program runs - a tone preset saved in the Tone
  Control - is in the file once it has stayed the same for two looks, without
  the save of the exit; a value that still changes is not written at every
  look, and a save that failed is not tried again at this pace }
procedure TTestSettingsStore.AChangeIsSavedOnceItHasSettled;
var
  S, Seen: TAppSettings;
  F, Before: string;
begin
  F := FDir + 'AulumicNS.ini';
  S := TAppSettings.CreateFor(F);
  try
    S.Load;
    AssertFalse('As read: nothing to save', S.ChangedSinceSave);
    AssertFalse(S.SaveWhenSettled);
    AssertFalse('No file is written for nothing', FileExists(F));

    SetLength(S.Data.TonePresets, 1);
    S.Data.TonePresets[0] := SamplePreset('Evening');
    AssertTrue(S.ChangedSinceSave);
    AssertFalse('Seen for the first time', S.SaveWhenSettled);
    S.Data.Volume := 610;
    AssertFalse('Changed again since', S.SaveWhenSettled);
    AssertTrue('The same at two looks: saved', S.SaveWhenSettled);
    AssertFalse(S.ChangedSinceSave);
    AssertFalse('Nothing more to save', S.SaveWhenSettled);

    Seen := TAppSettings.CreateFor(F);
    try
      Seen.Load;
      AssertEquals('The preset is in the file', 1, Length(Seen.Data.TonePresets));
      AssertEquals('Evening', Seen.Data.TonePresets[0].Name);
      AssertEquals(610, Seen.Data.Volume);
    finally
      Seen.Free;
    end;

    Before := FileText(F);
    AssertTrue(CreateDir(F + '.tmp'));
    S.Data.Volume := 620;
    AssertFalse(S.SaveWhenSettled);
    AssertFalse('The save fails', S.SaveWhenSettled);
    AssertTrue(S.SaveFailed);
    RemoveDir(F + '.tmp');
    AssertFalse('Not tried again at every look', S.SaveWhenSettled);
    AssertEquals(Before, FileText(F));
    AssertTrue('The save that is asked for writes it', S.SaveValues);
    AssertFalse(S.SaveFailed);
    AssertFalse(S.ChangedSinceSave);
  finally
    S.Free;
  end;
end;

{ ---- the library folders of Preferences ---- }

var
  TakeOutAnswer: Boolean;
  TakeOutAsked: string;

function AnswerTakeOut(const AFolders: string): Boolean;
begin
  TakeOutAsked := AFolders;
  Result := TakeOutAnswer;
end;

procedure TTestPrefsFolders.SetUp;
var
  SL: TStringList;
begin
  FDir := CreateTestDir;
  FLib := TLibraryManager.Create(FDir + 'library.adb');
  SL := TStringList.Create;
  try
    SL.Add('M:\Music');
    SL.Add('N:\Classical');
    FLib.SetScanFolders(SL);
  finally
    SL.Free;
  end;
  FScans := 0;
  TakeOutAsked := '';
  PrefsAskTakeOut := @AnswerTakeOut;
end;

procedure TTestPrefsFolders.TearDown;
begin
  PrefsAskTakeOut := nil;
  FLib.Free;
  RemoveTestTree(FDir);
end;

{ what the main window does with the dialog's list at Scan now }
procedure TTestPrefsFolders.TakeFolders(AFolders: TStrings; FullRebuild: Boolean);
begin
  FLib.SetScanFolders(AFolders);
  Inc(FScans);
end;

function TTestPrefsFolders.StoredFolders: string;
var
  SL: TStringList;
begin
  SL := TStringList.Create;
  try
    FLib.GetScanFolders(SL);
    SL.Delimiter := '|';
    SL.StrictDelimiter := True;
    Result := SL.DelimitedText;
  finally
    SL.Free;
  end;
end;

procedure TTestPrefsFolders.ClickScanWith(const AFolders: array of string);
var
  SL: TStringList;
  F: TAuForm;
  I: Integer;
begin
  SL := TStringList.Create;
  try
    for I := 0 to High(AFolders) do SL.Add(AFolders[I]);
    F := CreatePrefsForm(nil, SL, 0);
    try
      PrefsClickScan(F, FLib, @TakeFolders);
    finally
      F.Free;
    end;
  finally
    SL.Free;
  end;
end;

{ ---- Preferences open while a setting changes elsewhere ---- }

procedure TTestPrefsOpen.SetUp;
begin
  FKept := AppSettings.Data;
end;

procedure TTestPrefsOpen.TearDown;
begin
  AppSettings.Data := FKept;
end;

{ Preferences is open while a track at a rate the DAC refuses starts: the
  window "Sample rate not supported" comes over it and is answered with a
  rate. The dialog's OK writes every setting from its controls - the answer
  must be among them, for the family it was given for, and the other
  family's rate stays what it was }
procedure TTestPrefsOpen.TheResampleAnswerSurvivesOkOfAnOpenDialog;
var
  Folders: TStringList;
  F: TAuForm;
begin
  AppSettings.Data.Audio.ResamplePCM := False;
  AppSettings.Data.Audio.TargetSampleRate44 := 176400;
  AppSettings.Data.Audio.TargetSampleRate48 := 192000;
  Folders := TStringList.Create;
  F := CreatePrefsForm(nil, Folders, 1);
  try
    ChooseResampleRate(96000, F);
    AssertTrue('The answer is at work', AppSettings.Data.Audio.ResamplePCM);
    AssertEquals(96000, AppSettings.Data.Audio.TargetSampleRate48);
    PrefsStoreValues(F);
    AssertTrue('Resampling is still on after OK', AppSettings.Data.Audio.ResamplePCM);
    AssertEquals('The chosen rate is still the target after OK', 96000, AppSettings.Data.Audio.TargetSampleRate48);
    AssertEquals('The other family keeps its rate', 176400, AppSettings.Data.Audio.TargetSampleRate44);

    // an answer for the other family, in the same open dialog
    ChooseResampleRate(88200, F);
    PrefsStoreValues(F);
    AssertEquals(88200, AppSettings.Data.Audio.TargetSampleRate44);
    AssertEquals(96000, AppSettings.Data.Audio.TargetSampleRate48);
  finally
    F.Free;
    Folders.Free;
  end;
end;

procedure TTestPrefsFolders.WhichFoldersAListTakesOut;

  function Gone(const AStored, AEdited: array of string): string;
  var
    A, B: TStringList;
    I: Integer;
  begin
    A := TStringList.Create;
    B := TStringList.Create;
    try
      for I := 0 to High(AStored) do A.Add(AStored[I]);
      for I := 0 to High(AEdited) do B.Add(AEdited[I]);
      Result := StringReplace(FoldersTakenOut(A, B), sLineBreak, '|', [rfReplaceAll]);
    finally
      B.Free;
      A.Free;
    end;
  end;

begin
  AssertEquals('The same list', '', Gone(['M:\Music', 'N:\Classical'], ['M:\Music', 'N:\Classical']));
  AssertEquals('A folder more', '', Gone(['M:\Music'], ['M:\Music', 'N:\Classical']));
  AssertEquals('One removed', 'N:\Classical', Gone(['M:\Music', 'N:\Classical'], ['M:\Music']));
  AssertEquals('All removed', 'M:\Music|N:\Classical', Gone(['M:\Music', 'N:\Classical'], []));
  AssertEquals('Taken over by the folder above it', '', Gone(['M:\Music\Jazz', 'M:\Music\Rock'], ['m:\music']));
  AssertEquals('A name that only begins the same', 'M:\Music', Gone(['M:\Music'], ['M:\Mus']));
  AssertEquals('Replaced by a folder inside it', 'M:\Music', Gone(['M:\Music'], ['M:\Music\Jazz']));
end;

{ A folder is taken off the list in the dialog, then Scan now is clicked:
  answered with no, nothing is applied and nothing scanned - Cancel then
  leaves the library with both folders. A list that only adds is not asked
  about. }
procedure TTestPrefsFolders.ScanAsksBeforeAFolderLeavesTheLibrary;
begin
  TakeOutAnswer := False;
  ClickScanWith(['M:\Music']);
  AssertEquals('Asked about the folder that would leave', 'N:\Classical', TakeOutAsked);
  AssertEquals('Both folders are still stored', 'M:\Music|N:\Classical', StoredFolders);
  AssertEquals('No scan', 0, FScans);

  TakeOutAsked := '';
  ClickScanWith(['M:\Music', 'N:\Classical', 'O:\New']);
  AssertEquals('A list that only adds is not asked about', '', TakeOutAsked);
  AssertEquals('M:\Music|N:\Classical|O:\New', StoredFolders);
  AssertEquals(1, FScans);

  TakeOutAnswer := True;
  ClickScanWith(['M:\Music']);
  AssertEquals('N:\Classical' + sLineBreak + 'O:\New', TakeOutAsked);
  AssertEquals('Answered with yes: applied', 'M:\Music', StoredFolders);
  AssertEquals(2, FScans);
end;

{ ---- window positions ---- }

const
  { a 1920 x 1080 screen with a 40 pixel taskbar at the bottom }
  FULL_HD: TRect = (Left: 0; Top: 0; Right: 1920; Bottom: 1040);
  { a higher monitor to the right of it, its top 360 pixels above }
  TALL_RIGHT: TRect = (Left: 1920; Top: -360; Right: 4480; Bottom: 1040);
  { a monitor to the left of the primary one }
  LEFT_OF: TRect = (Left: -1920; Top: 0; Right: 0; Bottom: 1040);

function TTestWindowFit.Fit(const AAreas: array of TRect; L, T, W, H: Integer): string;
begin
  FitWindowToWorkAreas(AAreas, L, T, W, H);
  Result := Format('%d,%d %dx%d', [L, T, W, H]);
end;

procedure TTestWindowFit.AWindowInsideIsLeftAlone;
begin
  AssertEquals('100,80 1200x800', Fit([FULL_HD], 100, 80, 1200, 800));
  AssertEquals('filling the work area', '0,0 1920x1040', Fit([FULL_HD], 0, 0, 1920, 1040));
  AssertEquals('on the second monitor', '2000,-300 1200x800', Fit([FULL_HD, TALL_RIGHT], 2000, -300, 1200, 800));
end;

procedure TTestWindowFit.AWindowOverAnEdgeComesBack;
begin
  AssertEquals('right', '720,80 1200x800', Fit([FULL_HD], 1500, 80, 1200, 800));
  AssertEquals('left and top', '0,0 1200x800', Fit([FULL_HD], -300, -50, 1200, 800));
  AssertEquals('under the taskbar', '100,240 1200x800', Fit([FULL_HD], 100, 600, 1200, 800));
  { across two monitors: onto the one that shows most of it }
  AssertEquals('mostly on the left one', '720,80 1200x800', Fit([FULL_HD, TALL_RIGHT], 1000, 80, 1200, 800));
  AssertEquals('mostly on the right one', '1920,80 1200x800', Fit([FULL_HD, TALL_RIGHT], 1700, 80, 1200, 800));
end;

procedure TTestWindowFit.AWindowOfAMonitorThatIsGoneGoesToTheNearest;
begin
  { it was on a monitor at the right that is no longer connected }
  AssertEquals('720,80 1200x800', Fit([FULL_HD], 2400, 80, 1200, 800));
  AssertEquals('far away', '720,240 1200x800', Fit([FULL_HD], 30000, 30000, 1200, 800));
  AssertEquals('to the nearer of two: its left edge', '-1920,80 1200x800', Fit([FULL_HD, LEFT_OF], -5000, 80, 1200, 800));
end;

procedure TTestWindowFit.ACornerNoMonitorShowsIsNoPlace;
begin
  { above the lower monitor, left of the higher one: inside the rectangle
    around both, on neither }
  AssertEquals('down onto the lower monitor', '100,0 1200x300', Fit([FULL_HD, TALL_RIGHT], 100, -340, 1200, 300));
end;

procedure TTestWindowFit.AWindowLargerThanTheScreenIsMadeToFit;
begin
  AssertEquals('0,0 1920x1040', Fit([FULL_HD], -200, -100, 3000, 2000));
  AssertEquals('only too high', '100,0 1200x1040', Fit([FULL_HD], 100, 50, 1200, 1400));
end;

procedure TTestWindowFit.AMonitorLeftOfThePrimaryHasNegativePositions;
begin
  AssertEquals('-1800,100 1200x800', Fit([FULL_HD, LEFT_OF], -1800, 100, 1200, 800));
  AssertEquals('over its left edge', '-1920,100 1200x800', Fit([FULL_HD, LEFT_OF], -2500, 100, 1200, 800));
end;

procedure TTestWindowFit.WithoutMonitorsNothingChanges;
begin
  AssertEquals('5000,5000 1200x800', Fit([], 5000, 5000, 1200, 800));
end;

{ TTestPrefsTabs }

procedure TTestPrefsTabs.SetUp;
begin
  FKept := AppSettings.Data;
  AppSettings.Data.PrefsTabs := '';
end;

procedure TTestPrefsTabs.TearDown;
begin
  AppSettings.Data := FKept;
end;

const
  FIRST_TABS = TAB_FOLDERS + ',' + TAB_APPEARANCE + ',' + TAB_RESAMPLER + ',' + TAB_SYSTEM;

procedure TTestPrefsTabs.APageShowsTheRowsOfOneTab;
var
  Folders: TStringList;
  F: TAuForm;
begin
  Folders := TStringList.Create;
  F := CreatePrefsForm(nil, Folders, PREFS_APPEARANCE);
  try
    AssertEquals('every page shows its first tab', FIRST_TABS, PrefsShownTabs(F));
    PrefsShowTab(F, TAB_PANETEXT);
    AssertEquals('the tab clicked takes the place of the one shown, on its page alone',
      TAB_FOLDERS + ',' + TAB_PANETEXT + ',' + TAB_RESAMPLER + ',' + TAB_SYSTEM,
      PrefsShownTabs(F));
    PrefsShowTab(F, TAB_CUE);
    PrefsShowTab(F, TAB_THREAD);
    AssertEquals('each page has its own',
      TAB_CUE + ',' + TAB_PANETEXT + ',' + TAB_RESAMPLER + ',' + TAB_THREAD,
      PrefsShownTabs(F));
    PrefsShowTab(F, TAB_FOLDERS);
    PrefsShowTab(F, TAB_APPEARANCE);
    PrefsShowTab(F, TAB_SYSTEM);
    AssertEquals('and back', FIRST_TABS, PrefsShownTabs(F));
  finally
    F.Free;
    Folders.Free;
  end;
end;

procedure TTestPrefsTabs.EveryTabHasAnIdOfItsOwn;
var
  Folders, Ids, One: TStringList;
  F: TAuForm;
  P, I: Integer;
begin
  Folders := TStringList.Create;
  Ids := TStringList.Create;
  One := TStringList.Create;
  F := CreatePrefsForm(nil, Folders, 0);
  try
    for P := 0 to PREFS_PAGE_COUNT - 1 do
    begin
      One.CommaText := PrefsTabsOfPage(F, P);
      AssertTrue(Format('page %d has no tabs or at least two', [P]), One.Count <> 1);
      for I := 0 to One.Count - 1 do
      begin
        AssertTrue(Format('a tab of page %d has no id', [P]), One[I] <> '');
        AssertEquals('the id ' + One[I] + ' is used once', -1, Ids.IndexOf(One[I]));
        Ids.Add(One[I]);
      end;
    end;
    AssertTrue('some pages have tabs', Ids.Count > 0);
  finally
    F.Free;
    One.Free;
    Ids.Free;
    Folders.Free;
  end;
end;

procedure TTestPrefsTabs.EveryLinkLeadsToAPageAndATabThatAreThere;
var
  Folders, Links: TStringList;
  F: TAuForm;
  I, P: Integer;
  Tab: string;
begin
  Folders := TStringList.Create;
  Links := TStringList.Create;
  F := CreatePrefsForm(nil, Folders, 0);
  try
    Links.Text := PrefsLinks(F);
    AssertTrue('there are links', Links.Count > 0);
    for I := 0 to Links.Count - 1 do
    begin
      P := StrToIntDef(Copy(Links[I], 1, Pos(':', Links[I]) - 1), -1);
      Tab := Copy(Links[I], Pos(':', Links[I]) + 1, MaxInt);
      AssertTrue('the page of link ' + Links[I], (P >= 0) and (P < PREFS_PAGE_COUNT));
      if Tab <> '' then
        AssertTrue('the tab of link ' + Links[I] + ' is a tab of that page',
          Pos(',' + Tab + ',', ',' + PrefsTabsOfPage(F, P) + ',') > 0);
    end;
  finally
    F.Free;
    Links.Free;
    Folders.Free;
  end;
end;

procedure TTestPrefsTabs.ALinkToATabShowsThatTab;
var
  Folders, Links: TStringList;
  F: TAuForm;
  I, Followed: Integer;
begin
  Folders := TStringList.Create;
  Links := TStringList.Create;
  F := CreatePrefsForm(nil, Folders, PREFS_OUTPUT);
  try
    Links.Text := PrefsLinks(F);
    Followed := 0;
    for I := 0 to Links.Count - 1 do
      if Links[I] = IntToStr(PREFS_SYSTEM) + ':' + TAB_THREAD then
      begin
        AssertEquals('the page the link shows', PREFS_SYSTEM, PrefsFollowLink(F, I));
        AssertTrue('the tab the link shows: ' + PrefsShownTabs(F),
          Pos(',' + TAB_THREAD + ',', ',' + PrefsShownTabs(F) + ',') > 0);
        Inc(Followed);
      end;
    AssertEquals('the Output page links to the audio thread''s tab', 1, Followed);
  finally
    F.Free;
    Links.Free;
    Folders.Free;
  end;
end;

procedure TTestPrefsTabs.TheTabsShownAreRememberedWhileTheProgramRuns;
var
  Folders: TStringList;
  F: TAuForm;
begin
  Folders := TStringList.Create;
  AppSettings.Data.PrefsTabs := TAB_CUE + ',' + TAB_PANETEXT + ',' + TAB_FILTER + ',' + TAB_SYSTEM;
  F := TAuForm(nil);
  try
    F := PrefsFormAsOpened(nil, Folders, 0);
    AssertEquals(TAB_CUE + ',' + TAB_PANETEXT + ',' + TAB_FILTER + ',' + TAB_SYSTEM, PrefsShownTabs(F));
  finally
    F.Free;
    Folders.Free;
  end;
end;

procedure TTestPrefsTabs.TheDialogCanBeMadeWithATabShown;
var
  Folders: TStringList;
  F: TAuForm;
begin
  Folders := TStringList.Create;
  AppSettings.Data.PrefsTabs := TAB_PANETEXT;
  F := CreatePrefsForm(nil, Folders, PREFS_RESAMPLER, TAB_FILTER);
  try
    AssertEquals('the tab asked for, and nothing of what was shown last',
      TAB_FOLDERS + ',' + TAB_APPEARANCE + ',' + TAB_FILTER + ',' + TAB_SYSTEM,
      PrefsShownTabs(F));
  finally
    F.Free;
    Folders.Free;
  end;
end;
initialization
  RegisterTest(TTestSettingsDefaults);
  RegisterTest(TTestWindowFit);
  RegisterTest(TTestLastFmKeyFile);
  RegisterTest(TTestSettingsStore);
  RegisterTest(TTestPrefsFolders);
  RegisterTest(TTestPrefsOpen);
  RegisterTest(TTestPrefsTabs);

end.
