unit uMetadataPayloads;

{$mode ObjFPC}{$H+}

// =============================================================================
// AulumicNS - uMetadataPayloads
// Copyright (C) 2026 André Lubke
// Licensed under the GNU General Public License, version 3 (see LICENSE).
//
// Defines the strict data records, structures, and pointer types
// (like TMetadataJob) used to safely pass information between the UI and
// background threads.
// =============================================================================

interface

uses
  Classes, SysUtils;

type
  TMetadataActionType = (matReplayGain, matTagEditor);

  TReplayGainPayload = record
    TrackGain : Double;
    AlbumGain : Double;
    TrackPeak : Double;
    AlbumPeak : Double;
    // A track without an album tag: only the track gain and
    // peak are written (album gain and peak fields are removed)
    TrackOnly : Boolean;
    // Date and size of the file when it was measured (GetScanStamp); a file
    // that has others by the time of the save is not written. 0 = not checked
    ExpectTime: Int64;
    ExpectSize: Int64;
  end;

  TAudioTagValues = record
    Title       : string;
    Artist      : string;
    AlbumArtist : string;
    Composer    : string;
    Performer   : string;
    Work        : string;
    Album       : string;
    Genre       : string;
    Track       : Integer;
    Disc        : Integer;
    // A total typed behind the number ('5/12'); 0 = none typed, the total
    // the file has stays
    TrackTotal  : Integer;
    DiscTotal   : Integer;
    DateStr     : string;
    Comment     : string;
    CustomTags  : string;
  end;

  TTagEditorPayload = record
    Current            : TAudioTagValues;
    // Values as loaded from the file; the custodian only
    // writes the fields where Current differs from Original.
    Original           : TAudioTagValues;
    IsModified         : Boolean;
    CoverModified      : Boolean;
    HasCover           : Boolean;
    CoverData          : TBytes;
    CoverMimeType      : string;
    // The ID3v2 tag is damaged and shall be repaired: it is read with a
    // repairing read, a copy of the old tag is kept, and the file is saved
    // even when no field was changed
    RepairTag          : Boolean;
    // Undo of a repair: the copy of the old tag (a file of
    // uMetadataCustodian.SaveTagBackup) that is written back in place of the
    // tag; no field of this record is written then
    RestoreTagFrom     : string;
  end;

  PMetadataJob = ^TMetadataJob;
  TMetadataJob = record
    FilePath   : string;
    AlbumName  : string;
    ActionType : TMetadataActionType;
    ReplayGain : TReplayGainPayload;
    TagEditor  : TTagEditorPayload;
  end;

{ Date and size of a file exactly as the library scanner reads them
  (TSearchRec), so the library can store them after a save and the next scan
  does not see the program's own write as a change. }
function GetScanStamp(const APath: string; out ATime, ASize: Int64): Boolean;

implementation

uses
  AuAudioTypes;

function GetScanStamp(const APath: string; out ATime, ASize: Int64): Boolean;
var
  SR: TSearchRec;
begin
  ATime  := 0;
  ASize  := 0;
  Result := SysUtils.FindFirst(LongPath(APath), faAnyFile, SR) = 0;
  if Result then
  begin
    try
      ATime := SR.Time;
      ASize := SR.Size;
    finally
      SysUtils.FindClose(SR);
    end;
    Result := ATime > 0;
  end;
end;

end.
