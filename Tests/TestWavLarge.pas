unit TestWavLarge;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestWavLarge
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  WAV files beyond what an ordinary header can describe (4 GB): how much
  sound the data chunk holds (ALReaderWAV.WavDataBytes, with made-up sizes -
  no file of that size is written), and a small file in the RF64 form built
  from its bytes: it plays to its end, its properties and its tag are read,
  and a save is refused.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry;

type
  TTestWavLarge = class(TTestCase)
  private
    FDir: string;
    function Rf64File(ASoundBytes: Integer; AWithTag: Boolean): TBytes;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheSizeOfTheSound;
    procedure AnRf64FilePlaysToItsEnd;
    procedure AnRf64FileIsReadAndNeverRewritten;
  end;

implementation

uses
  ALReaderWAV, ALMetadata, AudioTag, baseTag, tag_id3v2, TestHelpers;

const
  GB = Int64(1024) * 1024 * 1024;

procedure TTestWavLarge.SetUp;
begin
  FDir := CreateTestDir;
end;

procedure TTestWavLarge.TearDown;
begin
  RemoveTestDir(FDir);
end;

procedure TTestWavLarge.TheSizeOfTheSound;
begin
  // an ordinary file: what the header says, never beyond the file
  AssertEquals(Int64(1000), WavDataBytes(1000, 44, 1044, 0));
  AssertEquals('Cut at the end of the file', Int64(500), WavDataBytes(1000, 44, 544, 0));
  AssertEquals('A size that was never filled in', Int64(500), WavDataBytes($FFFFFFFF, 44, 544, 0));
  AssertEquals('The sound begins behind the end', Int64(0), WavDataBytes(1000, 600, 544, 0));

  // RF64: the 64-bit size
  AssertEquals(5 * GB, WavDataBytes($FFFFFFFF, 80, 5 * GB + 80, 5 * GB));
  AssertEquals('With a tag behind the sound', 5 * GB, WavDataBytes($FFFFFFFF, 80, 5 * GB + 80 + 3000, 5 * GB));
  AssertEquals('Never beyond the file', 5 * GB, WavDataBytes($FFFFFFFF, 80, 5 * GB + 80, 9 * GB));

  // an ordinary header on a file of more than 4 GB: the size wrapped around
  AssertEquals('5 GB of sound, 1 GB in the header', 5 * GB, WavDataBytes(Cardinal(1 * GB), 44, 5 * GB + 44, 0));
  AssertEquals('And a tag behind it', 5 * GB, WavDataBytes(Cardinal(1 * GB), 44, 5 * GB + 44 + 3000, 0));
  AssertEquals('9 GB: wrapped twice', 9 * GB, WavDataBytes(Cardinal(1 * GB), 44, 9 * GB + 44, 0));
  AssertEquals('No size at all: to the end', 6 * GB, WavDataBytes($FFFFFFFF, 44, 6 * GB + 44, 0));
  AssertEquals(6 * GB, WavDataBytes(0, 44, 6 * GB + 44, 0));
end;

// 'RF64' ... 'WAVE', 'ds64' with the sizes, 'fmt ' (16 bit stereo, 44.1 kHz),
// 'data' with the size left open, and behind it an 'id3 ' chunk with a title
function TTestWavLarge.Rf64File(ASoundBytes: Integer; AWithTag: Boolean): TBytes;
var
  M: TMemoryStream;
  I: Integer;
  Tag: TBytes;

  procedure Str(const S: AnsiString);
  begin
    M.WriteBuffer(S[1], Length(S));
  end;

  procedure U32(V: Cardinal);
  begin
    M.WriteBuffer(V, 4);
  end;

  procedure U16(V: Word);
  begin
    M.WriteBuffer(V, 2);
  end;

  procedure U64(V: QWord);
  begin
    M.WriteBuffer(V, 8);
  end;

begin
  Result := nil;
  M := TMemoryStream.Create;
  try
    Str('RF64'); U32($FFFFFFFF); Str('WAVE');
    Str('ds64'); U32(28);
    U64(0);                        // the whole file: not needed here
    U64(ASoundBytes);              // the sound
    U64(ASoundBytes div 4);        // its frames
    U32(0);                        // no table
    Str('fmt '); U32(16);
    U16(1); U16(2); U32(44100); U32(44100 * 4); U16(4); U16(16);
    Str('data'); U32($FFFFFFFF);
    for I := 0 to ASoundBytes - 1 do
      M.WriteByte(Byte(I * 7 + 3));
    if AWithTag then
    begin
      // ID3v2.3 with one frame: TIT2 = "A title"
      Tag := BytesOf('ID3'#3#0#0#0#0#0#18 + 'TIT2'#0#0#0#8#0#0 + #0'A title');
      Str('id3 '); U32(Length(Tag));
      M.WriteBuffer(Tag[0], Length(Tag));
    end;
    SetLength(Result, M.Size);
    Move(M.Memory^, Result[0], M.Size);
  finally
    M.Free;
  end;
end;

procedure TTestWavLarge.AnRf64FilePlaysToItsEnd;
var
  R: TWavReader;
  Buf: array[0..4095] of Byte;
  N, Total, I: Integer;
begin
  WriteFileBytes(FDir + 'a.wav', Rf64File(4000, True));
  R := TWavReader.Create(FDir + 'a.wav');
  try
    AssertEquals(44100, Integer(R.SampleRate));
    AssertEquals(2, Integer(R.Channels));
    AssertEquals('The sound, not the tag behind it', Int64(4000), R.DataSize);
    Total := 0;
    repeat
      N := R.ReadData(@Buf[0], SizeOf(Buf));
      for I := 0 to N - 1 do
        if Buf[I] <> Byte((Total + I) * 7 + 3) then
          Fail(Format('Byte %d of the sound', [Total + I]));
      Inc(Total, N);
    until N <= 0;
    AssertEquals(4000, Total);
    AssertEquals(1.0, R.GetProgress, 0.0001);
  finally
    R.Free;
  end;
end;

procedure TTestWavLarge.AnRf64FileIsReadAndNeverRewritten;
var
  M: TAudioMetadata;
  R: TTagReader;
  Before, After: TBytes;
  Saved: Boolean;
begin
  Before := Rf64File(44100 * 4 * 2, True);        // two seconds
  WriteFileBytes(FDir + 'a.wav', Before);
  M := ReadTrackMetadata(FDir + 'a.wav', False);
  AssertTrue('Read', M.ReadOk);
  AssertEquals(44100, M.SampleRate);
  AssertEquals(16, M.BitDepth);
  AssertEquals(2, M.Channels);
  AssertEquals('Its length from the 64-bit size', '0:02', M.DurationStr);
  AssertEquals('The tag behind the sound is found', 'A title', M.Title);

  R := GetFileTagsObject(FDir + 'a.wav');
  try
    R.Tags.SetFrameValue('TIT2', 'Another title', TID3Frame);
    Saved := R.UpdateFile;
  finally
    R.Free;
  end;
  AssertFalse('A save is refused', Saved);
  After := ReadFileBytes(FDir + 'a.wav');
  AssertEquals(Length(Before), Length(After));
  AssertTrue('The file is as it was', CompareMem(@Before[0], @After[0], Length(Before)));
end;

initialization
  RegisterTest(TTestWavLarge);
end.