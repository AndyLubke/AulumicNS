unit TestSettingsPane;

{ ==============================================================================
  Aulumic Converter tests - TestSettingsPane
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The settings column without a window: a format saved by an earlier version
  opens as the same format, and the sentence of the status line says what
  Start will make of the list - also when new files will get "(2)" in their
  names. The column also shortens a folder for the list (PathTail).
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, IniFiles, fpcunit, testregistry, ACSettingsPane, ACFileList, ACJobs, AuTheme;

type

  { TTestSettingsPane }

  TTestSettingsPane = class(TTestCase)
  private
    FPane: TConvertSettingsPane;
    FIni: TMemIniFile;
    procedure Load(const AFormat, APlace: Integer; const AFolder: string = ''; ARate: Integer = 0;
      ABits: Integer = 0; ADsd: Integer = 0);
    function CharWidth(const S: string): Single;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ASavedFormatOpensAsTheSameFormat;
    procedure TheSentenceSaysWhatStartMakes;
    procedure FilesOfTheSameFormatBesideTheOriginalsAreNamed;
    procedure APathIsShortenedFromItsStart;
    procedure TheResamplerIsAtItsBestWhenNothingWasChosen;
    procedure AulumicsThemeWinsOverTheStoredOne;
  end;

implementation

uses
  LazUTF8, AuAudioTypes, uOSUtils;

const
  SEC = 'Convert';
  DIR = 'C:\Music\Artist\Album\';

procedure TTestSettingsPane.SetUp;
begin
  FPane := TConvertSettingsPane.Create(nil);
  FIni := TMemIniFile.Create('');
end;

procedure TTestSettingsPane.TearDown;
begin
  FIni.Free;
  FPane.Free;
end;

procedure TTestSettingsPane.Load(const AFormat, APlace: Integer; const AFolder: string; ARate: Integer;
  ABits: Integer; ADsd: Integer);
begin
  FIni.WriteInteger(SEC, 'Format', AFormat);
  FIni.WriteInteger(SEC, 'Place', APlace);
  FIni.WriteString(SEC, 'Folder', AFolder);
  FIni.WriteInteger(SEC, 'Rate', ARate);
  FIni.WriteInteger(SEC, 'Bits', ABits);
  FIni.WriteInteger(SEC, 'DsdRate', ADsd);
  FPane.LoadFrom(FIni);
end;

function TTestSettingsPane.CharWidth(const S: string): Single;
begin
  Result := UTF8Length(S);
end;

{ The settings file holds the format by its place in the list of the
  earlier versions (FLAC, WAV, AIFF, DSF, APE); the box shows APE second }
procedure TTestSettingsPane.ASavedFormatOpensAsTheSameFormat;
const
  NAMES: array[0..4] of string = ('FLAC', 'WAV', 'AIFF', 'DSF', 'APE');
var
  F: Integer;
begin
  for F := 0 to 4 do
  begin
    Load(F, 0);
    AssertTrue(Format('format %d: %s', [F, FPane.Summary(['x.mp3', 'y.mp3'])]),
      Pos('become ' + NAMES[F] + ' files', FPane.Summary(['x.mp3', 'y.mp3'])) > 0);
    FPane.SaveTo(FIni);
    AssertEquals(Format('format %d is saved as it was', [F]), F, FIni.ReadInteger(SEC, 'Format', -1));
  end;
end;

procedure TTestSettingsPane.TheSentenceSaysWhatStartMakes;
begin
  AssertEquals('no files, no sentence', '', FPane.Summary([]));
  Load(0, 0);
  AssertEquals('7 files become FLAC files, same sample rate and bit depth, next to the originals.',
    FPane.Summary([DIR + '1.wav', DIR + '2.wav', DIR + '3.wav', DIR + '4.wav', DIR + '5.wav', DIR + '6.wav',
      DIR + '7.wav']));
  Load(4, 0);
  AssertEquals('one file, an APE file', '1 file becomes an APE file, same sample rate and bit depth, next to the original.',
    FPane.Summary([DIR + '1.wav']));
  { 48 kHz and 16 bit chosen, all in one folder }
  Load(1, 1, 'D:\Converted\', 2, 1);
  AssertEquals('2 files become WAV files, 48 kHz, 16 bit, in D:\Converted.',
    FPane.Summary([DIR + '1.flac', DIR + '2.flac']));
  { the two highest rates, stored after the others }
  Load(0, 0, '', 9);
  AssertEquals('1 file becomes a FLAC file, 705.6 kHz, same bit depth, next to the original.',
    PointNotation(FPane.Summary([DIR + '1.wav'])));
  Load(0, 0, '', 10);
  AssertEquals('1 file becomes a FLAC file, 768 kHz, same bit depth, next to the original.',
    FPane.Summary([DIR + '1.wav']));
  { a sub folder, the bit depth chosen alone }
  Load(2, 2, '', 0, 2);
  AssertEquals('2 files become AIFF files, same sample rate, 24 bit, in a sub folder "Converted" next to each original.',
    FPane.Summary([DIR + '1.flac', DIR + '2.flac']));
  { DSD: the rate box }
  Load(3, 0);
  AssertEquals('2 files become DSF files, same rate for DSD files, DSD64 for PCM files, next to the originals.',
    FPane.Summary([DIR + '1.flac', DIR + '2.flac']));
  Load(3, 0, '', 0, 0, 3);
  AssertEquals('2 files become DSF files, DSD256, next to the originals.',
    FPane.Summary([DIR + '1.flac', DIR + '2.flac']));
end;

{ A new file never takes the name of an original: one of the target's format
  that lands in its own folder gets "(2)", and the sentence says so }
procedure TTestSettingsPane.FilesOfTheSameFormatBesideTheOriginalsAreNamed;
var
  S: string;
begin
  Load(0, 0);
  S := FPane.Summary([DIR + '1.flac', DIR + '2.FLAC', DIR + '3.wav']);
  AssertTrue(S, Pos(' 2 of them are FLAC files already: their new files get "(2)" in their names.', S) > 0);
  S := FPane.Summary([DIR + '1.flac', DIR + '3.wav']);
  AssertTrue(S, Pos(' One of them is a FLAC file already: its new file gets "(2)" in its name.', S) > 0);
  S := FPane.Summary([DIR + '1.flac']);
  AssertTrue(S, Pos(' It is a FLAC file already, so the new one gets "(2)" in its name.', S) > 0);
  { AIFF files are written as .aiff: an .aif original keeps its own name }
  Load(2, 0);
  S := FPane.Summary([DIR + '1.aif']);
  AssertTrue(S, Pos('(2)', S) = 0);
  { a track of a cue sheet gets a name of its own }
  Load(0, 0);
  S := FPane.Summary([CueTrackPath(DIR + 'Album.flac', 3)]);
  AssertTrue(S, Pos('(2)', S) = 0);
  { a sub folder never meets an original }
  Load(0, 2);
  S := FPane.Summary([DIR + '1.flac']);
  AssertTrue(S, Pos('(2)', S) = 0);
  { one folder: only where it is the folder of the original }
  Load(0, 1, 'D:\Converted\');
  S := FPane.Summary([DIR + '1.flac']);
  AssertTrue(S, Pos('(2)', S) = 0);
  Load(0, 1, DIR);
  S := FPane.Summary([DIR + '1.flac']);
  AssertTrue(S, Pos('(2)', S) > 0);
end;

procedure TTestSettingsPane.TheResamplerIsAtItsBestWhenNothingWasChosen;
var
  S: TJobSettings;
  Why: string;
begin
  { a new column, and one loaded from a settings file without the key }
  AssertTrue(FPane.JobSettings(S, Why));
  AssertEquals('Ultra high (32-bit precision)', 0, S.Options.Resampler.Quality);
  Load(0, 0);
  AssertTrue(FPane.JobSettings(S, Why));
  AssertEquals('Ultra high after a file without the key', 0, S.Options.Resampler.Quality);
  { a choice that was saved stays }
  FIni.WriteInteger(SEC, 'Quality', 2);
  FPane.LoadFrom(FIni);
  AssertTrue(FPane.JobSettings(S, Why));
  AssertEquals('High as saved', 2, S.Options.Resampler.Quality);
end;

procedure TTestSettingsPane.APathIsShortenedFromItsStart;
const
  DOTS = #$E2#$80#$A6;
begin
  AssertEquals('it fits', 'C:\Music\Album', PathTail('C:\Music\Album', 14, @CharWidth));
  AssertEquals('whole folder names from the end', DOTS + '\Album\CD 1',
    PathTail('C:\Music\Artist\Album\CD 1', 12, @CharWidth));
  AssertEquals('as many as fit', DOTS + '\Artist\Album\CD 1',
    PathTail('C:\Music\Artist\Album\CD 1', 19, @CharWidth));
  AssertEquals('the end of a long last name', DOTS + 'Name',
    PathTail('C:\A very long folder Name', 5, @CharWidth));
  AssertEquals('letters of other alphabets stay whole', DOTS + 'αβγ',
    PathTail('C:\Музыка αβγ', 4, @CharWidth));
  AssertEquals('no room', DOTS, PathTail('C:\Music', 1, @CharWidth));
  AssertEquals('no width given', 'C:\Music', PathTail('C:\Music', 0, @CharWidth));
end;

{ a start from Aulumic brings Aulumic's theme and accent; a start by hand
  keeps what the converter stored; nonsense is passed over }
procedure TTestSettingsPane.AulumicsThemeWinsOverTheStoredOne;
var
  M, A: Integer;
begin
  ChooseStartTheme('1', '3', Ord(tmDark), 0, M, A);
  AssertEquals('Aulumic''s mode', Ord(tmLight), M);
  AssertEquals('Aulumic''s accent', 3, A);
  ChooseStartTheme('2', '5', Ord(tmLight), 1, M, A);
  AssertEquals('Follow Windows', Ord(tmSystem), M);
  AssertEquals(5, A);
  ChooseStartTheme('', '', Ord(tmLight), 4, M, A);
  AssertEquals('Started by hand: the stored mode', Ord(tmLight), M);
  AssertEquals('Started by hand: the stored accent', 4, A);
  ChooseStartTheme('7', 'x', Ord(tmSystem), 2, M, A);
  AssertEquals('A mode out of range: the stored one', Ord(tmSystem), M);
  AssertEquals('An accent that is no number: the stored one', 2, A);
  ChooseStartTheme('', '', 9, AccentCount, M, A);
  AssertEquals('Nothing valid: dark', Ord(tmDark), M);
  AssertEquals('Nothing valid: the first accent', 0, A);
  ChooseStartTheme('0', '', Ord(tmLight), 2, M, A);
  AssertEquals('A mode without an accent', Ord(tmDark), M);
  AssertEquals('keeps the stored accent', 2, A);
end;

initialization
  RegisterTest(TTestSettingsPane);

end.
