unit uAppBackup;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - uAppBackup
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What of the program's data folder goes into the daily backup
  (uDataBackup), and the thread that makes it.

  The items: the play statistics, the playlists and the library (each with
  its journal), the settings file, the equalizer's profiles with their
  imported originals, the biographies and artist pictures set by hand, and
  the copies of tags taken before a repair (what Undo repair
  needs). A journal
  is copied before its snapshot: should the store write a new snapshot in
  between, the copy holds the older journal and the newer snapshot, which
  has everything; the other way round changes could be missing. What comes
  back by itself is left out: thumbnails, downloaded artist texts and
  pictures, the remembered peaks, the log.

  The thread only reads the data folder and writes below its Backups
  folder; it calls nothing of the program's objects, so it may run while
  the program works and saves.
  =============================================================================}

interface

uses
  Classes, SysUtils, uDataBackup;

const
  { the days a backup is kept }
  APP_BACKUP_KEEP = BACKUP_KEEP_DEFAULT;

type
  { TAppBackupThread }
  TAppBackupThread = class(TThread)
  private
    FDataDir: string;
    FDay: TDateTime;
    FCancel: Boolean;
    FReport: TBackupReport;
    FDone: Boolean;
  protected
    procedure Execute; override;
  public
    { the backup of ADay for the data folder; starts at once }
    constructor Create(const ADataDir: string; ADay: TDateTime);
    { stops between two files and leaves nothing behind }
    procedure Cancel;
    { True once the backup has ended; the report is valid then }
    property Done: Boolean read FDone;
    property Report: TBackupReport read FReport;
  end;

{ the files and folders of a data folder that belong to a backup }
function AppBackupItems: TBackupItems;
{ whether the data folder has the backup of that day }
function AppBackupMadeOn(const ADataDir: string; ADay: TDateTime): Boolean;

implementation

uses
  uAppConsts, uSettingsManager, uLibraryManager, uUserStatsManager, uPlaylistStore, uEqStore;

const
  SETTINGS_FILE = 'AulumicNS.ini';
  EQ_FOLDER     = 'Equalizer';
  TAG_BACKUPS_FOLDER = 'TagBackups';

function AppBackupItems: TBackupItems;

  procedure Store(const AFolder, AFile: string; const AMagic: AnsiString);
  begin
    AddBackupItem(Result, BackupFile(AFolder + ChangeFileExt(AFile, '.jnl')));
    AddBackupItem(Result, BackupSnapshot(AFolder + AFile, AMagic));
  end;

begin
  Result := nil;
  Store(FOLDER_LIBRARY, FILE_USER_STATS, STATS_SNAPSHOT_MAGIC);
  Store(FOLDER_PLAYLISTS, FILE_PLAYLISTS, PLAYLISTS_SNAPSHOT_MAGIC);
  Store(FOLDER_LIBRARY, FILE_DB, LIBRARY_SNAPSHOT_MAGIC);
  AddBackupItem(Result, BackupFile(SETTINGS_FILE, @IniFileLooksValid));
  AddBackupItem(Result, BackupFolder(EQ_FOLDER, '*' + EQ_FILE_EXT));
  AddBackupItem(Result, BackupMarked(ExcludeTrailingPathDelimiter(FOLDER_MUSICINFO), FILE_ARTIST_BIO,
    FILE_ARTIST_BIO_USER));
  AddBackupItem(Result, BackupMarked(ExcludeTrailingPathDelimiter(FOLDER_MUSICINFO), FILE_ARTIST_IMAGE,
    FILE_ARTIST_IMAGE_USER));
  AddBackupItem(Result, BackupFolder(TAG_BACKUPS_FOLDER, '*'));
end;

function AppBackupMadeOn(const ADataDir: string; ADay: TDateTime): Boolean;
begin
  Result := DirectoryExists(BackupRootOf(ADataDir) + BackupFolderName(ADay));
end;

{ TAppBackupThread }

constructor TAppBackupThread.Create(const ADataDir: string; ADay: TDateTime);
begin
  FDataDir := ADataDir;
  FDay := ADay;
  FreeOnTerminate := False;
  inherited Create(False);
end;

procedure TAppBackupThread.Cancel;
begin
  FCancel := True;
end;

procedure TAppBackupThread.Execute;
begin
  try
    RunDataBackup(FDataDir, AppBackupItems, FDay, APP_BACKUP_KEEP, FReport, @FCancel);
  except
    on E: Exception do
    begin
      FReport := Default(TBackupReport);
      FReport.Outcome := boFailed;
      FReport.Why := E.Message;
    end;
  end;
  FDone := True;
end;

end.
