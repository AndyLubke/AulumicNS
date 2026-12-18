unit TestEqStore;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestEqStore
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The equalizer's profile store (uEqStore) in a scratch folder: a file is
  imported under its name and never touched, a second one of that name gets
  a number, a refused file leaves nothing behind; save, load, rename,
  duplicate, delete, export; an edited profile is put back to what was
  imported; names a file cannot have. And the choice of sound per output
  device: remembered, limited, following a renamed profile, as lines of the
  settings and back.
  =============================================================================}

interface

uses
  Classes, SysUtils, LazUTF8, fpcunit, testregistry, AuParamEq, AuEqText, uEqStore;

type
  TTestEqStore = class(TTestCase)
  private
    FDir, FSrc: string;
    FStore: TEqStore;
    function Names: string;
    procedure WriteText(const AFile, AText: string);
    function FilesIn(const ADir: string): Integer;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure AFileIsImportedUnderItsName;
    procedure ASecondFileOfThatNameGetsANumber;
    procedure ARefusedFileLeavesNothingBehind;
    procedure SaveLoadRenameDuplicateDelete;
    procedure AnEditedProfileIsPutBackToWhatWasImported;
    procedure AProfileIsExportedAsAFileThatReadsBack;
    procedure NamesAFileCannotHaveAreCleaned;
    procedure AFileChangedByHandIsReadOrRefused;
    procedure TheChoiceOfADeviceIsRemembered;
    procedure TheChoicesFollowARenamedProfile;
    procedure AChoiceAsALineOfTheSettings;
    procedure TheStoreHasItsLimit;
    procedure ANameTheStoreCannotUseIsNotListed;
    procedure ALongNameInAnotherScriptKeepsItsCharacters;
    procedure AKeptOriginalNeverGoesToAnotherProfile;
    procedure TheChoicesTakeNoLineBreakAndKeepTheLatest;
    procedure TheArrowSaysWhatPlays;
    procedure TheCrossfeedStaysWithItsProfile;
  end;

implementation

uses
  TestHelpers;

const
  NL = #13#10;
  HD650 =
    'Preamp: -6.2 dB' + #10 +
    'Filter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70' + #10 +
    'Filter 2: ON PK Fc 3200 Hz Gain -3.4 dB Q 2.50' + #10;

procedure TTestEqStore.SetUp;
begin
  FDir := CreateTestDir;
  FSrc := FDir + 'Downloads' + PathDelim;
  ForceDirectories(FSrc);
  FStore := TEqStore.Create(FDir + 'Equalizer');
end;

procedure TTestEqStore.TearDown;
begin
  FreeAndNil(FStore);
  RemoveTestTree(FDir);
end;

function TTestEqStore.Names: string;
var
  L: TStringList;
begin
  L := TStringList.Create;
  try
    FStore.List(L);
    L.Delimiter := ';';
    L.StrictDelimiter := True;
    Result := L.DelimitedText;
  finally
    L.Free;
  end;
end;

procedure TTestEqStore.WriteText(const AFile, AText: string);
var
  B: TBytes;
begin
  B := nil;
  SetLength(B, Length(AText));
  if AText <> '' then Move(AText[1], B[0], Length(AText));
  WriteFileBytes(AFile, B);
end;

function TTestEqStore.FilesIn(const ADir: string): Integer;
var
  SR: TSearchRec;
begin
  Result := 0;
  if FindFirst(IncludeTrailingPathDelimiter(ADir) + '*', faAnyFile, SR) = 0 then
  try
    repeat
      if (SR.Name <> '.') and (SR.Name <> '..') and ((SR.Attr and faDirectory) = 0) then Inc(Result);
    until FindNext(SR) <> 0;
  finally
    SysUtils.FindClose(SR);
  end;
end;

procedure TTestEqStore.AFileIsImportedUnderItsName;
var
  Name, Why, Src: string;
  P, Want: TEqProfile;
  Before: TBytes;
  Notes: TStringList;
begin
  AssertEquals('An empty store', '', Names);
  Src := FSrc + 'Sennheiser HD 650 ParametricEQ.txt';
  WriteText(Src, 'Device: Speakers' + #10 + HD650);
  Before := ReadFileBytes(Src);
  Notes := TStringList.Create;
  try
    AssertTrue(FStore.ImportFile(Src, Name, Why, Notes));
    AssertTrue('What was passed over is said', Pos('device', LowerCase(Notes.Text)) > 0);
  finally
    Notes.Free;
  end;
  AssertEquals('Sennheiser HD 650', Name);
  AssertEquals('Sennheiser HD 650', Names);
  AssertTrue(FStore.Exists('sennheiser hd 650'));
  AssertTrue(FStore.Load(Name, P, Why));
  AssertTrue(EqProfileFromText(HD650, Want, Why));
  AssertTrue('The profile of the file', EqSameProfile(P, Want));
  { the file it came from is as it was }
  AssertEquals(Length(Before), Length(ReadFileBytes(Src)));
  AssertTrue(CompareMem(@Before[0], @ReadFileBytes(Src)[0], Length(Before)));
  { the store's own file is in the store's own form; the file as it came is kept beside it }
  AssertTrue(FileExists(FStore.Folder + 'Sennheiser HD 650.txt'));
  AssertTrue(FStore.HasOriginal(Name));
  AssertEquals('One profile file', 1, FilesIn(FStore.Folder));
  AssertEquals('One file as it came', 1, FilesIn(FStore.Folder + EQ_ORIGINALS_DIR));
end;

procedure TTestEqStore.ASecondFileOfThatNameGetsANumber;
var
  A, B, C, Why: string;
  P: TEqProfile;
begin
  WriteText(FSrc + 'Room.txt', HD650);
  AssertTrue(FStore.ImportFile(FSrc + 'Room.txt', A, Why));
  WriteText(FSrc + 'Room.txt', 'Preamp: -1 dB' + NL);
  AssertTrue(FStore.ImportFile(FSrc + 'Room.txt', B, Why));
  AssertTrue(FStore.ImportFile(FSrc + 'room.TXT', C, Why));
  AssertEquals('Room', A);
  AssertEquals('Room (2)', B);
  { (the name is the file's as it was given; taken or not is asked without regard to capitals) }
  AssertEquals('room (3)', C);
  AssertEquals('Room;Room (2);room (3)', Names);
  { the first one was not replaced }
  AssertTrue(FStore.Load('Room', P, Why));
  AssertEquals(-6.2, P.PreampDB, 1e-9);
  AssertTrue(FStore.Load('Room (2)', P, Why));
  AssertEquals(-1.0, P.PreampDB, 1e-9);
end;

procedure TTestEqStore.ARefusedFileLeavesNothingBehind;
var
  Name, Why: string;
  B: TBytes;
begin
  WriteText(FSrc + 'Graphic.txt', 'GraphicEQ: 20 -1.0; 100 2.0');
  AssertFalse(FStore.ImportFile(FSrc + 'Graphic.txt', Name, Why));
  AssertEquals('', Name);
  AssertTrue('The reason: ' + Why, Pos('graphiceq', LowerCase(Why)) > 0);
  WriteText(FSrc + 'Notes.txt', 'Just some notes.');
  AssertFalse(FStore.ImportFile(FSrc + 'Notes.txt', Name, Why));
  AssertTrue(Why <> '');
  AssertFalse('A file that is not there', FStore.ImportFile(FSrc + 'Nowhere.txt', Name, Why));
  AssertTrue('says so: ' + Why, Why <> '');
  { a file far too large is not even read as text }
  B := nil;
  SetLength(B, 2 * EQ_TEXT_MAX_BYTES + 10);
  FillChar(B[0], Length(B), Ord('#'));
  WriteFileBytes(FSrc + 'Huge.txt', B);
  AssertFalse(FStore.ImportFile(FSrc + 'Huge.txt', Name, Why));
  AssertTrue(Pos('too large', Why) > 0);
  AssertEquals('Nothing in the store', '', Names);
  AssertEquals(0, FilesIn(FStore.Folder));
  AssertEquals(0, FilesIn(FStore.Folder + EQ_ORIGINALS_DIR));
end;

procedure TTestEqStore.SaveLoadRenameDuplicateDelete;
var
  P, Q: TEqProfile;
  Why, Name: string;
begin
  P := EqFlatProfile;
  P.PreampDB := -3.5;
  P.Split := True;
  EqAdd(P.Left, EqFilter(ekPeak, 1000, 2.5, 1.41));
  EqAdd(P.Right, EqFilter(ekHighShelf, 8000, -2.0, 0.7));
  AssertTrue(FStore.Save('My room', P, Why));
  AssertTrue(FStore.Load('My room', Q, Why));
  AssertTrue(EqSameProfile(P, Q));
  AssertFalse('A profile that is not there', FStore.Load('Other', Q, Why));
  AssertTrue(Why <> '');
  AssertTrue('and what comes back does nothing', EqDoesNothing(Q, 48000));
  { saved again under its name: in place }
  P.PreampDB := -4.0;
  AssertTrue(FStore.Save('My room', P, Why));
  AssertEquals('My room', Names);
  AssertTrue(FStore.Load('My room', Q, Why));
  AssertEquals(-4.0, Q.PreampDB, 1e-9);
  { a copy }
  AssertTrue(FStore.Duplicate('My room', Name, Why));
  AssertEquals('My room (2)', Name);
  AssertTrue(FStore.Load(Name, Q, Why));
  AssertTrue(EqSameProfile(P, Q));
  { a new one that does nothing }
  AssertTrue(FStore.NewProfile('New profile', Name, Why));
  AssertEquals('New profile', Name);
  AssertTrue(FStore.Load(Name, Q, Why));
  AssertTrue(EqDoesNothing(Q, 44100));
  AssertTrue(FStore.NewProfile('New profile', Name, Why));
  AssertEquals('New profile (2)', Name);
  { renamed: never over another one }
  AssertFalse(FStore.Rename('My room', 'new PROFILE', Why));
  AssertTrue('The reason: ' + Why, Pos('A profile "new PROFILE" is there already', Why) > 0);
  AssertTrue('Both are still there', FStore.Exists('My room') and FStore.Exists('New profile'));
  AssertFalse(FStore.Rename('Nobody', 'Somebody', Why));
  AssertTrue(FStore.Rename('My room', 'Living room', Why));
  AssertFalse(FStore.Exists('My room'));
  AssertTrue(FStore.Load('Living room', Q, Why));
  AssertTrue(EqSameProfile(P, Q));
  { other capitals only }
  AssertTrue(FStore.Rename('Living room', 'LIVING ROOM', Why));
  AssertEquals('LIVING ROOM;My room (2);New profile;New profile (2)', Names);
  { deleted; deleting what is not there is no fault }
  AssertTrue(FStore.Delete('LIVING ROOM', Why));
  AssertTrue(FStore.Delete('LIVING ROOM', Why));
  AssertEquals('My room (2);New profile;New profile (2)', Names);
end;

procedure TTestEqStore.AnEditedProfileIsPutBackToWhatWasImported;
var
  Name, Why: string;
  P, Want: TEqProfile;
begin
  WriteText(FSrc + 'HD 650 ParametricEQ.txt', HD650);
  AssertTrue(FStore.ImportFile(FSrc + 'HD 650 ParametricEQ.txt', Name, Why));
  AssertTrue(EqProfileFromText(HD650, Want, Why));
  AssertTrue(FStore.Load(Name, P, Why));
  P.PreampDB := -9.0;
  P.Left.Filters[0].GainDB := 1.0;
  EqAdd(P.Left, EqFilter(ekPeak, 500, 3.0, 1.0));
  AssertTrue(FStore.Save(Name, P, Why));
  AssertTrue(FStore.Load(Name, P, Why));
  AssertFalse(EqSameProfile(P, Want));
  { the file it was imported from may be gone by now }
  SysUtils.DeleteFile(FSrc + 'HD 650 ParametricEQ.txt');
  AssertTrue(FStore.RestoreOriginal(Name, Why));
  AssertTrue(FStore.Load(Name, P, Why));
  AssertTrue('As it was imported', EqSameProfile(P, Want));
  { a rename takes the kept file along, a delete takes it away }
  AssertTrue(FStore.Rename(Name, 'Headphones', Why));
  AssertTrue(FStore.HasOriginal('Headphones'));
  AssertFalse(FStore.HasOriginal(Name));
  AssertTrue(FStore.Delete('Headphones', Why));
  AssertEquals(0, FilesIn(FStore.Folder + EQ_ORIGINALS_DIR));
  { a profile made here has nothing to be put back to }
  AssertTrue(FStore.NewProfile('Mine', Name, Why));
  AssertFalse(FStore.HasOriginal(Name));
  AssertFalse(FStore.RestoreOriginal(Name, Why));
  AssertTrue(Why <> '');
  { and a copy of an imported one neither }
  WriteText(FSrc + 'A.txt', HD650);
  AssertTrue(FStore.ImportFile(FSrc + 'A.txt', Name, Why));
  AssertTrue(FStore.Duplicate('A', Name, Why));
  AssertFalse(FStore.HasOriginal(Name));
end;

procedure TTestEqStore.AProfileIsExportedAsAFileThatReadsBack;
var
  Name, Why, Target: string;
  P, Q: TEqProfile;
begin
  WriteText(FSrc + 'A.txt', HD650);
  AssertTrue(FStore.ImportFile(FSrc + 'A.txt', Name, Why));
  Target := FDir + 'Out' + PathDelim + 'For a friend.txt';
  AssertTrue(FStore.ExportTo(Name, Target, Why));
  AssertTrue(FStore.Load(Name, P, Why));
  AssertTrue(EqProfileFromText(EqTextOfBytes(ReadFileBytes(Target)), Q, Why));
  AssertTrue(EqSameProfile(P, Q));
  AssertFalse('A profile that is not there', FStore.ExportTo('Nobody', Target, Why));
  { the store is as it was }
  AssertEquals('A', Names);
end;

procedure TTestEqStore.NamesAFileCannotHaveAreCleaned;
var
  Name, Why: string;
  P: TEqProfile;
begin
  AssertEquals('a b c', EqCleanName('a/b:c'));
  AssertEquals('What', EqCleanName('  What?  '));
  AssertEquals('AKG K701 (2019)', EqCleanName('AKG K701 (2019)'));
  AssertEquals('Profile', EqCleanName(''));
  AssertEquals('Profile', EqCleanName('???'));
  AssertEquals('Name', EqCleanName('Name...'));
  AssertEquals('_CON', EqCleanName('CON'));
  AssertEquals('_nul.x', EqCleanName('nul.x'));
  AssertEquals('Console', EqCleanName('Console'));
  AssertEquals('a b', EqCleanName('a' + #9 + #10 + 'b'));
  AssertEquals('Kopfhörer', EqCleanName('Kopfhörer'));
  AssertEquals(EQ_NAME_MAX, Length(EqCleanName(StringOfChar('x', 300))));
  { no way out of the store's folder }
  AssertTrue(FStore.Save('..\Escaped', EqFlatProfile, Why));
  AssertFalse('Nothing outside the folder', FileExists(FDir + 'Escaped.txt'));
  AssertEquals(1, FilesIn(FStore.Folder));
  AssertTrue(FStore.Load('..\Escaped', P, Why));
  { a long name still gets its number }
  AssertTrue(FStore.NewProfile(StringOfChar('y', 200), Name, Why));
  AssertTrue(FStore.NewProfile(StringOfChar('y', 200), Name, Why));
  AssertTrue('Within the limit: ' + IntToStr(Length(Name)), Length(Name) <= EQ_NAME_MAX);
  AssertEquals(' (2)', Copy(Name, Length(Name) - 3, 4));
end;

procedure TTestEqStore.AFileChangedByHandIsReadOrRefused;
var
  Why: string;
  P: TEqProfile;
begin
  { put into the folder by hand, in the tools' own form }
  ForceDirectories(FStore.Folder);
  WriteText(FStore.Folder + 'By hand.txt', #$EF#$BB#$BF + '# mine' + NL + 'Preamp: -2,5 dB' + NL +
    'Filter: ON PK Fc 440 Hz Gain 3 dB Q 2' + NL);
  WriteText(FStore.Folder + 'Broken.txt', 'Filter 1: ON PK Fc 100 Hz Gain 3 dB');
  WriteText(FStore.Folder + 'readme.md', 'not a profile');
  AssertEquals('Broken;By hand', Names);
  AssertTrue(FStore.Load('By hand', P, Why));
  AssertEquals(-2.5, P.PreampDB, 1e-9);
  AssertEquals(440.0, P.Left.Filters[0].Hz, 1e-9);
  AssertFalse(FStore.Load('Broken', P, Why));
  AssertTrue('The reason: ' + Why, Pos('without Q', Why) > 0);
  AssertTrue(EqDoesNothing(P, 48000));
end;

procedure TTestEqStore.TheChoiceOfADeviceIsRemembered;
var
  C, Copy_: TSoundChoices;
  One: TSoundChoice;
  I: Integer;
begin
  C := nil;
  AssertEquals('0|{0.0.0.00000000}.{abc}', SoundDeviceKey(0, '{0.0.0.00000000}.{abc}'));
  AssertTrue(SoundDeviceKey(0, 'x') <> SoundDeviceKey(1, 'x'));
  { a device nobody chose for: the tone control as its own switch says }
  One := SoundChoiceFor(C, 'dac', True);
  AssertEquals(SOUND_TONE, One.Mode);
  AssertEquals('', One.Profile);
  AssertEquals(SOUND_OFF, SoundChoiceFor(C, 'dac', False).Mode);
  SetSoundChoice(C, 'dac', SOUND_EQ, 'HD 650');
  SetSoundChoice(C, 'speakers', SOUND_TONE, '');
  AssertEquals(2, Length(C));
  One := SoundChoiceFor(C, 'dac', True);
  AssertEquals(SOUND_EQ, One.Mode);
  AssertEquals('HD 650', One.Profile);
  AssertEquals(SOUND_TONE, SoundChoiceFor(C, 'speakers', False).Mode);
  AssertEquals(-1, FindSoundChoice(C, 'DAC'));
  { another mode for a device keeps its profile for the next time }
  SetSoundChoice(C, 'dac', SOUND_OFF, '');
  One := SoundChoiceFor(C, 'dac', True);
  AssertEquals(SOUND_OFF, One.Mode);
  AssertEquals('HD 650', One.Profile);
  AssertEquals(2, Length(C));
  AssertEquals('The device chosen for last is at the end', 'dac', C[1].Device);
  { no device, no choice; a mode that is none is off }
  SetSoundChoice(C, '', SOUND_EQ, 'x');
  AssertEquals(2, Length(C));
  SetSoundChoice(C, 'odd', 7, '');
  AssertEquals(SOUND_OFF, SoundChoiceFor(C, 'odd', True).Mode);
  { a copy of the list is not changed with it }
  Copy_ := C;
  SetSoundChoice(C, 'speakers', SOUND_EQ, 'Room');
  AssertEquals(SOUND_TONE, SoundChoiceFor(Copy_, 'speakers', False).Mode);
  AssertEquals(SOUND_EQ, SoundChoiceFor(C, 'speakers', False).Mode);
  { the limit: the device chosen for longest ago goes }
  C := nil;
  for I := 1 to SOUND_CHOICE_MAX + 5 do
    SetSoundChoice(C, 'device ' + IntToStr(I), SOUND_TONE, '');
  AssertEquals(SOUND_CHOICE_MAX, Length(C));
  AssertEquals(-1, FindSoundChoice(C, 'device 5'));
  AssertTrue(FindSoundChoice(C, 'device 6') >= 0);
  AssertEquals('device ' + IntToStr(SOUND_CHOICE_MAX + 5), C[High(C)].Device);
end;

procedure TTestEqStore.TheChoicesFollowARenamedProfile;
var
  C, Copy_: TSoundChoices;
begin
  C := nil;
  SetSoundChoice(C, 'dac', SOUND_EQ, 'HD 650');
  SetSoundChoice(C, 'amp', SOUND_EQ, 'hd 650');
  SetSoundChoice(C, 'speakers', SOUND_EQ, 'Room');
  SetSoundChoice(C, 'tv', SOUND_TONE, '');
  Copy_ := C;
  RenameInSoundChoices(C, 'HD 650', 'Sennheiser');
  AssertEquals('Sennheiser', SoundChoiceFor(C, 'dac', False).Profile);
  AssertEquals('Without regard to capitals, as the store', 'Sennheiser', SoundChoiceFor(C, 'amp', False).Profile);
  AssertEquals('Room', SoundChoiceFor(C, 'speakers', False).Profile);
  AssertEquals(SOUND_EQ, SoundChoiceFor(C, 'dac', False).Mode);
  AssertEquals('A copy keeps what it had', 'HD 650', SoundChoiceFor(Copy_, 'dac', False).Profile);
  { deleted: the equalizer without a profile plays nothing }
  RenameInSoundChoices(C, 'Room', '');
  AssertEquals('', SoundChoiceFor(C, 'speakers', False).Profile);
  AssertEquals(SOUND_OFF, SoundChoiceFor(C, 'speakers', False).Mode);
  AssertEquals(SOUND_TONE, SoundChoiceFor(C, 'tv', False).Mode);
  RenameInSoundChoices(C, '', 'x');
  AssertEquals('', SoundChoiceFor(C, 'tv', False).Profile);
end;

procedure TTestEqStore.AChoiceAsALineOfTheSettings;
var
  C, Back: TSoundChoice;
  L: TSoundChoices;
  I: Integer;
begin
  C.Device := '0|{0.0.0.00000000}.{8d5b|a1}=x';
  C.Mode := SOUND_EQ;
  C.Profile := 'HD 650 (2)';
  AssertEquals('2|HD 650 (2)|0|{0.0.0.00000000}.{8d5b|a1}=x', SoundChoiceToText(C));
  AssertTrue(SoundChoiceFromText(SoundChoiceToText(C), Back));
  AssertEquals(C.Device, Back.Device);
  AssertEquals(C.Mode, Back.Mode);
  AssertEquals(C.Profile, Back.Profile);
  C.Mode := SOUND_TONE;
  C.Profile := '';
  AssertEquals('1||0|{0.0.0.00000000}.{8d5b|a1}=x', SoundChoiceToText(C));
  AssertTrue(SoundChoiceFromText(SoundChoiceToText(C), Back));
  AssertEquals('', Back.Profile);
  AssertEquals(SOUND_TONE, Back.Mode);
  { what is no choice }
  AssertFalse(SoundChoiceFromText('', Back));
  AssertFalse(SoundChoiceFromText('nonsense', Back));
  AssertFalse(SoundChoiceFromText('1|only two', Back));
  AssertFalse('No device', SoundChoiceFromText('1|Profile|', Back));
  AssertFalse('A mode that is none', SoundChoiceFromText('9|Profile|dac', Back));
  AssertFalse(SoundChoiceFromText('-1|Profile|dac', Back));
  AssertFalse(SoundChoiceFromText('x|Profile|dac', Back));
  AssertFalse('A device name without end', SoundChoiceFromText('1||' + StringOfChar('d', 2000), Back));
  { the equalizer without a profile is off; a name is cleaned }
  AssertTrue(SoundChoiceFromText('2||dac', Back));
  AssertEquals(SOUND_OFF, Back.Mode);
  AssertTrue(SoundChoiceFromText('2|a/b|dac', Back));
  AssertEquals('a b', Back.Profile);
  { a list from a file: doubles and nonsense go, the limit holds }
  L := nil;
  SetLength(L, 4);
  L[0].Device := 'dac'; L[0].Mode := SOUND_EQ; L[0].Profile := 'A';
  L[1].Device := '';    L[1].Mode := SOUND_TONE;
  L[2].Device := 'dac'; L[2].Mode := SOUND_TONE;
  L[3].Device := 'amp'; L[3].Mode := 12;
  SanitizeSoundChoices(L);
  AssertEquals(1, Length(L));
  AssertEquals('dac', L[0].Device);
  AssertEquals('The later choice for that device', SOUND_TONE, L[0].Mode);
  SetLength(L, SOUND_CHOICE_MAX + 3);
  for I := 0 to High(L) do
  begin
    L[I].Device := 'd' + IntToStr(I);
    L[I].Mode := SOUND_TONE;
    L[I].Profile := '';
  end;
  SanitizeSoundChoices(L);
  AssertEquals(SOUND_CHOICE_MAX, Length(L));
  AssertEquals('The latest stay', 'd' + IntToStr(SOUND_CHOICE_MAX + 2), L[High(L)].Device);
end;

procedure TTestEqStore.TheStoreHasItsLimit;
var
  I: Integer;
  Name, Why: string;
  P: TEqProfile;
begin
  ForceDirectories(FStore.Folder);
  for I := 1 to EQ_STORE_MAX do
    WriteText(FStore.Folder + Format('P%.3d.txt', [I]), 'Preamp: -1 dB');
  AssertFalse(FStore.NewProfile('One more', Name, Why));
  AssertTrue('The reason: ' + Why, Pos('the most', Why) > 0);
  AssertEquals('', Name);
  WriteText(FSrc + 'A.txt', HD650);
  AssertFalse(FStore.ImportFile(FSrc + 'A.txt', Name, Why));
  AssertFalse(FStore.Duplicate('P001', Name, Why));
  AssertFalse('Nothing was added', FStore.Exists('One more') or FStore.Exists('A'));
  AssertEquals('And no kept file without its profile', 0, FilesIn(FStore.Folder + EQ_ORIGINALS_DIR));
  { a profile that is there is still saved in place }
  P := EqFlatProfile;
  P.PreampDB := -7.0;
  AssertTrue(FStore.Save('P250', P, Why));
  AssertTrue(FStore.Load('P250', P, Why));
  AssertEquals(-7.0, P.PreampDB, 1e-9);
  { one goes, one may come }
  AssertTrue(FStore.Delete('P001', Why));
  AssertTrue(FStore.NewProfile('One more', Name, Why));
end;

{ a file put into the folder by hand under a name the store would clean
  cannot be read, renamed or deleted through its name: it is not listed }
procedure TTestEqStore.ANameTheStoreCannotUseIsNotListed;
var
  P: TEqProfile;
  Why: string;
  L: TStringList;
  I: Integer;
begin
  ForceDirectories(FStore.Folder);
  WriteText(FStore.Folder + 'Good.txt', 'Preamp: -1 dB');
  WriteText(FStore.Folder + ' Leading space.txt', 'Preamp: -1 dB');
  WriteText(FStore.Folder + 'Trailing space .txt', 'Preamp: -1 dB');
  WriteText(FStore.Folder + StringOfChar('x', 90) + '.txt', 'Preamp: -1 dB');
  WriteText(FStore.Folder + '.txt', 'Preamp: -1 dB');
  AssertEquals('Good', Names);
  { every name listed can be read }
  L := TStringList.Create;
  try
    FStore.List(L);
    for I := 0 to L.Count - 1 do AssertTrue(L[I], FStore.Load(L[I], P, Why));
  finally
    L.Free;
  end;
end;

{ a copy of a long name in a script of three bytes a character gets its
  number without a broken character }
procedure TTestEqStore.ALongNameInAnotherScriptKeepsItsCharacters;
var
  Base, Name, Why: string;
  I: Integer;
begin
  { one letter of one byte in front, so a cut by bytes falls inside a character }
  Base := 'a';
  for I := 1 to 75 do Base := Base + #$E9#$9F#$B3;   { a CJK character, 3 bytes }
  AssertTrue(FStore.NewProfile(Base, Name, Why));
  AssertTrue(FStore.NewProfile(Base, Name, Why));
  AssertTrue('Saved: ' + Why, FStore.Exists(Name));
  AssertEquals(' (2)', Copy(Name, Length(Name) - 3, 4));
  AssertEquals('Whole characters', Name, UTF8Encode(UTF8Decode(Name)));
  AssertEquals(EQ_NAME_MAX - 8 + 4, UTF8Length(Name));
end;

{ a kept original whose profile is gone is never taken for a new profile
  of that name }
procedure TTestEqStore.AKeptOriginalNeverGoesToAnotherProfile;
var
  Name, Why: string;
begin
  WriteText(FSrc + 'HD600.txt', HD650);
  AssertTrue(FStore.ImportFile(FSrc + 'HD600.txt', Name, Why));
  AssertTrue(FStore.HasOriginal('HD600'));
  { the profile's file deleted by hand }
  SysUtils.DeleteFile(FStore.Folder + 'HD600.txt');
  AssertTrue(FStore.NewProfile('HD600', Name, Why));
  AssertEquals('HD600', Name);
  AssertFalse('A new profile has no original', FStore.HasOriginal('HD600'));
  { the same by a rename onto that name }
  AssertTrue(FStore.ImportFile(FSrc + 'HD600.txt', Name, Why));
  AssertEquals('HD600 (2)', Name);
  SysUtils.DeleteFile(FStore.Folder + 'HD600 (2).txt');
  AssertTrue(FStore.NewProfile('Other', Name, Why));
  AssertTrue(FStore.Rename('Other', 'HD600 (2)', Why));
  AssertFalse(FStore.HasOriginal('HD600 (2)'));
end;

{ a device key with a line break cannot break the settings file; of two
  choices for one device the later one counts; the reserved names }
procedure TTestEqStore.TheChoicesTakeNoLineBreakAndKeepTheLatest;
var
  C: TSoundChoices;
  Back: TSoundChoice;
begin
  C := nil;
  SetSoundChoice(C, 'dac' + #13#10 + '[Remote]', SOUND_TONE, '');
  AssertEquals('Not taken', 0, Length(C));
  AssertFalse(SoundChoiceFromText('1||dac'#10'x', Back));
  AssertFalse(SoundChoiceFromText('1||dac'#9, Back));
  SetLength(C, 2);
  C[0].Device := 'dac'; C[0].Mode := SOUND_EQ; C[0].Profile := 'Old';
  C[1].Device := 'dac'; C[1].Mode := SOUND_TONE; C[1].Profile := '';
  SanitizeSoundChoices(C);
  AssertEquals(1, Length(C));
  AssertEquals('The later one', SOUND_TONE, C[0].Mode);
  AssertEquals('_COM0', EqCleanName('COM0'));
  AssertEquals('_lpt0', EqCleanName('lpt0'));
  AssertEquals('_CON .x', EqCleanName('CON .x'));
  AssertEquals('Conference', EqCleanName('Conference'));
end;

{ the hint of the arrow beside the EQ button: what plays now, behind the
  name of what the arrow chooses, never a bare "Off" that could be read as
  the button's own state }
procedure TTestEqStore.TheArrowSaysWhatPlays;
begin
  AssertEquals('EQ: off', SoundHintText(False, False, False, ''));
  AssertEquals('EQ: 5-band', SoundHintText(False, False, True, ''));
  AssertEquals('EQ: Sennheiser HD 650', SoundHintText(False, True, False, 'Sennheiser HD 650'));
  AssertEquals('A profile without a name', 'EQ: parametric', SoundHintText(False, True, False, ''));
  AssertEquals('Compared with off', 'EQ: off to compare (Ctrl+Shift+T)', SoundHintText(True, True, False, 'X'));
  AssertEquals('The parametric EQ comes before the 5-band one', 'EQ: X', SoundHintText(False, True, True, 'X'));
  { the profile's crossfeed is named with it }
  AssertEquals('EQ: Sundara, crossfeed medium', SoundHintText(False, True, False, 'Sundara', EQ_XFEED_MEDIUM));
  AssertEquals('EQ: parametric, crossfeed light', SoundHintText(False, True, False, '', EQ_XFEED_LIGHT));
  AssertEquals('None', 'EQ: Sundara', SoundHintText(False, True, False, 'Sundara', EQ_XFEED_OFF));
  AssertEquals('A strength that is none', 'EQ: Sundara', SoundHintText(False, True, False, 'Sundara', 7));
  AssertEquals('Not with the 5-band EQ', 'EQ: 5-band', SoundHintText(False, False, True, '', EQ_XFEED_STRONG));
  AssertEquals('Not when off', 'EQ: off', SoundHintText(False, False, False, 'Sundara', EQ_XFEED_STRONG));
  AssertEquals('Not while compared with off', 'EQ: off to compare (Ctrl+Shift+T)',
    SoundHintText(True, True, False, 'Sundara', EQ_XFEED_STRONG));
end;

{ saved, loaded, duplicated, exported and imported again, the crossfeed
  stays; Restore original goes back to the file as it came (none) }
procedure TTestEqStore.TheCrossfeedStaysWithItsProfile;
var
  P, Q: TEqProfile;
  N, Copy_, Back, Why: string;
begin
  WriteText(FSrc + 'Sundara.txt', HD650);
  AssertTrue(FStore.ImportFile(FSrc + 'Sundara.txt', N, Why));
  AssertTrue(FStore.Load(N, P, Why));
  AssertEquals('As it came', EQ_XFEED_OFF, P.Crossfeed);
  P.Crossfeed := EQ_XFEED_MEDIUM;
  AssertTrue(FStore.Save(N, P, Why));
  AssertTrue(FStore.Load(N, Q, Why));
  AssertEquals('Saved and loaded', EQ_XFEED_MEDIUM, Q.Crossfeed);
  AssertTrue(EqSameProfile(P, Q));
  AssertTrue(FStore.Duplicate(N, Copy_, Why));
  AssertTrue(FStore.Load(Copy_, Q, Why));
  AssertEquals('The copy', EQ_XFEED_MEDIUM, Q.Crossfeed);
  AssertTrue(FStore.ExportTo(N, FSrc + 'Out.txt', Why));
  AssertTrue(FStore.ImportFile(FSrc + 'Out.txt', Back, Why));
  AssertTrue(FStore.Load(Back, Q, Why));
  AssertEquals('Exported and imported', EQ_XFEED_MEDIUM, Q.Crossfeed);
  AssertTrue(FStore.RestoreOriginal(N, Why));
  AssertTrue(FStore.Load(N, Q, Why));
  AssertEquals('The original has none', EQ_XFEED_OFF, Q.Crossfeed);
end;

initialization
  RegisterTest(TTestEqStore);

end.
