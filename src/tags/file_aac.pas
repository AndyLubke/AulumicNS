{ ==============================================================================
  AulumicNS - file_aac
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The tags of a raw AAC file (.aac) for the tag library (AulumicTag, a fork
  of OvoTag (C) 2011 Marco Caselli): the ID3v2 tag at the start of the file,
  or the ID3v1 tag at its end when there is no other. Most such files have
  none.

  Sample rate, channels, bit rate and length come from the headers of the
  first frames (ALReaderAAC.AdtsQuickInfo): the length is worked out from
  their average size, so reading the tags of a library never walks through
  the files.

  An AAC file has no bit depth: BitDepth stays 0.

  A save works as for an MP3 file (file_mp3.SaveId3TagInFront): the ID3v2
  tag at the start is written anew, everything behind the old one is copied
  byte for byte and compared with the old file before the save counts.
  =============================================================================}
{$I ovotag.inc}
unit file_aac;

interface

uses
  Classes, SysUtils, AudioTag, baseTag, tag_id3v2;

const
  AacFileMask: string = '*.aac;';

type

  { TAacTagReader }

  TAacTagReader = class(TTagReader)
  private
    fTags: TID3Tags;
    fMediaProperty: TMediaProperty;
    fDurationMs: int64;
    // the file was read and holds sound
    fLoaded: boolean;
    // the tag could not be read: what it holds is not known, so nothing is
    // written in its place
    fTagUnread: boolean;
  protected
    function GetDuration: int64; override;
    function GetTags: TTags; override;
    function DumpInfo: TMediaProperty; override;
  public
    function LoadFromFile(const AFileName: Tfilename): boolean; override;
    function SaveToFile(const AFileName: Tfilename): boolean; override;
    function isUpdateable: boolean; override;
  end;

implementation

uses
  CommonFunctions, ALDecAac, ALReaderAAC, file_mp3,
  AuAudioTypes;   // AuOpenFile (paths of 260 characters and more)

{ TAacTagReader }

function TAacTagReader.GetDuration: int64;
begin
  Result := fDurationMs;
end;

function TAacTagReader.GetTags: TTags;
begin
  if not Assigned(fTags) then
    fTags := TID3Tags.Create;
  Result := fTags;
end;

function TAacTagReader.DumpInfo: TMediaProperty;
begin
  Result := fMediaProperty;
end;

function TAacTagReader.isUpdateable: boolean;
begin
  Result := True;
end;

function TAacTagReader.LoadFromFile(const AFileName: Tfilename): boolean;
var
  fStream: TStream;
  Cfg: TAacConfig;
  Kbps, Channels: integer;
begin
  inherited LoadFromFile(AFileName);
  Result         := False;
  fMediaProperty := Default(TMediaProperty);
  fDurationMs    := 0;
  fLoaded        := False;
  fTagUnread     := False;

  if Assigned(fTags) then
    FreeAndNil(fTags);
  fTags := TID3Tags.Create;

  fStream := nil;
  try
    try
      fStream := AuOpenFile(FileName, fmOpenRead or fmShareDenyNone);
      // a read that fails is noticed: the file then does not count as read
      fStream := TCheckedReadStream.Create(fStream);

      // A file without a tag, or with a damaged one, still shows what it is
      try
        fStream.Position := 0;
        fTags.ReadFromStream(fStream);
      except
        on E: Exception do
        begin
          FreeAndNil(fTags);
          fTags := TID3Tags.Create;
          fTagUnread := True;
        end;
      end;

      if not AdtsQuickInfo(fStream, Cfg, fDurationMs, Kbps) then
        Exit(False);
      Channels := Cfg.ChannelConfig;
      if Channels = 0 then
        Channels := 2;
      fMediaProperty.Sampling    := Cfg.SampleRate;
      fMediaProperty.Channels    := Channels;
      fMediaProperty.ChannelMode := DecodeChannelNumber(Channels);
      fMediaProperty.BitRate     := Kbps;
      fMediaProperty.BitDepth    := 0;
      fLoaded := not TCheckedReadStream(fStream).ShortRead;
      Result := not TCheckedReadStream(fStream).ShortRead;
    except
      on E: Exception do
        Result := False;
    end;
  finally
    if Assigned(fStream) then
      FreeAndNil(fStream);
  end;
end;

function TAacTagReader.SaveToFile(const AFileName: Tfilename): boolean;
begin
  // A file that was not read is never written back
  Result := fLoaded and (not fTagUnread) and SaveId3TagInFront(FileName, AFileName, fTags);
end;

initialization
  RegisterTagReader(AacFileMask, TAacTagReader);
end.
