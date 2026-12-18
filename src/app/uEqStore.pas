unit uEqStore;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - uEqStore
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The equalizer's profiles and the choice of sound per output device.

  The profiles. Each is a text file "<name>.txt" in one folder, in the form
  Equalizer APO reads (AuEqText), so a file can be looked at, copied away or
  put there by hand. A profile is known by its name, which is its file name:
  names differ without regard to capitals and hold no character a file name
  cannot. An imported file is read, checked and written anew in the store's
  own form; the file as it was imported is kept beside it (the folder
  "Originals"), so a profile that was edited can be put back to what was
  imported. Nothing here touches the file a profile was imported from, and
  nothing raises: every call answers False with the reason.

  The choice per device. What plays through a device - nothing, the tone
  control or the equalizer with one profile - is remembered for that device
  (TSoundChoices; the settings keep them). A device nobody chose for has no
  entry.
  =============================================================================}

interface

uses
  Classes, SysUtils, AuParamEq;

const
  SOUND_OFF  = 0;
  SOUND_TONE = 1;
  SOUND_EQ   = 2;

  EQ_NAME_MAX      = 80;     // characters of a profile's name
  EQ_STORE_MAX     = 500;    // profiles that are listed
  SOUND_CHOICE_MAX = 50;     // devices that are remembered

  EQ_FILE_EXT      = '.txt';
  EQ_ORIGINALS_DIR = 'Originals';

type
  { what plays through one output device }
  TSoundChoice = record
    Device: string;      // the device's key (output interface and id)
    Mode: Integer;       // SOUND_*
    Profile: string;     // the equalizer's profile ('' = none chosen yet)
  end;
  TSoundChoices = array of TSoundChoice;

  { TEqStore }
  TEqStore = class
  private
    FFolder: string;
    function FileOf(const AName: string): string;
    function OriginalOf(const AName: string): string;
    function WriteText(const AFile, AText: string; out AWhy: string): Boolean;
    function ReadBytes(const AFile: string; out ABytes: TBytes; out AWhy: string): Boolean;
  public
    constructor Create(const AFolder: string);
    property Folder: string read FFolder;
    { the names of the profiles, in the order of the alphabet }
    procedure List(ANames: TStrings);
    function Exists(const AName: string): Boolean;
    function Load(const AName: string; out AProfile: TEqProfile; out AWhy: string): Boolean;
    { writes the profile under this name (a new one, or in place of the one there) }
    function Save(const AName: string; const AProfile: TEqProfile; out AWhy: string): Boolean;
    { Reads a file as a profile and takes it into the store under the name
      of the file (with a number when that name is taken). ANotes (may be
      nil) gets what was passed over. }
    function ImportFile(const AFile: string; out AName, AWhy: string; ANotes: TStrings = nil): Boolean;
    { the profile a file holds, read as an import reads it; nothing is stored }
    function ReadFile(const AFile: string; out AProfile: TEqProfile; out AWhy: string;
      ANotes: TStrings = nil): Boolean;
    { writes the profile to a file outside the store }
    function ExportTo(const AName, AFile: string; out AWhy: string): Boolean;
    function Rename(const AOld, ANew: string; out AWhy: string): Boolean;
    function Delete(const AName: string; out AWhy: string): Boolean;
    { a copy under a new name ("<name> (2)") }
    function Duplicate(const AName: string; out ANewName, AWhy: string): Boolean;
    { a new profile that does nothing, under a free name made from ABase }
    function NewProfile(const ABase: string; out AName, AWhy: string): Boolean;
    { whether the file a profile was imported from is kept, and the profile
      put back to it }
    function HasOriginal(const AName: string): Boolean;
    function RestoreOriginal(const AName: string; out AWhy: string): Boolean;
    { ABase, or ABase with the first number that makes it free }
    function UniqueName(const ABase: string): string;
  end;

{ A text as a profile's name: without what a file name cannot hold, at most
  EQ_NAME_MAX characters, never empty. }
function EqCleanName(const AText: string): string;

{ the key of an output device for the choices }
function SoundDeviceKey(AOutputApi: Integer; const ADeviceId: string): string;
{ the index of a device's choice (-1 = nobody chose for it) }
function FindSoundChoice(const AChoices: TSoundChoices; const ADevice: string): Integer;
{ What plays through a device: its remembered choice, or - for a device
  nobody chose for - the tone control as its own switch says (ATonePlays),
  with no profile. }
function SoundChoiceFor(const AChoices: TSoundChoices; const ADevice: string; ATonePlays: Boolean): TSoundChoice;
{ Remembers the choice for a device; the device chosen for last is at the
  end, and the longest ago goes when SOUND_CHOICE_MAX are kept. }
procedure SetSoundChoice(var AChoices: TSoundChoices; const ADevice: string; AMode: Integer; const AProfile: string);
{ The mode after the tone control's own switch was set from outside (the
  remote control): on is the tone control in place of anything else; off
  ends the tone control and leaves the equalizer or Off as it is. }
function SoundModeAfterTone(ACurrent: Integer; AToneOn: Boolean): Integer;
{ the hint of the arrow beside the EQ button: what plays now ("EQ: off",
  "EQ: 5-band", "EQ: <profile>", with the profile's crossfeed behind it:
  "EQ: <profile>, crossfeed medium"), during Compare with off that it is
  off for a moment }
function SoundHintText(ACompare, AEqOn, AToneOn: Boolean; const AProfile: string;
  ACrossfeed: Integer = 0): string;
{ a profile was renamed or deleted (ANew = ''): the choices follow }
procedure RenameInSoundChoices(var AChoices: TSoundChoices; const AOld, ANew: string);
{ one choice as a line of the settings, and back (False: no choice) }
function SoundChoiceToText(const AChoice: TSoundChoice): string;
function SoundChoiceFromText(const AText: string; out AChoice: TSoundChoice): Boolean;
{ brings every choice into its range and takes out what is none }
procedure SanitizeSoundChoices(var AChoices: TSoundChoices);

implementation

uses
  LazUTF8, AuEqText, uOSUtils;

const
  FORBIDDEN = ['\', '/', ':', '*', '?', '"', '<', '>', '|'];
  RESERVED: array[0..23] of string = ('CON', 'PRN', 'AUX', 'NUL', 'COM0', 'COM1', 'COM2', 'COM3', 'COM4', 'COM5',
    'COM6', 'COM7', 'COM8', 'COM9', 'LPT0', 'LPT1', 'LPT2', 'LPT3', 'LPT4', 'LPT5', 'LPT6', 'LPT7', 'LPT8', 'LPT9');

function EqCleanName(const AText: string): string;
var
  I: Integer;
  S, Stem: string;
begin
  S := '';
  for I := 1 to Length(AText) do
    if (AText[I] >= ' ') and (AText[I] <> #127) and not (AText[I] in FORBIDDEN) then S := S + AText[I]
    else if (S <> '') and (S[Length(S)] <> ' ') then S := S + ' ';
  S := Trim(S);
  if UTF8Length(S) > EQ_NAME_MAX then S := Trim(UTF8Copy(S, 1, EQ_NAME_MAX));
  { Windows takes no name that ends with a full stop }
  while (S <> '') and ((S[Length(S)] = '.') or (S[Length(S)] = ' ')) do SetLength(S, Length(S) - 1);
  { a device name is reserved also before a dot and spaces ("CON .x") }
  Stem := S;
  if Pos('.', Stem) > 0 then Stem := Copy(Stem, 1, Pos('.', Stem) - 1);
  Stem := Trim(Stem);
  for I := 0 to High(RESERVED) do
    if SameText(Stem, RESERVED[I]) then
    begin
      S := '_' + S;
      Break;
    end;
  if S = '' then S := 'Profile';
  Result := S;
end;

{ ---- TEqStore ---- }

constructor TEqStore.Create(const AFolder: string);
begin
  inherited Create;
  FFolder := IncludeTrailingPathDelimiter(AFolder);
end;

function TEqStore.FileOf(const AName: string): string;
begin
  Result := FFolder + EqCleanName(AName) + EQ_FILE_EXT;
end;

function TEqStore.OriginalOf(const AName: string): string;
begin
  Result := FFolder + EQ_ORIGINALS_DIR + PathDelim + EqCleanName(AName) + EQ_FILE_EXT;
end;

function TEqStore.WriteText(const AFile, AText: string; out AWhy: string): Boolean;
var
  M: TMemoryStream;
begin
  Result := False;
  AWhy := '';
  try
    if not ForceDirectories(ExtractFilePath(AFile)) then
    begin
      AWhy := 'The folder ' + ExtractFilePath(AFile) + ' cannot be made.';
      Exit;
    end;
    M := TMemoryStream.Create;
    try
      if AText <> '' then M.WriteBuffer(AText[1], Length(AText));
      M.Position := 0;
      Result := SaveStreamAtomic(M, AFile, AWhy, False);
    finally
      M.Free;
    end;
  except
    on E: Exception do
    begin
      Result := False;
      AWhy := E.Message;
    end;
  end;
  if (not Result) and (AWhy = '') then AWhy := 'The file could not be written.';
end;

function TEqStore.ReadBytes(const AFile: string; out ABytes: TBytes; out AWhy: string): Boolean;
var
  F: TFileStream;
begin
  Result := False;
  AWhy := '';
  ABytes := nil;
  try
    F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyNone);
    try
      if F.Size > 2 * EQ_TEXT_MAX_BYTES then
      begin
        AWhy := 'The file is too large to be an EQ profile.';
        Exit;
      end;
      SetLength(ABytes, F.Size);
      if F.Size > 0 then F.ReadBuffer(ABytes[0], F.Size);
      Result := True;
    finally
      F.Free;
    end;
  except
    on E: Exception do AWhy := 'The file cannot be read: ' + E.Message;
  end;
end;

procedure TEqStore.List(ANames: TStrings);
var
  SR: TSearchRec;
  SL: TStringList;
begin
  ANames.Clear;
  SL := TStringList.Create;
  try
    if FindFirst(FFolder + '*' + EQ_FILE_EXT, faAnyFile and not faDirectory, SR) = 0 then
    try
      repeat
        if SL.Count >= EQ_STORE_MAX then Break;
        { (a name the store would clean - put there by hand - could not be
          read through itself: it is left out) }
        if SameText(ExtractFileExt(SR.Name), EQ_FILE_EXT) and
           (EqCleanName(ChangeFileExt(SR.Name, '')) = ChangeFileExt(SR.Name, '')) then
          SL.Add(ChangeFileExt(SR.Name, ''));
      until FindNext(SR) <> 0;
    finally
      SysUtils.FindClose(SR);
    end;
    SL.Sort;
    ANames.AddStrings(SL);
  finally
    SL.Free;
  end;
end;

function TEqStore.Exists(const AName: string): Boolean;
begin
  Result := FileExists(FileOf(AName));
end;

function TEqStore.Load(const AName: string; out AProfile: TEqProfile; out AWhy: string): Boolean;
var
  B: TBytes;
begin
  AProfile := EqFlatProfile;
  if not Exists(AName) then
  begin
    AWhy := 'The profile "' + AName + '" is not there.';
    Exit(False);
  end;
  B := nil;
  Result := ReadBytes(FileOf(AName), B, AWhy) and EqProfileFromText(EqTextOfBytes(B), AProfile, AWhy);
  if not Result then AProfile := EqFlatProfile;
end;

function TEqStore.Save(const AName: string; const AProfile: TEqProfile; out AWhy: string): Boolean;
var
  L: TStringList;
  Full: Boolean;
begin
  { one more profile only while the store has room }
  if not Exists(AName) then
  begin
    L := TStringList.Create;
    try
      List(L);
      Full := L.Count >= EQ_STORE_MAX;
    finally
      L.Free;
    end;
    if Full then
    begin
      AWhy := Format('The parametric EQ holds %d profiles, which is the most.', [EQ_STORE_MAX]);
      Exit(False);
    end;
    { a file kept of an earlier profile of this name belongs to no profile now }
    SysUtils.DeleteFile(OriginalOf(AName));
  end;
  Result := WriteText(FileOf(AName), EqProfileToText(AProfile), AWhy);
end;

function TEqStore.UniqueName(const ABase: string): string;
var
  Base: string;
  N: Integer;
begin
  Base := EqCleanName(ABase);
  Result := Base;
  N := 2;
  { room for the number inside the longest name, cut by characters }
  if UTF8Length(Base) > EQ_NAME_MAX - 8 then Base := Trim(UTF8Copy(Base, 1, EQ_NAME_MAX - 8));
  while Exists(Result) and (N < 10000) do
  begin
    Result := Format('%s (%d)', [Base, N]);
    Inc(N);
  end;
end;

function TEqStore.ImportFile(const AFile: string; out AName, AWhy: string; ANotes: TStrings): Boolean;
var
  B: TBytes;
  P: TEqProfile;
  Text, Dummy: string;
begin
  Result := False;
  AName := '';
  if not ReadBytes(AFile, B, AWhy) then Exit;
  Text := EqTextOfBytes(B);
  if not EqProfileFromText(Text, P, AWhy, ANotes) then Exit;
  AName := UniqueName(EqNameOfFile(AFile));
  if not Save(AName, P, AWhy) then
  begin
    AName := '';
    Exit;
  end;
  { the file as it came, for "put back to what was imported"; the profile
    is there without it too }
  WriteText(OriginalOf(AName), Text, Dummy);
  Result := True;
end;

function TEqStore.ReadFile(const AFile: string; out AProfile: TEqProfile; out AWhy: string;
  ANotes: TStrings): Boolean;
var
  B: TBytes;
begin
  AProfile := EqFlatProfile;
  B := nil;
  Result := ReadBytes(AFile, B, AWhy) and EqProfileFromText(EqTextOfBytes(B), AProfile, AWhy, ANotes);
end;

function TEqStore.ExportTo(const AName, AFile: string; out AWhy: string): Boolean;
var
  P: TEqProfile;
begin
  Result := Load(AName, P, AWhy) and WriteText(AFile, EqProfileToText(P), AWhy);
end;

function TEqStore.Rename(const AOld, ANew: string; out AWhy: string): Boolean;
var
  NewName: string;
begin
  Result := False;
  AWhy := '';
  NewName := EqCleanName(ANew);
  if not Exists(AOld) then
  begin
    AWhy := 'The profile "' + AOld + '" is not there.';
    Exit;
  end;
  if SameFileName(FileOf(AOld), FileOf(NewName)) then
  begin
    { the same name, or only other capitals }
    if (FileOf(AOld) <> FileOf(NewName)) and not RenameFile(FileOf(AOld), FileOf(NewName)) then
    begin
      AWhy := 'The profile could not be renamed: ' + SysErrorMessage(GetLastOSError);
      Exit(False);
    end;
    if FileExists(OriginalOf(AOld)) and (OriginalOf(AOld) <> OriginalOf(NewName)) then
      RenameFile(OriginalOf(AOld), OriginalOf(NewName));
    Exit(True);
  end;
  if Exists(NewName) then
  begin
    AWhy := 'A profile "' + NewName + '" is there already.';
    Exit;
  end;
  if not RenameFile(FileOf(AOld), FileOf(NewName)) then
  begin
    AWhy := 'The profile could not be renamed: ' + SysErrorMessage(GetLastOSError);
    Exit;
  end;
  { the kept original goes with the profile; one that was there under the
    new name belongs to no profile now; one that cannot be moved is not
    left behind to be taken for a later profile of the old name }
  SysUtils.DeleteFile(OriginalOf(NewName));
  if FileExists(OriginalOf(AOld)) and not RenameFile(OriginalOf(AOld), OriginalOf(NewName)) then
    SysUtils.DeleteFile(OriginalOf(AOld));
  Result := True;
end;

function TEqStore.Delete(const AName: string; out AWhy: string): Boolean;
begin
  AWhy := '';
  if not Exists(AName) then Exit(True);
  Result := SysUtils.DeleteFile(FileOf(AName));
  if not Result then
  begin
    AWhy := 'The profile could not be deleted: ' + SysErrorMessage(GetLastOSError);
    Exit;
  end;
  SysUtils.DeleteFile(OriginalOf(AName));
end;

function TEqStore.Duplicate(const AName: string; out ANewName, AWhy: string): Boolean;
var
  P: TEqProfile;
begin
  ANewName := '';
  Result := Load(AName, P, AWhy);
  if not Result then Exit;
  ANewName := UniqueName(AName);
  Result := Save(ANewName, P, AWhy);
  if not Result then ANewName := '';
end;

function TEqStore.NewProfile(const ABase: string; out AName, AWhy: string): Boolean;
begin
  AName := UniqueName(ABase);
  Result := Save(AName, EqFlatProfile, AWhy);
  if not Result then AName := '';
end;

function TEqStore.HasOriginal(const AName: string): Boolean;
begin
  Result := Exists(AName) and FileExists(OriginalOf(AName));
end;

function TEqStore.RestoreOriginal(const AName: string; out AWhy: string): Boolean;
var
  B: TBytes;
  P: TEqProfile;
begin
  Result := False;
  if not HasOriginal(AName) then
  begin
    AWhy := 'The file this profile was imported from is not kept.';
    Exit;
  end;
  if not ReadBytes(OriginalOf(AName), B, AWhy) then Exit;
  if not EqProfileFromText(EqTextOfBytes(B), P, AWhy) then Exit;
  Result := Save(AName, P, AWhy);
end;

{ ---- the choice per device ---- }

{ a line break or another control character: it would break the line of
  the settings file }
function HasControlChars(const S: string): Boolean;
var
  I: Integer;
begin
  for I := 1 to Length(S) do
    if S[I] < ' ' then Exit(True);
  Result := False;
end;

{ a profile's name as it is stored with a choice: clean, or none }
function EqCleanNameOrEmpty(const AText: string): string;
begin
  if Trim(AText) = '' then Result := '' else Result := EqCleanName(AText);
end;

function SoundDeviceKey(AOutputApi: Integer; const ADeviceId: string): string;
begin
  Result := IntToStr(AOutputApi) + '|' + ADeviceId;
end;

function FindSoundChoice(const AChoices: TSoundChoices; const ADevice: string): Integer;
var
  I: Integer;
begin
  for I := 0 to High(AChoices) do
    if AChoices[I].Device = ADevice then Exit(I);
  Result := -1;
end;

function SoundChoiceFor(const AChoices: TSoundChoices; const ADevice: string; ATonePlays: Boolean): TSoundChoice;
var
  I: Integer;
begin
  I := FindSoundChoice(AChoices, ADevice);
  if I >= 0 then Exit(AChoices[I]);
  Result := Default(TSoundChoice);
  Result.Device := ADevice;
  if ATonePlays then Result.Mode := SOUND_TONE else Result.Mode := SOUND_OFF;
end;

procedure SetSoundChoice(var AChoices: TSoundChoices; const ADevice: string; AMode: Integer; const AProfile: string);
var
  I, N: Integer;
  C: TSoundChoice;
begin
  if (ADevice = '') or HasControlChars(ADevice) then Exit;
  { (a list of its own: the caller's record may share it with a copy) }
  SetLength(AChoices, Length(AChoices));
  C.Device := ADevice;
  C.Mode := AMode;
  C.Profile := AProfile;
  if (C.Mode < SOUND_OFF) or (C.Mode > SOUND_EQ) then C.Mode := SOUND_OFF;
  I := FindSoundChoice(AChoices, ADevice);
  if I >= 0 then
  begin
    { a device's profile is remembered while another mode is chosen for it }
    if (AProfile = '') and (AMode <> SOUND_EQ) then C.Profile := AChoices[I].Profile;
    for N := I to High(AChoices) - 1 do AChoices[N] := AChoices[N + 1];
    SetLength(AChoices, Length(AChoices) - 1);
  end;
  while Length(AChoices) >= SOUND_CHOICE_MAX do
  begin
    for N := 0 to High(AChoices) - 1 do AChoices[N] := AChoices[N + 1];
    SetLength(AChoices, Length(AChoices) - 1);
  end;
  SetLength(AChoices, Length(AChoices) + 1);
  AChoices[High(AChoices)] := C;
end;

function SoundModeAfterTone(ACurrent: Integer; AToneOn: Boolean): Integer;
begin
  if AToneOn then Result := SOUND_TONE
  else if ACurrent = SOUND_TONE then Result := SOUND_OFF
  else Result := ACurrent;
end;

function SoundHintText(ACompare, AEqOn, AToneOn: Boolean; const AProfile: string;
  ACrossfeed: Integer): string;
begin
  if ACompare then Result := 'EQ: off to compare (Ctrl+Shift+T)'
  else if AEqOn then
  begin
    if AProfile <> '' then Result := 'EQ: ' + AProfile else Result := 'EQ: parametric';
    if (ACrossfeed > EQ_XFEED_OFF) and (ACrossfeed <= EQ_XFEED_STRONG) then
      Result := Result + ', crossfeed ' + EqCrossfeedName(ACrossfeed);
  end
  else if AToneOn then Result := 'EQ: 5-band'
  else Result := 'EQ: off';
end;

procedure RenameInSoundChoices(var AChoices: TSoundChoices; const AOld, ANew: string);
var
  I: Integer;
begin
  if AOld = '' then Exit;
  SetLength(AChoices, Length(AChoices));
  for I := 0 to High(AChoices) do
    if SameText(AChoices[I].Profile, AOld) then
    begin
      AChoices[I].Profile := ANew;
      { the equalizer without a profile plays nothing: off }
      if (ANew = '') and (AChoices[I].Mode = SOUND_EQ) then AChoices[I].Mode := SOUND_OFF;
    end;
end;

function SoundChoiceToText(const AChoice: TSoundChoice): string;
begin
  { a profile's name holds no "|"; the device's key comes last and may }
  Result := IntToStr(AChoice.Mode) + '|' + EqCleanNameOrEmpty(AChoice.Profile) + '|' + AChoice.Device;
end;

function SoundChoiceFromText(const AText: string; out AChoice: TSoundChoice): Boolean;
var
  P1, P2: Integer;
  Rest: string;
begin
  Result := False;
  AChoice := Default(TSoundChoice);
  P1 := Pos('|', AText);
  if P1 < 2 then Exit;
  Rest := Copy(AText, P1 + 1, MaxInt);
  P2 := Pos('|', Rest);
  if P2 = 0 then Exit;
  AChoice.Mode := StrToIntDef(Copy(AText, 1, P1 - 1), -1);
  if (AChoice.Mode < SOUND_OFF) or (AChoice.Mode > SOUND_EQ) then Exit;
  AChoice.Profile := EqCleanNameOrEmpty(Copy(Rest, 1, P2 - 1));
  AChoice.Device := Copy(Rest, P2 + 1, MaxInt);
  if (AChoice.Device = '') or (Length(AChoice.Device) > 1000) or HasControlChars(AChoice.Device) then Exit;
  if (AChoice.Mode = SOUND_EQ) and (AChoice.Profile = '') then AChoice.Mode := SOUND_OFF;
  Result := True;
end;

procedure SanitizeSoundChoices(var AChoices: TSoundChoices);
var
  I, N: Integer;
  Good: TSoundChoices;
  C: TSoundChoice;
begin
  Good := nil;
  C := Default(TSoundChoice);
  { of two choices for one device the later one counts, as SetSoundChoice
    puts the newest last }
  for I := High(AChoices) downto 0 do
    if SoundChoiceFromText(SoundChoiceToText(AChoices[I]), C) and (FindSoundChoice(Good, C.Device) < 0) then
    begin
      N := Length(Good);
      SetLength(Good, N + 1);
      Good[N] := C;
    end;
  { back into their order }
  for I := 0 to Length(Good) div 2 - 1 do
  begin
    C := Good[I];
    Good[I] := Good[High(Good) - I];
    Good[High(Good) - I] := C;
  end;
  while Length(Good) > SOUND_CHOICE_MAX do
  begin
    for N := 0 to High(Good) - 1 do Good[N] := Good[N + 1];
    SetLength(Good, Length(Good) - 1);
  end;
  AChoices := Good;
end;

end.
