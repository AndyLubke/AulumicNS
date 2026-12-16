unit TestConverterLink;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestConverterLink
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The way to Aulumic Converter without starting it: whether it counts as
  there, the list file the files go across in, and the command line.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uConverterLink, AuAudioTypes, AuTheme;

type
  TTestConverterLink = class(TTestCase)
  private
    FDir: string;
    function FileText(const AFile: string): string;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheConverterIsLookedForBesideTheProgram;
    procedure AConverterThatIsNotThereIsNotOffered;
    procedure TheListHoldsEveryPathAsItIs;
    procedure EveryListHasItsOwnName;
    procedure TheCommandLineNamesTheListOnce;
    procedure StartingWithoutTheConverterSaysWhy;
  end;

implementation

procedure TTestConverterLink.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicNSTests-converter-' +
    IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(FDir);
  ConverterExeOverride := '';
end;

procedure TTestConverterLink.TearDown;
var
  SR: TSearchRec;
begin
  ConverterExeOverride := '';
  if FindFirst(FDir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then DeleteFile(FDir + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(FDir));
end;

function TTestConverterLink.FileText(const AFile: string): string;
var
  F: TFileStream;
begin
  Result := '';
  F := TFileStream.Create(AFile, fmOpenRead or fmShareDenyWrite);
  try
    SetLength(Result, F.Size);
    if F.Size > 0 then F.ReadBuffer(Result[1], F.Size);
  finally
    F.Free;
  end;
end;

procedure TTestConverterLink.TheConverterIsLookedForBesideTheProgram;
begin
  AssertEquals(ExtractFilePath(ParamStr(0)) + 'AulumicConverter.exe', ConverterExePath);
end;

procedure TTestConverterLink.AConverterThatIsNotThereIsNotOffered;
var
  F: TFileStream;
begin
  ConverterExeOverride := FDir + 'AulumicConverter.exe';
  AssertFalse('not there', ConverterAvailable);
  F := TFileStream.Create(ConverterExeOverride, fmCreate);
  F.Free;
  AssertTrue('there', ConverterAvailable);
  { a folder of that name is no program }
  DeleteFile(ConverterExeOverride);
  ForceDirectories(ConverterExeOverride);
  AssertFalse('a folder', ConverterAvailable);
  RemoveDir(ConverterExeOverride);
end;

procedure TTestConverterLink.TheListHoldsEveryPathAsItIs;
var
  L: TStringList;
  Name, Cue: string;
begin
  Cue := CueTrackPath('D:\Música\Ålbum\Image.flac', 3);
  L := TStringList.Create;
  try
    L.Add('D:\Música\Ålbum\01 Canción.flac');
    L.Add('');
    L.Add(Cue);
    L.Add('\\server\share\Музыка\Трек.dsf');
    AssertTrue('written', WriteConverterList(L, Name, FDir));
    AssertEquals('in the folder asked for', FDir, ExtractFilePath(Name));
    AssertEquals('its name begins as the converter expects', CONVERTER_LIST_PREFIX,
      Copy(ExtractFileName(Name), 1, Length(CONVERTER_LIST_PREFIX)));
    AssertEquals('.txt', ExtractFileExt(Name));
    AssertEquals('UTF-8, a path a line, no empty line',
      'D:\Música\Ålbum\01 Canción.flac'#13#10 + Cue + #13#10'\\server\share\Музыка\Трек.dsf'#13#10,
      FileText(Name));
  finally
    L.Free;
  end;
end;

procedure TTestConverterLink.EveryListHasItsOwnName;
var
  L: TStringList;
  A, B: string;
begin
  L := TStringList.Create;
  try
    L.Add('C:\a.flac');
    AssertTrue(WriteConverterList(L, A, FDir));
    AssertTrue(WriteConverterList(L, B, FDir));
    AssertTrue('two names', A <> B);
    AssertTrue('both there', FileExists(A) and FileExists(B));
    { a folder that is not there: no list, and it says so }
    AssertFalse(WriteConverterList(L, A, FDir + 'nowhere'));
    AssertEquals('', A);
  finally
    L.Free;
  end;
end;

procedure TTestConverterLink.TheCommandLineNamesTheListOnce;
begin
  ConverterExeOverride := 'C:\Program Files\Aulumic\AulumicConverter.exe';
  AssertEquals('"C:\Program Files\Aulumic\AulumicConverter.exe"', ConverterCommandLine(''));
  AssertEquals('"C:\Program Files\Aulumic\AulumicConverter.exe" "--list-once=C:\Temp folder\AulumicConvert_1.txt"',
    ConverterCommandLine('C:\Temp folder\AulumicConvert_1.txt'));
  { Aulumic's theme goes along: the mode in TAuThemeMode's order, the accent }
  AssertEquals('"C:\Program Files\Aulumic\AulumicConverter.exe" --theme=1 --accent=3 ' +
    '"--list-once=C:\Temp folder\AulumicConvert_1.txt"',
    ConverterCommandLine('C:\Temp folder\AulumicConvert_1.txt', Ord(tmLight), 3));
  AssertEquals('"C:\Program Files\Aulumic\AulumicConverter.exe" --theme=2 --accent=0',
    ConverterCommandLine('', Ord(tmSystem), 0));
end;

procedure TTestConverterLink.StartingWithoutTheConverterSaysWhy;
var
  L: TStringList;
  Why: string;
  SR: TSearchRec;
  Lists: Integer;
begin
  ConverterExeOverride := FDir + 'AulumicConverter.exe';
  L := TStringList.Create;
  try
    L.Add('C:\a.flac');
    AssertFalse(StartConverter(L, Why));
    AssertTrue('a reason', Why <> '');
    AssertFalse(StartConverter(nil, Why));
  finally
    L.Free;
  end;
  { nothing was written for a converter that is not there }
  Lists := 0;
  if FindFirst(FDir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then Inc(Lists);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  AssertEquals(0, Lists);
end;

initialization
  RegisterTest(TTestConverterLink);

end.