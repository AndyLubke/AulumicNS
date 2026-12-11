unit ACDsd;

{ ==============================================================================
  Aulumic Converter - ACDsd
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  DSD for the converter: the writer of DSF files and the two places the bits
  of a DSF file come from.

  A "step" is one byte of every channel, the channels side by side, the bit
  that comes first in time in the highest bit of a byte.

    TDsdFileSteps   the bits of a DSF or DSDIFF file as they are in the file
    TDopSteps       the bits a chain makes that ends in the PCM to DSD
                    converter of the engine (it hands them out packed as DoP)
    TDsfWriter      steps into a DSF file

  A DSF file names its channels by a channel type, each with a fixed order:
  mono; stereo; left, right, centre; quadraphonic; left, right, centre, LFE;
  five channels; 5.1. The channels of a file with more than two are put into
  that order; a file whose channels fit none of the types cannot be written.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, ALAudioTypes, ALReaders, ALReaderDSF, ALReaderDFF, ACWriters;

const
  DSF_BLOCK = 4096;
  DSD_MAX_CHANNELS = 6;

type
  { the channels of the file fit no channel type of a DSF file }
  EDsdLayout = class(Exception);

  { TDsdSteps }

  TDsdSteps = class
  protected
    FChannels: Integer;
    FDsdRate: Integer;
    FChannelType: Integer;
  public
    { up to ASteps steps into ADest (ASteps: an even number); the steps read,
      0 at the end }
    function Read(ADest: PByte; ASteps: Integer): Integer; virtual; abstract;
    function Progress: Double; virtual; abstract;
    function Clipped: Boolean; virtual;
    property Channels: Integer read FChannels;
    { bits a second }
    property DsdRate: Integer read FDsdRate;
    { of the DSF file these steps go into }
    property ChannelType: Integer read FChannelType;
  end;

  { TDsdFileSteps }

  TDsdFileSteps = class(TDsdSteps)
  private
    FReader: TDsfReader;
    FDff: TDffReader;         // a DSDIFF file (FReader is nil then)
    FTotal: Int64;
    FMap: array[0..DSD_MAX_CHANNELS - 1] of Integer;   // the file's channel for each one handed out
    FInOrder: Boolean;
    FTemp: array of Byte;
  public
    constructor Create(const AFileName: string);
    destructor Destroy; override;
    function Read(ADest: PByte; ASteps: Integer): Integer; override;
    function Progress: Double; override;
    { steps in the file }
    property Total: Int64 read FTotal;
  end;

  { TDopSteps }

  TDopSteps = class(TDsdSteps)
  private
    FSource: TAudioSource;
    FFrames: array of Byte;
    FEnded: Boolean;
  public
    { ASource (taken over, also when the constructor fails): stereo DoP
      frames at 16 bits of DSD a frame. AOneChannel: the two channels are the
      same, and one is handed out. }
    constructor Create(ASource: TAudioSource; AOneChannel: Boolean);
    destructor Destroy; override;
    function Read(ADest: PByte; ASteps: Integer): Integer; override;
    function Progress: Double; override;
    function Clipped: Boolean; override;
  end;

  { TDsfWriter }

  TDsfWriter = class(TPcmWriter)
  private
    FChannelType: Integer;
    FBlock: array of Byte;      // DSF_BLOCK bytes of every channel in turn
    FFill: Integer;             // bytes of each channel in it
    procedure FlushBlock;
  protected
    function BitsAllowed(ABits: Integer): Boolean; override;
    function FrameBytes: Integer; override;
    procedure WriteHeader; override;
    procedure WriteSound(ABuf: PByte; ABytes: Integer); override;
    procedure FinishFile; override;
  public
    { Write takes steps. AStream must allow going back. }
    constructor Create(AStream: TStream; ADsdRate, AChannels, AChannelType: Integer);
  end;

{ The channel type of a DSF file for channels with these roles, and for each
  channel of the type which of them it is. False when no type fits. ARoles
  nil: one or two channels as they are. }
function DsfChannelTypeFor(const ARoles: TChannelRoles; AChannels: Integer; out AType: Integer;
  out AMap: array of Integer): Boolean;

implementation

const
  IDLE = $69;                // as many ones as zeros: silence
  POS_FILE_SIZE = 12;
  POS_SAMPLE_COUNT = 64;
  POS_DATA_SIZE = 84;
  HEADER_BYTES = 92;
  MSG_LAYOUT = 'The channels of this file fit no layout of a DSF file.';
  MSG_NOT_DOP = 'The chain does not end in DSD.';

var
  Reversed: array[0..255] of Byte;

procedure MakeReversed;
var
  I, B, V: Integer;
begin
  for I := 0 to 255 do
  begin
    V := 0;
    for B := 0 to 7 do
      if (I and (1 shl B)) <> 0 then V := V or (1 shl (7 - B));
    Reversed[I] := V;
  end;
end;

function DsfChannelTypeFor(const ARoles: TChannelRoles; AChannels: Integer; out AType: Integer;
  out AMap: array of Integer): Boolean;
const
  T3: array[0..2] of TChannelRole = (chLeft, chRight, chCentre);
  T4: array[0..3] of TChannelRole = (chLeft, chRight, chSurroundLeft, chSurroundRight);
  T5: array[0..3] of TChannelRole = (chLeft, chRight, chCentre, chLfe);
  T6: array[0..4] of TChannelRole = (chLeft, chRight, chCentre, chSurroundLeft, chSurroundRight);
  T7: array[0..5] of TChannelRole = (chLeft, chRight, chCentre, chLfe, chSurroundLeft, chSurroundRight);

  function Fits(const AOrder: array of TChannelRole): Boolean;
  var
    I, J: Integer;
    Used: array[0..DSD_MAX_CHANNELS - 1] of Boolean;
  begin
    Result := False;
    if (Length(AOrder) <> AChannels) or (Length(ARoles) <> AChannels) then Exit;
    FillChar(Used, SizeOf(Used), 0);
    for I := 0 to High(AOrder) do
    begin
      AMap[I] := -1;
      for J := 0 to AChannels - 1 do
        if (not Used[J]) and (ARoles[J] = AOrder[I]) then
        begin
          AMap[I] := J;
          Used[J] := True;
          Break;
        end;
      if AMap[I] < 0 then Exit;
    end;
    Result := True;
  end;

var
  I: Integer;
begin
  Result := False;
  AType := 0;
  if (AChannels < 1) or (AChannels > DSD_MAX_CHANNELS) or (Length(AMap) < AChannels) then Exit;
  for I := 0 to AChannels - 1 do AMap[I] := I;
  if AChannels <= 2 then
  begin
    AType := AChannels;
    Exit(True);
  end;
  if Fits(T3) then AType := 3
  else if Fits(T4) then AType := 4
  else if Fits(T5) then AType := 5
  else if Fits(T6) then AType := 6
  else if Fits(T7) then AType := 7;
  Result := AType > 0;
end;

{ TDsdSteps }

function TDsdSteps.Clipped: Boolean;
begin
  Result := False;
end;

{ TDsdFileSteps }

constructor TDsdFileSteps.Create(const AFileName: string);
var
  I: Integer;
  Roles: TChannelRoles;
begin
  inherited Create;
  { the readers' rate is that of the DoP frames: 16 bits of DSD each }
  if IsDffFile(AFileName) then
  begin
    FDff := TDffReader.Create(AFileName);
    FChannels := FDff.FileChannels;
    FDsdRate := Integer(FDff.SampleRate) * 16;
    FTotal := FDff.DataSize div 2;
    Roles := FDff.Roles;
  end
  else
  begin
    FReader := TDsfReader.Create(AFileName);
    FChannels := FReader.FileChannels;
    FDsdRate := Integer(FReader.GetSampleRate) * 16;
    FTotal := FReader.DataSize div 2;
    Roles := FReader.Roles;
  end;
  if not DsfChannelTypeFor(Roles, FChannels, FChannelType, FMap) then
    raise EDsdLayout.Create(MSG_LAYOUT);
  FInOrder := True;
  for I := 0 to FChannels - 1 do
    if FMap[I] <> I then FInOrder := False;
end;

destructor TDsdFileSteps.Destroy;
begin
  FReader.Free;
  FDff.Free;
  inherited Destroy;
end;

function TDsdFileSteps.Read(ADest: PByte; ASteps: Integer): Integer;
var
  I, C: Integer;
begin
  if FInOrder then
  begin
    if FDff <> nil then Exit(FDff.ReadRaw(ADest, ASteps));
    Exit(FReader.ReadRaw(ADest, ASteps));
  end;
  if Length(FTemp) < ASteps * FChannels then SetLength(FTemp, ASteps * FChannels);
  if FDff <> nil then Result := FDff.ReadRaw(@FTemp[0], ASteps)
  else Result := FReader.ReadRaw(@FTemp[0], ASteps);
  for I := 0 to Result - 1 do
    for C := 0 to FChannels - 1 do
      ADest[I * FChannels + C] := FTemp[I * FChannels + FMap[C]];
end;

function TDsdFileSteps.Progress: Double;
begin
  if FDff <> nil then Result := FDff.GetProgress else Result := FReader.GetProgress;
end;

{ TDopSteps }

constructor TDopSteps.Create(ASource: TAudioSource; AOneChannel: Boolean);
begin
  inherited Create;
  FSource := ASource;
  if (FSource = nil) or (not FSource.IsDoP) or (FSource.GetChannels <> 2) or (FSource.GetBitsPerSample <> 24) then
  begin
    FreeAndNil(FSource);
    raise EDsdLayout.Create(MSG_NOT_DOP);
  end;
  if AOneChannel then FChannels := 1 else FChannels := 2;
  FChannelType := FChannels;
  FDsdRate := Integer(FSource.GetSampleRate) * 16;
end;

destructor TDopSteps.Destroy;
begin
  FSource.Free;
  inherited Destroy;
end;

function TDopSteps.Read(ADest: PByte; ASteps: Integer): Integer;
var
  Frames, Got, I: Integer;
  P: PByte;
begin
  Result := 0;
  Frames := ASteps div 2;
  if FEnded or (Frames <= 0) then Exit;
  if Length(FFrames) < Frames * 6 then SetLength(FFrames, Frames * 6);
  Got := FSource.ReadData(@FFrames[0], Frames * 6) div 6;
  { the converter reports its end once with half a frame kept back for a
    track that follows without a break; asked again, it hands it out }
  if Got <= 0 then
    Got := FSource.ReadData(@FFrames[0], Frames * 6) div 6;
  if Got <= 0 then
  begin
    FEnded := True;
    Exit;
  end;
  { a frame of a channel: the second byte of DSD, the first, the marker }
  P := @FFrames[0];
  if FChannels = 1 then
    for I := 0 to Got - 1 do
    begin
      ADest[0] := P[1];
      ADest[1] := P[0];
      Inc(ADest, 2);
      Inc(P, 6);
    end
  else
    for I := 0 to Got - 1 do
    begin
      ADest[0] := P[1];
      ADest[1] := P[4];
      ADest[2] := P[0];
      ADest[3] := P[3];
      Inc(ADest, 4);
      Inc(P, 6);
    end;
  Result := Got * 2;
end;

function TDopSteps.Progress: Double;
begin
  Result := FSource.GetProgress;
end;

function TDopSteps.Clipped: Boolean;
begin
  Result := FSource.CheckClipping;
end;

{ TDsfWriter }

constructor TDsfWriter.Create(AStream: TStream; ADsdRate, AChannels, AChannelType: Integer);
begin
  if (AChannels > DSD_MAX_CHANNELS) or (AChannelType < 1) or (AChannelType > 7) then
    raise EWriterError.Create('A layout no DSF file can be written in.');
  FChannelType := AChannelType;
  inherited Create(AStream, ADsdRate, AChannels, 1, 0);
end;

function TDsfWriter.BitsAllowed(ABits: Integer): Boolean;
begin
  Result := ABits = 1;
end;

function TDsfWriter.FrameBytes: Integer;
begin
  Result := FChannels;
end;

procedure TDsfWriter.WriteHeader;
begin
  SetLength(FBlock, DSF_BLOCK * FChannels);
  PutTag('DSD ');
  PutLE64(28);
  PutLE64(0);                // the size of the file
  PutLE64(0);                // no tag behind the sound
  PutTag('fmt ');
  PutLE64(52);
  PutLE32(1);                // version
  PutLE32(0);                // DSD as it is
  PutLE32(FChannelType);
  PutLE32(FChannels);
  PutLE32(FRate);
  PutLE32(1);                // the first bit in the lowest bit of a byte
  PutLE64(0);                // bits of a channel
  PutLE32(DSF_BLOCK);
  PutLE32(0);
  PutTag('data');
  PutLE64(0);
end;

procedure TDsfWriter.FlushBlock;
begin
  if FFill = 0 then Exit;
  FStream.WriteBuffer(FBlock[0], Length(FBlock));
  FFill := 0;
end;

procedure TDsfWriter.WriteSound(ABuf: PByte; ABytes: Integer);
var
  Steps, Take, I, C: Integer;
  P: PByte;
begin
  Steps := ABytes div FChannels;
  while Steps > 0 do
  begin
    Take := DSF_BLOCK - FFill;
    if Take > Steps then Take := Steps;
    for C := 0 to FChannels - 1 do
    begin
      P := @FBlock[C * DSF_BLOCK + FFill];
      for I := 0 to Take - 1 do
        P[I] := Reversed[ABuf[I * FChannels + C]];
    end;
    Inc(FFill, Take);
    Inc(ABuf, Take * FChannels);
    Dec(Steps, Take);
    if FFill = DSF_BLOCK then FlushBlock;
  end;
end;

procedure TDsfWriter.FinishFile;
var
  C: Integer;
  EndPos, SoundEnd: Int64;
begin
  { the last block is filled up with silence; the header says where the
    sound ends }
  if FFill > 0 then
  begin
    for C := 0 to FChannels - 1 do
      FillChar(FBlock[C * DSF_BLOCK + FFill], DSF_BLOCK - FFill, IDLE);
    FlushBlock;
  end;
  SoundEnd := FStream.Position;
  { the tag is the last thing in the file; the header points at it }
  if Length(FTag) > 0 then Put(FTag[0], Length(FTag));
  EndPos := FStream.Position;
  FStream.Position := POS_FILE_SIZE;
  PutLE64(QWord(EndPos));
  if Length(FTag) > 0 then PutLE64(QWord(SoundEnd));
  FStream.Position := POS_SAMPLE_COUNT;
  PutLE64(QWord(FBytes div FChannels) * 8);
  FStream.Position := POS_DATA_SIZE;
  PutLE64(QWord(SoundEnd - HEADER_BYTES + 12));
  FStream.Position := EndPos;
end;

initialization
  MakeReversed;

end.
