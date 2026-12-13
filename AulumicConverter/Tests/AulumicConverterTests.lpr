program AulumicConverterTests;

{$mode ObjFPC}{$H+}
{$APPTYPE CONSOLE}

{ ==============================================================================
  Aulumic Converter tests - AulumicConverterTests
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Console test runner (FPCUnit) for the logic of Aulumic Converter. Only small
  files in a scratch folder under %TEMP% are used.

  Build and run (from the project folder):
    C:\Lazarus\lazbuild.exe Tests\AulumicConverterTests.lpi
    Tests\lib\x86_64-win64\AulumicConverterTests.exe --all --format=plain
  Exit code 0 = all tests passed (1 = failures, 2 = errors, 3 = both).
  Options: --suite=TTestFileList runs one test class, -h lists all.
  The heaptrc report at the end (stderr) must say "0 unfreed memory blocks".

  Add a test: a new unit with a TTestCase class (published procedures are the
  tests) and RegisterTest in its initialization; add the unit to the uses
  clause below and to AulumicConverterTests.lpi.
  =============================================================================}

uses
  Interfaces, Classes, SysUtils, consoletestrunner, uOSUtils,
  TestFileList, TestConvert, TestFlacWriter, TestApeWriter, TestDsd, TestTags, TestAlbum, TestJobs, TestHandOver, TestSourceInfo, TestRefused;

var
  Runner: TTestRunner;

begin
  DefaultFormat      := fPlain;
  DefaultRunAllTests := True;

  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Title := 'Aulumic Converter tests';
    Runner.Run;
  finally
    Runner.Free;
  end;
  { what the unit initializations of the engine made }
  FreeOSUtilsSingletons;
end.
