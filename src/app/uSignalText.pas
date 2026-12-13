unit uSignalText;

{ ==============================================================================
  AulumicNS - uSignalText
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What the main window says about the playing stream, as plain functions of
  the engine's snapshot (TSignalInfo), so that it can be checked without a
  window:
    SignalRateLine  - the banner's rate line ("Resample: 352.8 kHz")
    SignalDsdAsDsd  - a DSD file goes to the device as DSD (DoP or native): the
                      volume is fixed at 100 % then and the Tone Control does
                      not apply
    StatusWarnText  - the note at the right end of the status line
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  SysUtils, uAudioUtils;

const
  { what stands in front of the rate }
  RATE_DSD_DIRECT = 'DSD Direct';
  RATE_DSD_TO_PCM = 'DSD to PCM';
  RATE_PCM_TO_DSD = 'PCM to DSD';
  RATE_DSD_TO_DSD = 'DSD to DSD';   // a DSD file converted to PCM and to DSD again
  RATE_RESAMPLE   = 'Resample';
  RATE_DOWNMIX    = 'Downmix';
  RATE_NATIVE     = 'Native Rate';

function SignalDsdAsDsd(const AInfo: TSignalInfo): Boolean;
{ the rate the device runs at, as the banner names it: a DSD rate ("DSD64")
  while DSD goes out as DSD (the PCM frames that carry it run at a sixteenth
  of it), else kHz }
function SignalOutText(const AInfo: TSignalInfo): string;
{ '' while there is nothing to say (no stream, the device not open yet) }
function SignalRateLine(const AInfo: TSignalInfo): string;
{ The note of the status line while music plays. One thing at a time: a save
  that failed (ASaveNote) before an interruption of the sound (ADrops of them
  in this stream; ADropsFresh: the last one a moment ago) before a DSD rate
  the device refused (ADsdCap: 0 nothing refused, 1 DSD as a whole, else the
  DSD rate that plays + 1; ADsdCapFresh: a moment ago). '' : nothing. }
function StatusWarnText(const ASaveNote: string; ADrops: Integer; ADropsFresh: Boolean; ADsdCap: Integer;
  ADsdCapFresh: Boolean): string;

implementation

uses
  uAppConsts, uAppStrings;

function SignalDsdAsDsd(const AInfo: TSignalInfo): Boolean;
begin
  { PCM converted to DSD reaches the device as DSD too, but it is PCM where
    volume and tone control act }
  Result := (AInfo.DoP or AInfo.NativeDsd) and not AInfo.PcmToDsd;
end;

function StatusWarnText(const ASaveNote: string; ADrops: Integer; ADropsFresh: Boolean; ADsdCap: Integer;
  ADsdCapFresh: Boolean): string;
begin
  if ASaveNote <> '' then
    Result := ASaveNote
  else if (ADrops > 0) and ADropsFresh then
  begin
    if ADrops = 1 then Result := 'Sound interrupted'
    else Result := Format('Sound interrupted (%d times)', [ADrops]);
  end
  else if (ADsdCap > 1) and ADsdCapFresh then
    Result := Format('The device refused the DSD rate: playing DSD%d', [ADsdCap - 1])
  else if (ADsdCap = 1) and ADsdCapFresh then
    Result := 'The device refused DSD: playing PCM'
  else
    Result := '';
end;

function SignalOutText(const AInfo: TSignalInfo): string;
begin
  if AInfo.DoP or AInfo.NativeDsd then Result := DsdRateName(AInfo.OutRate * DOP_DSD_FACTOR)
  else Result := FormatRateKHz(AInfo.OutRate);
end;

function SignalRateLine(const AInfo: TSignalInfo): string;
var
  Head: string;
begin
  if (not AInfo.Valid) or (AInfo.OutRate <= 0) then Exit('');
  if AInfo.BitPerfect then Head := LBL_BIT_PERFECT
  else if AInfo.PcmToDsd and AInfo.IsDsd then Head := RATE_DSD_TO_DSD
  else if AInfo.PcmToDsd then Head := RATE_PCM_TO_DSD
  else if SignalDsdAsDsd(AInfo) then Head := RATE_DSD_DIRECT
  else if AInfo.DsdToPcm then Head := RATE_DSD_TO_PCM
  else if AInfo.Resampled then Head := RATE_RESAMPLE
  else if AInfo.DownmixFrom > 0 then Head := RATE_DOWNMIX
  else Head := RATE_NATIVE;
  Result := Head + ': ' + SignalOutText(AInfo);
end;

end.
