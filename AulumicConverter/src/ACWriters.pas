unit ACWriters;

{ ==============================================================================
  Aulumic Converter - ACWriters
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The writers of PCM files: WAV and AIFF, and the class the writers of the
  other formats are built on. A writer is given whole frames of
  signed samples, interleaved and little-endian (16, 24 or 32 bit), and writes
  them into a stream it is handed; Finish puts the sizes into the header.

  WAV: the plain header for 16 bit with one or two channels, the extensible
          form (with the channel mask) for more bits or more channels. A file
          expected to be large keeps room behind its first chunk and becomes
          an RF64 file when its sound passes 4 GB.
  AIFF: big-endian samples; more than two channels get a 'CHAN' chunk with
          the same channel mask. Its sizes are 32-bit numbers: more sound
          than that is refused.

  Every byte of sound goes through Hash (FNV-1a, 64 bit, of the little-endian
  bytes as they were handed in), so a file can be compared with what was
  written after it has been decoded again.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils;

const
  FNV_START = QWord($CBF29CE484222325);

type
  EWriterError = class(Exception);

  { TPcmWriter }

  TPcmWriter = class
  protected
    FStream: TStream;
    FRate, FChannels, FBits: Integer;
    FMask: Cardinal;
    FBytes: Int64;          // sound written so far
    FHash: QWord;
    FFinished: Boolean;
    FTag: TBytes;           // an ID3v2 tag for the end of the file
    { the bit depths a file of this kind is written in }
    function BitsAllowed(ABits: Integer): Boolean; virtual;
    { the bytes Write is handed for one frame }
    function FrameBytes: Integer; virtual;
    procedure WriteHeader; virtual; abstract;
    procedure WriteSound(ABuf: PByte; ABytes: Integer); virtual; abstract;
    procedure FinishFile; virtual; abstract;
    procedure Put(const AData; ASize: Integer);
    procedure PutTag(const ATag: string);
    procedure PutLE16(V: Word);
    procedure PutLE32(V: Cardinal);
    procedure PutLE64(V: QWord);
    procedure PutBE16(V: Word);
    procedure PutBE32(V: Cardinal);
  public
    { AStream stays the caller's. AMask: the channel mask of a file with more
      than two channels (0: none is written). }
    constructor Create(AStream: TStream; ARate, AChannels, ABits: Integer; AMask: Cardinal);
    { ABytes: whole frames }
    procedure Write(ABuf: Pointer; ABytes: Integer);
    procedure Finish;
    { A whole ID3v2 tag, written behind the sound when the file is finished.
      Not every kind of file takes one this way. }
    procedure SetId3Tag(const ATag: TBytes); virtual;
    property SoundBytes: Int64 read FBytes;
    property Hash: QWord read FHash;
  end;

  { TWavWriter }

  TWavWriter = class(TPcmWriter)
  private
    FRoomy: Boolean;        // room for the 64-bit sizes is kept
    FDataSizePos: Int64;
    function Extensible: Boolean;
  protected
    procedure WriteHeader; override;
    procedure WriteSound(ABuf: PByte; ABytes: Integer); override;
    procedure FinishFile; override;
  public
    { AExpectedBytes: how much sound is expected (-1: not known). A file that
      may come near 4 GB keeps the room an RF64 file needs. }
    constructor Create(AStream: TStream; ARate, AChannels, ABits: Integer; AMask: Cardinal;
      AExpectedBytes: Int64);
  end;

  { TAiffWriter }

  TAiffWriter = class(TPcmWriter)
  private
    FFramesPos, FSsndSizePos: Int64;
    FSwap: array of Byte;
  protected
    procedure WriteHeader; override;
    procedure WriteSound(ABuf: PByte; ABytes: Integer); override;
    procedure FinishFile; override;
  end;

var
  { The most sound a WAV file holds in its ordinary form, and from how much
    expected sound on a file keeps the room for the 64-bit sizes. Variables,
    so a test can try the large form with a small file. }
  WavPlainLimit: Int64 = Int64($FFFFFFFF) - 4096;
  WavRoomFrom: Int64 = Int64(1) shl 30;
  { The most sound an AIFF file holds }
  AiffLimit: Int64 = Int64($FFFFFFFF) - 4096;

{ FNV-1a over ABytes bytes, continued from AHash }
function HashBytes(AHash: QWord; ABuf: PByte; ABytes: Integer): QWord;
{ A sample rate as the 80-bit number of an AIFF header }
procedure RateToExtended(ARate: Cardinal; out ABytes: array of Byte);

implementation

const
  FNV_PRIME = QWord($100000001B3);
  ROOM_BYTES = 28;           // the content of a 'ds64' chunk without a table
  WAV_PCM = 1;
  WAV_EXTENSIBLE = $FFFE;
  { the rest of the sub format of PCM in the extensible form }
  PCM_GUID_TAIL: array[0..13] of Byte = ($00, $00, $00, $00, $10, $00, $80, $00, $00, $AA, $00, $38, $9B, $71);
  CHAN_USE_BITMAP = $00010000;
  ERR_TOO_LARGE_AIFF = 'More sound than an AIFF file can hold (4 GB).';
  ERR_TOO_LARGE_WAV = 'More sound than this WAV file was laid out for (4 GB).';

{$push}{$R-}{$Q-}
function HashBytes(AHash: QWord; ABuf: PByte; ABytes: Integer): QWord;
var
  I: Integer;
begin
  Result := AHash;
  for I := 0 to ABytes - 1 do
    Result := (Result xor ABuf[I]) * FNV_PRIME;
end;
{$pop}

procedure RateToExtended(ARate: Cardinal; out ABytes: array of Byte);
var
  Exp, I: Integer;
  Mant: QWord;
begin
  for I := 0 to High(ABytes) do ABytes[I] := 0;
  if (ARate = 0) or (Length(ABytes) < 10) then Exit;
  { the highest set bit of the rate becomes the top bit of the mantissa }
  Exp := 31;
  while (ARate shr Exp) = 0 do Dec(Exp);
  Mant := QWord(ARate) shl (63 - Exp);
  Exp := Exp + 16383;
  ABytes[0] := Byte(Exp shr 8);
  ABytes[1] := Byte(Exp and $FF);
  for I := 0 to 7 do
    ABytes[2 + I] := Byte((Mant shr (56 - 8 * I)) and $FF);
end;

{ TPcmWriter }

constructor TPcmWriter.Create(AStream: TStream; ARate, AChannels, ABits: Integer; AMask: Cardinal);
begin
  inherited Create;
  if (ARate <= 0) or (AChannels < 1) or (AChannels > 64) or not BitsAllowed(ABits) then
    raise EWriterError.Create('A format no file can be written in.');
  FStream := AStream;
  FRate := ARate;
  FChannels := AChannels;
  FBits := ABits;
  FMask := AMask;
  FHash := FNV_START;
  WriteHeader;
end;

function TPcmWriter.BitsAllowed(ABits: Integer): Boolean;
begin
  Result := (ABits = 16) or (ABits = 24) or (ABits = 32);
end;

function TPcmWriter.FrameBytes: Integer;
begin
  Result := FChannels * (FBits div 8);
end;

procedure TPcmWriter.Put(const AData; ASize: Integer);
begin
  FStream.WriteBuffer(AData, ASize);
end;

procedure TPcmWriter.PutTag(const ATag: string);
begin
  FStream.WriteBuffer(ATag[1], 4);
end;

procedure TPcmWriter.PutLE16(V: Word);
begin
  V := NtoLE(V);
  Put(V, 2);
end;

procedure TPcmWriter.PutLE32(V: Cardinal);
begin
  V := NtoLE(V);
  Put(V, 4);
end;

procedure TPcmWriter.PutLE64(V: QWord);
begin
  V := NtoLE(V);
  Put(V, 8);
end;

procedure TPcmWriter.PutBE16(V: Word);
begin
  V := NtoBE(V);
  Put(V, 2);
end;

procedure TPcmWriter.PutBE32(V: Cardinal);
begin
  V := NtoBE(V);
  Put(V, 4);
end;

procedure TPcmWriter.Write(ABuf: Pointer; ABytes: Integer);
begin
  if ABytes <= 0 then Exit;
  if FFinished then raise EWriterError.Create('The file is finished.');
  if ABytes mod FrameBytes <> 0 then
    raise EWriterError.Create('Not a whole number of frames.');
  WriteSound(PByte(ABuf), ABytes);
  FHash := HashBytes(FHash, PByte(ABuf), ABytes);
  Inc(FBytes, ABytes);
end;

procedure TPcmWriter.SetId3Tag(const ATag: TBytes);
begin
  FTag := ATag;
end;

procedure TPcmWriter.Finish;
begin
  if FFinished then Exit;
  FinishFile;
  FFinished := True;
end;

{ TWavWriter }

constructor TWavWriter.Create(AStream: TStream; ARate, AChannels, ABits: Integer; AMask: Cardinal;
  AExpectedBytes: Int64);
begin
  FRoomy := (AExpectedBytes < 0) or (AExpectedBytes >= WavRoomFrom);
  inherited Create(AStream, ARate, AChannels, ABits, AMask);
end;

function TWavWriter.Extensible: Boolean;
begin
  Result := (FBits > 16) or (FChannels > 2);
end;

procedure TWavWriter.WriteHeader;
var
  Room: array[0..ROOM_BYTES - 1] of Byte;
  Mask: Cardinal;
  Align: Integer;
begin
  Align := FChannels * (FBits div 8);
  PutTag('RIFF');
  PutLE32(0);
  PutTag('WAVE');
  if FRoomy then
  begin
    { a chunk readers pass over; it becomes 'ds64' when the sizes need it }
    FillChar(Room, SizeOf(Room), 0);
    PutTag('JUNK');
    PutLE32(ROOM_BYTES);
    Put(Room, SizeOf(Room));
  end;
  PutTag('fmt ');
  if Extensible then
  begin
    Mask := FMask;
    if Mask = 0 then
      case FChannels of
        1: Mask := $4;
        2: Mask := $3;
      end;
    PutLE32(40);
    PutLE16(WAV_EXTENSIBLE);
    PutLE16(FChannels);
    PutLE32(FRate);
    PutLE32(Cardinal(FRate) * Cardinal(Align));
    PutLE16(Align);
    PutLE16(FBits);
    PutLE16(22);
    PutLE16(FBits);
    PutLE32(Mask);
    PutLE16(WAV_PCM);
    Put(PCM_GUID_TAIL, SizeOf(PCM_GUID_TAIL));
  end
  else
  begin
    PutLE32(16);
    PutLE16(WAV_PCM);
    PutLE16(FChannels);
    PutLE32(FRate);
    PutLE32(Cardinal(FRate) * Cardinal(Align));
    PutLE16(Align);
    PutLE16(FBits);
  end;
  PutTag('data');
  FDataSizePos := FStream.Position;
  PutLE32(0);
end;

procedure TWavWriter.WriteSound(ABuf: PByte; ABytes: Integer);
begin
  if (not FRoomy) and (FBytes + ABytes > WavPlainLimit) then
    raise EWriterError.Create(ERR_TOO_LARGE_WAV);
  FStream.WriteBuffer(ABuf^, ABytes);
end;

procedure TWavWriter.FinishFile;
var
  Zero: Byte;
  EndPos: Int64;
begin
  { a chunk has an even length }
  if Odd(FBytes) then
  begin
    Zero := 0;
    Put(Zero, 1);
  end;
  if Length(FTag) > 0 then
  begin
    PutTag('id3 ');
    PutLE32(Length(FTag));
    Put(FTag[0], Length(FTag));
    if Odd(Length(FTag)) then
    begin
      Zero := 0;
      Put(Zero, 1);
    end;
  end;
  EndPos := FStream.Position;
  if (FBytes <= WavPlainLimit) and (EndPos - 8 <= Int64($FFFFFFFF)) then
  begin
    FStream.Position := 4;
    PutLE32(Cardinal(EndPos - 8));
    FStream.Position := FDataSizePos;
    PutLE32(Cardinal(FBytes));
  end
  else
  begin
    if not FRoomy then raise EWriterError.Create(ERR_TOO_LARGE_WAV);
    { the large form: the sizes as 64-bit numbers in the chunk kept for them }
    FStream.Position := 0;
    PutTag('RF64');
    PutLE32($FFFFFFFF);
    FStream.Position := 12;
    PutTag('ds64');
    PutLE32(ROOM_BYTES);
    PutLE64(QWord(EndPos - 8));
    PutLE64(QWord(FBytes));
    PutLE64(QWord(FBytes div (FChannels * (FBits div 8))));
    PutLE32(0);
    FStream.Position := FDataSizePos;
    PutLE32($FFFFFFFF);
  end;
  FStream.Position := EndPos;
end;

{ TAiffWriter }

procedure TAiffWriter.WriteHeader;
var
  Ext: array[0..9] of Byte;
begin
  PutTag('FORM');
  PutBE32(0);
  PutTag('AIFF');
  PutTag('COMM');
  PutBE32(18);
  PutBE16(FChannels);
  FFramesPos := FStream.Position;
  PutBE32(0);
  PutBE16(FBits);
  RateToExtended(FRate, Ext);
  Put(Ext, SizeOf(Ext));
  if (FChannels > 2) and (FMask <> 0) then
  begin
    PutTag('CHAN');
    PutBE32(12);
    PutBE32(CHAN_USE_BITMAP);
    PutBE32(FMask);
    PutBE32(0);
  end;
  PutTag('SSND');
  FSsndSizePos := FStream.Position;
  PutBE32(0);
  PutBE32(0);   // offset
  PutBE32(0);   // block size
end;

procedure TAiffWriter.WriteSound(ABuf: PByte; ABytes: Integer);
var
  I, Step: Integer;
begin
  if FBytes + ABytes > AiffLimit then
    raise EWriterError.Create(ERR_TOO_LARGE_AIFF);
  if Length(FSwap) < ABytes then SetLength(FSwap, ABytes);
  Step := FBits div 8;
  I := 0;
  case Step of
    2: while I < ABytes do
       begin
         FSwap[I] := ABuf[I + 1];
         FSwap[I + 1] := ABuf[I];
         Inc(I, 2);
       end;
    3: while I < ABytes do
       begin
         FSwap[I] := ABuf[I + 2];
         FSwap[I + 1] := ABuf[I + 1];
         FSwap[I + 2] := ABuf[I];
         Inc(I, 3);
       end;
    4: while I < ABytes do
       begin
         FSwap[I] := ABuf[I + 3];
         FSwap[I + 1] := ABuf[I + 2];
         FSwap[I + 2] := ABuf[I + 1];
         FSwap[I + 3] := ABuf[I];
         Inc(I, 4);
       end;
  end;
  FStream.WriteBuffer(FSwap[0], ABytes);
end;

procedure TAiffWriter.FinishFile;
var
  Zero: Byte;
  EndPos: Int64;
begin
  if Odd(FBytes) then
  begin
    Zero := 0;
    Put(Zero, 1);
  end;
  if Length(FTag) > 0 then
  begin
    PutTag('ID3 ');
    PutBE32(Length(FTag));
    Put(FTag[0], Length(FTag));
    if Odd(Length(FTag)) then
    begin
      Zero := 0;
      Put(Zero, 1);
    end;
  end;
  EndPos := FStream.Position;
  if EndPos - 8 > Int64($FFFFFFFF) then raise EWriterError.Create(ERR_TOO_LARGE_AIFF);
  FStream.Position := 4;
  PutBE32(Cardinal(EndPos - 8));
  FStream.Position := FFramesPos;
  PutBE32(Cardinal(FBytes div (FChannels * (FBits div 8))));
  FStream.Position := FSsndSizePos;
  PutBE32(Cardinal(FBytes + 8));
  FStream.Position := EndPos;
end;

end.
