program AulumicNSTests;

{$mode ObjFPC}{$H+}
{$APPTYPE CONSOLE}

{ ==============================================================================
  AulumicNS tests - AulumicNSTests
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Console test runner (FPCUnit) for the logic of AulumicNS. Nothing is played
  on a sound device (the playback tests play into a memory output) and only
  temporary files are used (%TEMP%\AulumicTests).

  Build and run (from the project folder):
    C:\Lazarus\lazbuild.exe Tests\AulumicNSTests.lpi
    Tests\lib\x86_64-win64\AulumicNSTests.exe --all --format=plain
  Exit code 0 = all tests passed (1 = failures, 2 = errors, 3 = both).
  Options: --suite=TTestResamplerSignals runs one test class, -h lists all.
  The heaptrc report at the end (stderr) must say "0 unfreed memory blocks".

  Covered: the engine (playback into memory, the play queue, the source
  rules, the gain stage with the automatic headroom, the tone control, the
  ASIO ring), the built-in resampler, the library (records, storage, scan),
  the playlists, the ReplayGain scan, tag writing, pictures, long paths, the
  drive wake, the input block, the hang watch and the crash tracer.

  Add a test: a new unit with a TTestCase class (published procedures are the
  tests) and RegisterTest in its initialization; add the unit to the uses
  clause below and to AulumicNSTests.lpi.
  =============================================================================}

uses
  Interfaces, Forms, Classes, SysUtils, consoletestrunner, uAppLifetime,
  TestHelpers, TestMemoryOutput, TestPlayback, TestPlaybackQueue, TestAudioRules,
  TestDriveWake, TestCrashTracer, TestResampler, TestLibraryLogic, TestLibraryDatabase,
  TestLibraryScanner, TestPlaylistRows, TestAutoPlaylist, TestPlaylistImport,
  TestPlaylistStore, TestReplayGainScan, TestReplayGainThread, TestMetadataCustodian, TestDemoLibrary,
  TestOutputRing, TestDsdToPcm, TestHangWatch, TestVolumePopup, TestLongPaths, TestToneControl, TestParamEq, TestWaveform, TestSpectrum, TestCrossfeed, TestDataBackup, TestEqText, TestEqStore, TestToneWindow, TestNotation, TestPlaylistPane, TestLibraryTiles,
  TestImageLimit, TestImageFormats, TestHeadroom, TestTextTags, TestTagRoundTrip, TestInputBlock, TestSettings, TestDataFolder,TestMetaNames, TestTonePresets,
  TestLibraryCheck, TestProperties, TestUpdateCheck, TestPlaylistFormat, TestThemeColours, TestArtistSource, TestArtistFinder, TestDownmix, TestDsdMix, TestAiff, TestAlac, TestMp3, TestAac, TestCue, TestWavLarge, TestDamagedFiles, TestInspectorSummary, TestMemoScroll, TestLibraryPane, TestTabOrder, TestKeyboardLinks, TestStartTimes, TestNowView, TestDsdModulator, TestSignalMatrix, TestPcmToDsdPlayback, TestEditMenu, TestCueCodePage, TestShutdownBlock, TestLog, TestMonitorDpi, TestRemote, TestApe, TestConverterLink, TestOgg, TestVorbis, TestOggTags, TestVorbisPlayback, TestOpus, TestOpusFile, TestAsf, TestWma, TestWmaTags, TestWmaPlayback;

var
  Runner: TTestRunner;

begin
  // Some units under test use the LCL (dialogs, Application.QueueAsyncCall)
  Application.Initialize;

  DefaultFormat      := fPlain;
  DefaultRunAllTests := True;

  // AULUMIC_TEST_NOTATION=comma: every test under the number and date
  // notation of a PC that writes 1.234,5 - nothing that is stored or read
  // back may depend on it
  if SysUtils.GetEnvironmentVariable('AULUMIC_TEST_NOTATION') = 'comma' then
  begin
    DefaultFormatSettings.DecimalSeparator  := ',';
    DefaultFormatSettings.ThousandSeparator := '.';
    DefaultFormatSettings.ListSeparator     := ';';
    DefaultFormatSettings.DateSeparator     := '.';
    DefaultFormatSettings.TimeSeparator     := '.';
    DefaultFormatSettings.ShortDateFormat   := 'd.m.yyyy';
    DefaultFormatSettings.LongTimeFormat    := 'h.nn.ss';
  end;

  Runner := TTestRunner.Create(nil);
  try
    Runner.Initialize;
    Runner.Title := 'AulumicNS tests';
    Runner.Run;
  finally
    Runner.Free;
  end;

  // The global objects that unit initializations create, freed the same way
  // AulumicNS.lpr does (uAppLifetime), so heaptrc reports only leaks of the
  // code under test
  FreeAppSingletons;
end.
