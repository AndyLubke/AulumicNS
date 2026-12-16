unit TestSourceInfo;

{ ==============================================================================
  Aulumic Converter tests - TestSourceInfo
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What the list says about its files: the texts for bit depth, sample rate,
  channels and size, a file read for real, and the store that reads files on
  its own thread.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACSourceInfo, ACWriters;

type
  TTestSourceInfo = class(TTestCase)
  private
    FDir: string;
    procedure WriteWav(const AName: string; ARate, AChannels, ABits, AFrames: Integer);
    procedure WaitFor(AStore: TSourceInfoStore);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheTextsOfAFile;
    procedure AFileIsReadAsItIs;
    procedure AFileThatIsNotThereSaysSo;
    procedure TheStoreReadsInTheBackground;
    procedure AFileIsReadOnce;
  end;

implementation

uses
  uOSUtils;

procedure TTestSourceInfo.SetUp;
begin
  FDir := IncludeTrailingPathDelimiter(GetTempDir(False)) + 'AulumicConverterTests-info-' +
    IntToStr(GetProcessID) + PathDelim;
  ForceDirectories(FDir);
end;

procedure TTestSourceInfo.TearDown;
var
  SR: TSearchRec;
begin
  if FindFirst(FDir + '*', faAnyFile, SR) = 0 then
  begin
    repeat
      if (SR.Attr and faDirectory) = 0 then DeleteFile(FDir + SR.Name);
    until FindNext(SR) <> 0;
    FindClose(SR);
  end;
  RemoveDir(ExcludeTrailingPathDelimiter(FDir));
end;

procedure TTestSourceInfo.WriteWav(const AName: string; ARate, AChannels, ABits, AFrames: Integer);
var
  F: TFileStream;
  W: TWavWriter;
  Buf: array of Byte;
begin
  Buf := nil;
  SetLength(Buf, AFrames * AChannels * (ABits div 8));
  F := TFileStream.Create(FDir + AName, fmCreate);
  try
    W := TWavWriter.Create(F, ARate, AChannels, ABits, 0, Length(Buf));
    try
      W.Write(@Buf[0], Length(Buf));
      W.Finish;
    finally
      W.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestSourceInfo.WaitFor(AStore: TSourceInfoStore);
var
  Tries: Integer;
begin
  Tries := 0;
  while (AStore.Pending > 0) and (Tries < 500) do
  begin
    Sleep(10);
    Inc(Tries);
  end;
end;

procedure TTestSourceInfo.TheTextsOfAFile;
var
  I: TSourceInfo;
begin
  I := Default(TSourceInfo);
  AssertEquals('not read: nothing', '', BitsText(I));
  AssertEquals('', PointNotation(RateText(I)));
  I.Readable := True;
  I.Bits := 24;
  I.Rate := 96000;
  AssertEquals('24 bit', BitsText(I));
  AssertEquals('96 kHz', PointNotation(RateText(I)));
  I.Rate := 44100;
  AssertEquals('44.1 kHz', PointNotation(RateText(I)));
  I.Rate := 22050;
  AssertEquals('22.05 kHz', PointNotation(RateText(I)));
  I.Rate := 352800;
  AssertEquals('352.8 kHz', PointNotation(RateText(I)));
  { DSD: one bit, the rate as a multiple of 44.1 kHz }
  I.Bits := 1;
  I.Rate := 2822400;
  AssertEquals('1 bit', BitsText(I));
  AssertEquals('DSD64', PointNotation(RateText(I)));
  I.Rate := 22579200;
  AssertEquals('DSD512', PointNotation(RateText(I)));
  { a format without a bit depth: its bit rate }
  I.Bits := 0;
  I.Rate := 44100;
  I.Kbps := 320;
  AssertEquals('320 kbps', BitsText(I));
  I.Kbps := 0;
  AssertEquals('', BitsText(I));
  AssertEquals('Mono', ChannelsText(1));
  AssertEquals('Stereo', ChannelsText(2));
  AssertEquals('5.1', ChannelsText(6));
  AssertEquals('3 channels', ChannelsText(3));
  AssertEquals('', ChannelsText(0));
  AssertEquals('', PointNotation(SizeText(0)));
  AssertEquals('1 KB', PointNotation(SizeText(10)));
  AssertEquals('28.4 MB', PointNotation(SizeText(29779558)));
  AssertEquals('1.50 GB', PointNotation(SizeText(Int64(1610612736))));
end;

procedure TTestSourceInfo.AFileIsReadAsItIs;
var
  I: TSourceInfo;
begin
  WriteWav('a.wav', 96000, 2, 24, 96000 * 3);
  I := ReadSourceInfo(FDir + 'a.wav');
  AssertTrue('read', I.Readable);
  AssertEquals(24, I.Bits);
  AssertEquals(96000, I.Rate);
  AssertEquals(2, I.Channels);
  AssertTrue('its size', I.Size > 96000 * 3 * 6);
  { then the names: a file without tags has its file name as its title }
  AssertEquals('WAV, 24 bit, 96 kHz, Stereo, 0:03, 1.6 MB', Copy(PointNotation(DetailsText('WAV', I)), 1, 41));
end;

procedure TTestSourceInfo.AFileThatIsNotThereSaysSo;
var
  I: TSourceInfo;
begin
  I := ReadSourceInfo(FDir + 'gone.flac');
  AssertFalse(I.Readable);
  AssertEquals(0, Integer(I.Size));
  AssertEquals('FLAC: the file could not be read', DetailsText('FLAC', I));
end;

procedure TTestSourceInfo.TheStoreReadsInTheBackground;
var
  S: TSourceInfoStore;
  I: TSourceInfo;
  K: Integer;
begin
  for K := 1 to 6 do WriteWav(Format('t%d.wav', [K]), 8000 * K, 1, 16, 1000);
  S := TSourceInfoStore.Create;
  try
    AssertFalse('nothing asked, nothing known', S.Get(FDir + 't1.wav', I));
    for K := 1 to 6 do S.Want(FDir + Format('t%d.wav', [K]));
    S.Want(FDir + 'gone.wav');
    WaitFor(S);
    AssertEquals('all read', 0, S.Pending);
    AssertEquals('seven answers', 7, S.Version);
    for K := 1 to 6 do
    begin
      AssertTrue(S.Get(FDir + Format('T%d.WAV', [K]), I));
      AssertTrue(I.Readable);
      AssertEquals('each its own', 8000 * K, I.Rate);
    end;
    AssertTrue('the file that is not there has its answer too', S.Get(FDir + 'gone.wav', I));
    AssertFalse(I.Readable);
  finally
    S.Free;
  end;
end;

procedure TTestSourceInfo.AFileIsReadOnce;
var
  S: TSourceInfoStore;
  I: TSourceInfo;
  K: Integer;
begin
  WriteWav('a.wav', 48000, 2, 16, 1000);
  S := TSourceInfoStore.Create;
  try
    S.Want(FDir + 'a.wav');
    S.Want(FDir + 'A.wav');
    WaitFor(S);
    S.Want(FDir + 'a.wav');
    Sleep(50);
    AssertEquals('one answer', 1, S.Version);
    AssertEquals(0, S.Pending);
    AssertTrue(S.Get(FDir + 'a.wav', I));
  finally
    S.Free;
  end;
  { a store that is freed while files wait }
  S := TSourceInfoStore.Create;
  for K := 1 to 50 do S.Want(FDir + Format('none%d.wav', [K]));
  S.Free;
end;

initialization
  RegisterTest(TTestSourceInfo);

end.