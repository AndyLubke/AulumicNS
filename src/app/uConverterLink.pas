unit uConverterLink;

{ ==============================================================================
  AulumicNS - uConverterLink
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The way to Aulumic Converter, a program of its own that lies beside this
  one: whether it is there, and starting it with a list of files.

  The files go across as a text file in the temporary folder (UTF-8, one path
  a line; a track of a cue sheet as its path with the track number), named so
  that the converter knows it may delete it after reading. No music file is
  opened here.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  CONVERTER_EXE = 'AulumicConverter.exe';
  { the name of a list file begins and ends like this; the converter deletes
    only such a file }
  CONVERTER_LIST_PREFIX = 'AulumicConvert_';
  CONVERTER_LIST_EXT = '.txt';

var
  { tests: another place to look for the converter ('': beside the program) }
  ConverterExeOverride: string = '';

{ the full name of the converter's program file, there or not }
function ConverterExePath: string;
function ConverterAvailable: Boolean;
{ Writes the paths into a new list file in AFolder ('': the temporary folder).
  False when it cannot be written. }
function WriteConverterList(APaths: TStrings; out AFile: string; const AFolder: string = ''): Boolean;
{ the command line that starts the converter with this list ('': an empty
  list) and, when ATheme is 0 or more, in that theme mode (TAuThemeMode's
  order) with that accent: the converter then looks as Aulumic does }
function ConverterCommandLine(const AListFile: string; ATheme: Integer = -1;
  AAccent: Integer = 0): string;
{ Starts the converter with these files (nil or none: with an empty list).
  False with AWhy when it could not be started. }
function StartConverter(APaths: TStrings; out AWhy: string): Boolean;

implementation

uses
  Windows, AuTheme;

var
  ListCount: Integer = 0;

function ConverterExePath: string;
begin
  if ConverterExeOverride <> '' then Result := ConverterExeOverride
  else Result := ExtractFilePath(ParamStr(0)) + CONVERTER_EXE;
end;

function ConverterAvailable: Boolean;
begin
  Result := FileExists(ConverterExePath);
end;

function WriteConverterList(APaths: TStrings; out AFile: string; const AFolder: string): Boolean;
var
  Dir, Text: string;
  F: TFileStream;
  I: Integer;
begin
  Result := False;
  AFile := '';
  if AFolder <> '' then Dir := IncludeTrailingPathDelimiter(AFolder)
  else Dir := IncludeTrailingPathDelimiter(GetTempDir(False));
  Inc(ListCount);
  AFile := Dir + Format('%s%d_%d_%d%s', [CONVERTER_LIST_PREFIX, GetProcessID, GetTickCount64, ListCount,
    CONVERTER_LIST_EXT]);
  Text := '';
  for I := 0 to APaths.Count - 1 do
    if APaths[I] <> '' then Text := Text + APaths[I] + #13#10;
  try
    F := TFileStream.Create(AFile, fmCreate);
    try
      if Text <> '' then F.WriteBuffer(Text[1], Length(Text));
    finally
      F.Free;
    end;
    Result := True;
  except
    SysUtils.DeleteFile(AFile);
    AFile := '';
  end;
end;

function ConverterCommandLine(const AListFile: string; ATheme: Integer; AAccent: Integer): string;
begin
  Result := '"' + ConverterExePath + '"';
  if ATheme >= 0 then
    Result := Result + Format(' --theme=%d --accent=%d', [ATheme, AAccent]);
  if AListFile <> '' then Result := Result + ' "--list-once=' + AListFile + '"';
end;

function StartConverter(APaths: TStrings; out AWhy: string): Boolean;
var
  ListFile: string;
  Cmd: UnicodeString;
  SI: TStartupInfoW;
  PI: TProcessInformation;
begin
  Result := False;
  AWhy := '';
  if not ConverterAvailable then
  begin
    AWhy := 'Aulumic Converter was not found beside the program.';
    Exit;
  end;
  ListFile := '';
  if (APaths <> nil) and (APaths.Count > 0) then
    if not WriteConverterList(APaths, ListFile) then
    begin
      AWhy := 'The list of files could not be written to the temporary folder.';
      Exit;
    end;
  { CreateProcessW may write into the command line: a string of its own }
  Cmd := UTF8Decode(ConverterCommandLine(ListFile, Ord(AuTheme.ThemeMode), AuTheme.AccentIndex));
  UniqueString(Cmd);
  SI := Default(TStartupInfoW);
  SI.cb := SizeOf(SI);
  PI := Default(TProcessInformation);
  if CreateProcessW(nil, PWideChar(Cmd), nil, nil, False, 0, nil, nil, SI, PI) then
  begin
    CloseHandle(PI.hThread);
    CloseHandle(PI.hProcess);
    Result := True;
  end
  else
  begin
    AWhy := 'Aulumic Converter could not be started: ' + SysErrorMessage(GetLastError);
    if ListFile <> '' then SysUtils.DeleteFile(ListFile);
  end;
end;

end.