unit ALDecOpus;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS - ALDecOpus
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Opus decoder (RFC 6716): one packet per call, 48 kHz out.

  A packet begins with one byte that says how its frames are coded (the
  speech codec, the music codec or both), how wide their band is, how long
  one frame is and whether it has one or two channels; then come one to 48
  frames of that kind, together at most 120 ms. OpusParsePacket takes a
  packet apart without decoding it.

  A frame of both codecs holds the speech codec's sound up to 8 kHz and the
  music codec's bands above it, read from one range decoder one after the
  other. Where an encoder changes from one codec to the other it may add a
  second, short frame of the music codec at the end of the frame (the
  redundancy), which is faded into the sound so the change is not heard.

  A frame that is missing or empty is silence of its length, counted in
  LostFrames; the decoder begins anew behind it. Nothing is made up to hide
  the gap, and a change of codec without redundancy is not smoothed.
  ============================================================================== }

interface

uses
  SysUtils, AuAudioTypes, ALOpusRange, ALDecCelt, ALDecSilk;

const
  OPUS_MAX_PACKET_SAMPLES = 5760;      // 120 ms
  OPUS_MAX_FRAMES = 48;
  OPUS_MAX_FRAME_BYTES = 1275;

type
  TOpusMode = (omSilk, omHybrid, omCelt);
  TOpusError = (oeNone, oeBadPacket, oeNotBuilt);

  TOpusPacket = record
    Mode: TOpusMode;
    EndBand: Integer;                  // the music codec's bands in this width
    SpeechRate: Integer;               // the speech codec's sample rate, 0 without it
    Channels: Integer;                 // of the stream: 1 or 2
    FrameSize: Integer;                // samples of one frame at 48 kHz
    Count: Integer;
    Start: array[0..OPUS_MAX_FRAMES - 1] of Integer;   // of each frame in the packet
    Size: array[0..OPUS_MAX_FRAMES - 1] of Integer;
  end;

  { TOpusDecoder }

  TOpusDecoder = class
  private
    FChannels: Integer;
    FCelt: TCeltDecoder;
    FSilk: TSilkDecoder;
    FPrevMode: TOpusMode;
    FHasPrev: Boolean;
    FPrevRedundancy: Boolean;
    FFade: array[0..119] of Double;
    FSpeech: array[0..2 * 2880 - 1] of SmallInt;
    FGuard0: QWord;
    FExtra: array[0..2 * 240 - 1] of Double;
    FGuard1: QWord;
    FRange: Cardinal;
    FError: TOpusError;
    FLost: Int64;
    procedure FrameLost(ASamples: Integer; AOut: PDouble);
    procedure Fade(AFrom, ATo, AOut: PDouble);
    function DecodeFrame(AData: PByte; ALen: Integer; const APk: TOpusPacket; AOut: PDouble): Boolean;
  public
    { AChannels: the channels handed out, 1 or 2, whatever the packets hold }
    constructor Create(AChannels: Integer);
    destructor Destroy; override;
    procedure Reset;
    { Decodes a packet into AOut, which has room for OPUS_MAX_PACKET_SAMPLES
      times the channels (full scale is -1 to 1; a packet may go beyond it,
      so whoever rounds the samples limits them first).
      Returns the samples per channel, or -1 with LastError.
      A packet of no bytes is one lost frame of ALostSamples samples. }
    function Decode(AData: PByte; ALen: Integer; AOut: PDouble; ALostSamples: Integer = 960): Integer;
    { The same for one of several packets that lie one behind the other in
      a packet of a file with more than two channels: AInFront - another
      follows, so this one says its own length. AUsed: its bytes. }
    function DecodePart(AData: PByte; ALen: Integer; AInFront: Boolean; AOut: PDouble; out AUsed: Integer): Integer;
    { The decoder begins anew after sound that is missing }
    procedure Lost;
    procedure CheckGuards;
    property Channels: Integer read FChannels;
    { The state of the range decoder after the packet's last frame }
    property FinalRange: Cardinal read FRange;
    property LastError: TOpusError read FError;
    property LostFrames: Int64 read FLost;
  end;

{ Takes a packet apart. False: it is not one the format allows }
function OpusParsePacket(AData: PByte; ALen: Integer; out APacket: TOpusPacket): Boolean;
{ The same for a packet that says the length of its last frame itself and
  may be followed by more: AUsed is where it ends }
function OpusParsePart(AData: PByte; ALen: Integer; ASelf: Boolean; out APacket: TOpusPacket;
  out AUsed: Integer): Boolean;
{ The samples per channel of a packet at 48 kHz; 0 for one that is not valid }
function OpusPacketSamples(AData: PByte; ALen: Integer): Integer;
{ The same from the packet's first two bytes alone, without a look at its
  frames: for a packet that holds several streams, whose first bytes say the
  length of them all }
function OpusHeadSamples(AData: PByte; ALen: Integer): Integer;

implementation

function ParseSize(AData: PByte; ALen: Integer; out ASize: Integer): Integer;
begin
  ASize := -1;
  if ALen < 1 then
    Exit(-1);
  if AData[0] < 252 then
  begin
    ASize := AData[0];
    Exit(1);
  end;
  if ALen < 2 then
    Exit(-1);
  ASize := 4 * AData[1] + AData[0];
  Result := 2;
end;

function OpusParsePacket(AData: PByte; ALen: Integer; out APacket: TOpusPacket): Boolean;
var
  Used: Integer;
begin
  Result := OpusParsePart(AData, ALen, False, APacket, Used);
end;

function OpusParsePart(AData: PByte; ALen: Integer; ASelf: Boolean; out APacket: TOpusPacket;
  out AUsed: Integer): Boolean;
const
  CELT_END: array[0..3] of Integer = (13, 17, 19, 21);
var
  Toc, Ch, P, Tmp: Integer;
  At, Len, I, Bytes, Last, Sz, Pad: Integer;
  Cbr: Boolean;
begin
  Result := False;
  AUsed := 0;
  Pad := 0;
  APacket := Default(TOpusPacket);
  if (AData = nil) or (ALen < 1) then
    Exit;
  Toc := AData[0];
  if (Toc and $80) <> 0 then
  begin
    APacket.Mode := omCelt;
    APacket.FrameSize := 120 shl ((Toc shr 3) and 3);
    APacket.EndBand := CELT_END[(Toc shr 5) and 3];
  end
  else if (Toc and $60) = $60 then
  begin
    APacket.Mode := omHybrid;
    APacket.SpeechRate := 16000;
    if (Toc and $08) <> 0 then
      APacket.FrameSize := 960
    else
      APacket.FrameSize := 480;
    if (Toc and $10) <> 0 then
      APacket.EndBand := 21
    else
      APacket.EndBand := 19;
  end
  else
  begin
    APacket.Mode := omSilk;
    if ((Toc shr 3) and 3) = 3 then
      APacket.FrameSize := 2880
    else
      APacket.FrameSize := 480 shl ((Toc shr 3) and 3);
    case (Toc shr 5) and 3 of
      0:
        begin
          APacket.SpeechRate := 8000;
          APacket.EndBand := 13;
        end;
      1:
        begin
          APacket.SpeechRate := 12000;
          APacket.EndBand := 17;
        end;
    else
      begin
        APacket.SpeechRate := 16000;
        APacket.EndBand := 17;
      end;
    end;
  end;
  if (Toc and 4) <> 0 then
    APacket.Channels := 2
  else
    APacket.Channels := 1;

  At := 1;
  Len := ALen - 1;
  Last := Len;
  Cbr := False;
  case Toc and 3 of
    0:
      APacket.Count := 1;
    1:
      begin
        APacket.Count := 2;
        Cbr := True;
        if not ASelf then
        begin
          if (Len and 1) <> 0 then
            Exit;
          Last := Len div 2;
          APacket.Size[0] := Last;
        end;
      end;
    2:
      begin
        APacket.Count := 2;
        Bytes := ParseSize(AData + At, Len, Sz);
        if (Sz < 0) or (Sz > Len - Bytes) then
          Exit;
        Dec(Len, Bytes);
        Inc(At, Bytes);
        APacket.Size[0] := Sz;
        Last := Len - Sz;
      end;
  else
    begin
      if Len < 1 then
        Exit;
      Ch := AData[At];
      Inc(At);
      Dec(Len);
      APacket.Count := Ch and $3F;
      if (APacket.Count <= 0) or (APacket.FrameSize * APacket.Count > OPUS_MAX_PACKET_SAMPLES) then
        Exit;
      if (Ch and $40) <> 0 then
        repeat
          if Len <= 0 then
            Exit;
          P := AData[At];
          Inc(At);
          Dec(Len);
          if P = 255 then Tmp := 254 else Tmp := P;
          Dec(Len, Tmp);
          Inc(Pad, Tmp);
        until P <> 255;
      if Len < 0 then
        Exit;
      Cbr := (Ch and $80) = 0;
      if not Cbr then
      begin
        Last := Len;
        for I := 0 to APacket.Count - 2 do
        begin
          Bytes := ParseSize(AData + At, Len, Sz);
          if (Sz < 0) or (Sz > Len - Bytes) then
            Exit;
          Dec(Len, Bytes);
          Inc(At, Bytes);
          APacket.Size[I] := Sz;
          Dec(Last, Bytes + Sz);
        end;
        if Last < 0 then
          Exit;
      end
      else if not ASelf then
      begin
        Last := Len div APacket.Count;
        if Last * APacket.Count <> Len then
          Exit;
        for I := 0 to APacket.Count - 2 do
          APacket.Size[I] := Last;
      end;
    end;
  end;
  if ASelf then
  begin
    { the length of the last frame, or of every frame when all are alike }
    Bytes := ParseSize(AData + At, Len, Sz);
    if (Sz < 0) or (Sz > Len - Bytes) then
      Exit;
    Dec(Len, Bytes);
    Inc(At, Bytes);
    if Cbr then
    begin
      if Sz * APacket.Count > Len then
        Exit;
      for I := 0 to APacket.Count - 1 do
        APacket.Size[I] := Sz;
    end
    else
    begin
      if Bytes + Sz > Last then
        Exit;
      APacket.Size[APacket.Count - 1] := Sz;
    end;
  end
  else
  begin
    if Last > OPUS_MAX_FRAME_BYTES then
      Exit;
    APacket.Size[APacket.Count - 1] := Last;
  end;
  for I := 0 to APacket.Count - 1 do
  begin
    APacket.Start[I] := At;
    Inc(At, APacket.Size[I]);
  end;
  AUsed := At + Pad;
  Result := AUsed <= ALen;
end;

function OpusPacketSamples(AData: PByte; ALen: Integer): Integer;
var
  P: TOpusPacket;
begin
  if OpusParsePacket(AData, ALen, P) then
    Result := P.Count * P.FrameSize
  else
    Result := 0;
end;

function OpusHeadSamples(AData: PByte; ALen: Integer): Integer;
var
  Toc, Size, Count: Integer;
begin
  Result := 0;
  if (AData = nil) or (ALen < 1) then
    Exit;
  Toc := AData[0];
  if (Toc and $80) <> 0 then
    Size := 120 shl ((Toc shr 3) and 3)
  else if (Toc and $60) = $60 then
    Size := 480 shl ((Toc shr 3) and 1)
  else if ((Toc shr 3) and 3) = 3 then
    Size := 2880
  else
    Size := 480 shl ((Toc shr 3) and 3);
  case Toc and 3 of
    0: Count := 1;
    1, 2: Count := 2;
  else
    begin
      if ALen < 2 then
        Exit;
      Count := AData[1] and $3F;
    end;
  end;
  if (Count > 0) and (Size * Count <= OPUS_MAX_PACKET_SAMPLES) then
    Result := Size * Count;
end;

{ TOpusDecoder }

constructor TOpusDecoder.Create(AChannels: Integer);
var
  I: Integer;
  A, W: Double;
begin
  inherited Create;
  if AChannels < 1 then AChannels := 1;
  if AChannels > 2 then AChannels := 2;
  FChannels := AChannels;
  FCelt := TCeltDecoder.Create(AChannels);
  FSilk := TSilkDecoder.Create(AChannels);
  { the music codec's window, squared: how much of the new sound a fade
    takes at each of its 120 samples }
  for I := 0 to 119 do
  begin
    A := Sin(0.5 * Pi * (I + 0.5) / 120);
    W := Sin(0.5 * Pi * A * A);
    FFade[I] := W * W;
  end;
  FGuard0 := AU_GUARD;
  FGuard1 := AU_GUARD;
end;

destructor TOpusDecoder.Destroy;
begin
  FSilk.Free;
  FCelt.Free;
  inherited Destroy;
end;

procedure TOpusDecoder.Reset;
begin
  FCelt.Reset;
  FSilk.Reset;
  FHasPrev := False;
  FPrevRedundancy := False;
  FRange := 0;
  FError := oeNone;
end;

procedure TOpusDecoder.CheckGuards;
begin
  FCelt.CheckGuards;
  FSilk.CheckGuards;
  if (FGuard0 <> AU_GUARD) or (FGuard1 <> AU_GUARD) then
  begin
    FGuard0 := AU_GUARD;
    FGuard1 := AU_GUARD;
    raise EAuGuard.Create('Opus decoder: a buffer was overrun');
  end;
end;

procedure TOpusDecoder.FrameLost(ASamples: Integer; AOut: PDouble);
begin
  FillChar(AOut^, ASamples * FChannels * SizeOf(Double), 0);
  FCelt.Reset;
  FSilk.Reset;
  FHasPrev := False;
  FPrevRedundancy := False;
  Inc(FLost);
  FRange := 0;
end;

{ 2.5 ms from one sound into the other }
procedure TOpusDecoder.Fade(AFrom, ATo, AOut: PDouble);
var
  I, C: Integer;
begin
  for C := 0 to FChannels - 1 do
    for I := 0 to 119 do
      AOut[I * FChannels + C] := FFade[I] * ATo[I * FChannels + C] + (1 - FFade[I]) * AFrom[I * FChannels + C];
end;

function TOpusDecoder.DecodeFrame(AData: PByte; ALen: Integer; const APk: TOpusPacket; AOut: PDouble): Boolean;
const
  SILENCE: array[0..1] of Byte = ($FF, $FF);
var
  Rd, Rd2: TOpusRange;
  Size, Done, N, I, RedBytes, PacketMs: Integer;
  Redundancy, CeltToSilk: Boolean;
  RedRange: Cardinal;
begin
  Result := False;
  Size := APk.FrameSize;
  if ALen <= 1 then
  begin
    FrameLost(Size, AOut);
    Exit(True);
  end;
  Rd.Init(AData, Cardinal(ALen));
  Redundancy := False;
  CeltToSilk := False;
  RedBytes := 0;
  RedRange := 0;

  if APk.Mode <> omCelt then
  begin
    if FHasPrev and (FPrevMode = omCelt) then
      FSilk.Reset;
    PacketMs := Size div 48;
    if PacketMs < 10 then
      PacketMs := 10;
    Done := 0;
    repeat
      try
        if not FSilk.Decode(Rd, APk.Channels, APk.SpeechRate, PacketMs, Done = 0,
          @FSpeech[Done * FChannels], N) then
          Exit;
      except
        on ESilkError do
          Exit;
      end;
      if (N <= 0) or (Done + N > Size) then
        Exit;
      Inc(Done, N);
    until Done >= Size;

    { a short frame of the music codec at the end, for a change of codec }
    if Rd.Tell + 17 + 20 * Ord(APk.Mode = omHybrid) <= 8 * ALen then
    begin
      if APk.Mode = omHybrid then
        Redundancy := Rd.BitLogp(12) <> 0
      else
        Redundancy := True;
      if Redundancy then
      begin
        CeltToSilk := Rd.BitLogp(1) <> 0;
        if APk.Mode = omHybrid then
          RedBytes := Integer(Rd.UInt(256)) + 2
        else
          RedBytes := ALen - ((Rd.Tell + 7) shr 3);
        Dec(ALen, RedBytes);
        if ALen * 8 < Rd.Tell then
        begin
          ALen := 0;
          RedBytes := 0;
          Redundancy := False;
        end;
        Dec(Rd.Storage, RedBytes);
      end;
    end;
  end;

  FCelt.EndBand := APk.EndBand;
  FCelt.StreamChannels := APk.Channels;
  if Redundancy and CeltToSilk then
  begin
    FCelt.StartBand := 0;
    Rd2.Init(AData + ALen, Cardinal(RedBytes));
    if not FCelt.Decode(Rd2, RedBytes, 240, @FExtra[0]) then
      Exit;
    RedRange := FCelt.FinalRange;
  end;

  if APk.Mode <> omSilk then
  begin
    if APk.Mode = omHybrid then
      FCelt.StartBand := 17
    else
      FCelt.StartBand := 0;
    if FHasPrev and (APk.Mode <> FPrevMode) and (not FPrevRedundancy) then
      FCelt.Reset;
    if ALen <= 1 then
      FCelt.DecodeLost(Size, AOut)
    else if not FCelt.Decode(Rd, ALen, Size, AOut) then
      Exit;
  end
  else
  begin
    FillChar(AOut^, Size * FChannels * SizeOf(Double), 0);
    { what the music codec still holds of the frame before }
    if FHasPrev and (FPrevMode = omHybrid) and not (Redundancy and CeltToSilk and FPrevRedundancy) then
    begin
      FCelt.StartBand := 0;
      Rd2.Init(@SILENCE[0], 2);
      if not FCelt.Decode(Rd2, 2, 120, AOut) then
        Exit;
    end;
  end;

  if APk.Mode <> omCelt then
    for I := 0 to Size * FChannels - 1 do
      AOut[I] := AOut[I] + FSpeech[I] * (1.0 / 32768.0);

  if Redundancy and not CeltToSilk then
  begin
    FCelt.Reset;
    FCelt.StartBand := 0;
    Rd2.Init(AData + ALen, Cardinal(RedBytes));
    if not FCelt.Decode(Rd2, RedBytes, 240, @FExtra[0]) then
      Exit;
    RedRange := FCelt.FinalRange;
    Fade(AOut + FChannels * (Size - 120), @FExtra[FChannels * 120], AOut + FChannels * (Size - 120));
  end;
  if Redundancy and CeltToSilk and ((not FHasPrev) or (FPrevMode <> omSilk) or FPrevRedundancy) then
  begin
    Move(FExtra[0], AOut^, 120 * FChannels * SizeOf(Double));
    Fade(@FExtra[FChannels * 120], AOut + FChannels * 120, AOut + FChannels * 120);
  end;

  if ALen <= 1 then
    FRange := 0
  else
    FRange := Rd.Rng xor RedRange;
  FPrevMode := APk.Mode;
  FHasPrev := True;
  FPrevRedundancy := Redundancy and not CeltToSilk;
  Result := True;
end;

procedure TOpusDecoder.Lost;
begin
  FCelt.Reset;
  FSilk.Reset;
  FHasPrev := False;
  FPrevRedundancy := False;
  FRange := 0;
end;

function TOpusDecoder.DecodePart(AData: PByte; ALen: Integer; AInFront: Boolean; AOut: PDouble;
  out AUsed: Integer): Integer;
var
  Pk: TOpusPacket;
  I: Integer;
  Dst: PDouble;
begin
  FError := oeNone;
  AUsed := 0;
  if (AData = nil) or (ALen <= 0) or not OpusParsePart(AData, ALen, AInFront, Pk, AUsed) then
  begin
    FError := oeBadPacket;
    Exit(-1);
  end;
  Dst := AOut;
  for I := 0 to Pk.Count - 1 do
  begin
    if not DecodeFrame(AData + Pk.Start[I], Pk.Size[I], Pk, Dst) then
    begin
      FError := oeBadPacket;
      Lost;
      Exit(-1);
    end;
    Inc(Dst, Pk.FrameSize * FChannels);
  end;
  CheckGuards;
  Result := Pk.Count * Pk.FrameSize;
end;

function TOpusDecoder.Decode(AData: PByte; ALen: Integer; AOut: PDouble; ALostSamples: Integer): Integer;
var
  N, Used: Integer;
begin
  FError := oeNone;
  if (AData = nil) or (ALen <= 0) then
  begin
    N := ALostSamples;
    if (N < 120) or (N > OPUS_MAX_PACKET_SAMPLES) or (N mod 120 <> 0) then
      N := 960;
    FrameLost(N, AOut);
    Exit(N);
  end;
  Result := DecodePart(AData, ALen, False, AOut, Used);
end;

end.
