unit uAppStrings;

{$mode ObjFPC}{$H+}

// =============================================================================
// AulumicNS - uAppStrings
// Copyright (C) 2026 Andy
// Licensed under the GNU General Public License, version 3 (see LICENSE).
//
// The central repository for all static user-facing application strings.
// =============================================================================

interface

uses
  SysUtils, uAppConsts;

function GetWasapiErrorString(hr: HRESULT): string;
// A combo box shows the DisplayName of each option of AArray and leaves out
// the '-' separators (DataStr = ''), so row N of the combo box is
// not AArray[N] when AArray has them. These convert between the two by
// position (never by the row's text). -1 = no such option / row.
//   OptionOfComboRow: the AArray index of combo row ARow
//   ComboRowOfOption: the combo row of AArray[AOptionIndex]
//   FormatOptionByData: the AArray index whose DataStr is AValue
function OptionOfComboRow(const AArray: array of TFormatDef; ARow: Integer): Integer;
function ComboRowOfOption(const AArray: array of TFormatDef; AOptionIndex: Integer): Integer;
function FormatOptionByData(const AArray: array of TFormatDef; const AValue: string): Integer;

const
  // =========================================================================
  // 1. DIALOG TITLES (Prefix: TITLE_)
  // =========================================================================
  TITLE_ERROR                 = 'Error';
  TITLE_FILE_IN_USE           = 'File in use';
  TITLE_PLAYBACK_ERROR        = 'Playback error';
  TITLE_CONFIRM_DELETE        = 'Confirm deletion';
  TITLE_JUST_A_MOMENT         = 'Just a moment...';
  TITLE_NEW_PLAYLIST          = 'New playlist';
  TITLE_EDIT_PLAYLIST         = 'Edit playlist';
  TITLE_NEW_AUTOPLAYLIST      = 'New auto-playlist';
  TITLE_EDIT_AUTOPLAYLIST     = 'Edit auto-playlist';
  TITLE_WARNING               = 'Warning';
  TITLE_ADD_FILES             = 'Add audio files to playlist';
  TITLE_ENGINE_BUSY           = 'Engine busy';
  TITLE_LIBRARY_EMPTY         = 'Library empty';
  TITLE_SELECTION_EMPTY       = 'Selection empty';
  TITLE_FILE_BUSY             = 'File busy';
  TITLE_AUDIO_DEVICE_ERROR    = 'Audio device error';
  TITLE_SCAN_IN_PROGRESS      = 'Scan in progress';
  TITLE_SCAN_QUEUED           = 'Library scan queued';
  TITLE_TAGS_NOT_SAVED        = 'Tags not saved';
  TITLE_PREFERENCES           = 'Preferences';
  TITLE_REPAIR_LIBRARY        = 'Repair library database';
  TITLE_SCANNING_FILES        = 'Scanning files...';
  TITLE_STORAGE_OFFLINE       = 'Storage offline';
  TITLE_MISSING_FILES         = 'Missing files detected';

  // =========================================================================
  // 2. STATIC UI LABELS & FALLBACKS (Prefix: LBL_)
  // =========================================================================
  LBL_UNKNOWN_ARTIST          = 'Unknown Artist';
  LBL_UNKNOWN_ALBUM           = 'Unknown Album';
  LBL_UNKNOWN_GENRE           = 'Unknown Genre';
  LBL_UNKNOWN_COMPOSER        = 'Unknown Composer';
  TITLE_LIBRARY_OLD_FORMAT    = 'Library update';
  MSG_LIBRARY_OLD_FORMAT      = 'This library was made by an earlier version of Aulumic and has to be updated.' +
                                sLineBreak + sLineBreak +
                                'Do you want to update it now? This reads the tags of all music files and can take a while; ' +
                                'music can go on playing.';
  LBL_UNKNOWN_DEVICE          = 'Unknown Device';
  LBL_ARTIST_INFO_UNAVAILABLE = 'No artist information available.';

  LBL_DEFAULT_PLAYLIST        = 'Default PlayList';
  LBL_USE_GLOBAL_PREFS        = '[ Use global preferences ]';
  LBL_CUSTOM_PREFS            = '[Custom]';
  // Short enough for the narrowest field (Track, Disc)
  LBL_UNIQUE_PER_TRACK        = 'Unique';
  LBL_MULTIPLE_VALUES         = 'Varies';
  LBL_NOT_AVAILABLE           = ' (not available)';  // Suffix for an unreachable library folder

  // Standard Button Labels (uMetadataCustodian)
  LBL_BTN_RETRY               = 'Retry';
  LBL_BTN_DISCARD             = 'Discard';
  LBL_META_KIND_TAGS          = 'tags';        // kind of a failed save in the "Tags Not Saved" dialog
  LBL_META_KIND_REPLAYGAIN    = 'ReplayGain';

  LBL_BY_ALBUM                = 'By album';
  LBL_BY_FOLDER               = 'By folder';
  LBL_FLAT_LIST               = 'Flat list (no groups)';
  LBL_CODEC_DSD               = 'DSD';
  FMT_MENU_DSD_DOP            = 'Native DSD%d (DoP Output)';
  FMT_MENU_DSD_PCM            = 'DSD%d (PCM Conversion)';
  LBL_MENU_NATIVE_RATE        = 'Native rate (bypass)';
  LBL_COLLAPSE_NODE           = 'Collapse node';
  LBL_EXPAND_NODE             = 'Expand node';
  LBL_EMBEDDED_ART            = 'Embedded';
  LBL_NO_DURATION             = '-:--';
  LBL_CHANNELS_MONO           = 'Mono';
  LBL_CHANNELS_STEREO         = 'Stereo';
  // Hints
  HINT_SHUFFLE_OFF            = 'Shuffle: off (Ctrl+S)';
  HINT_SHUFFLE_TRACKS         = 'Shuffle: tracks (Ctrl+S)';
  HINT_SHUFFLE_ALBUMS         = 'Shuffle: albums (Ctrl+S)';
  HINT_REPEAT_OFF             = 'Repeat: off (Ctrl+R)';
  HINT_REPEAT_ALL             = 'Repeat: all (Ctrl+R)';
  HINT_REPEAT_TRACK           = 'Repeat: one track (Ctrl+R)';

  // =========================================================================
  // 3. STATUS BAR & PROGRESS TEXT (Prefix: STATUS_)
  // =========================================================================
  STATUS_IDLE                 = '';
  STATUS_PREP_SCAN            = 'Preparing library scan...';
  STATUS_SCANNING_FULL        = 'Scanning library...';
  STATUS_REPAIRING_FULL       = 'Repairing library...';
  STATUS_BTN_RPSCANNING       = '[ ReplayGain scanning... Click here to view ]';
  FMT_STATUS_BTN_RPSCANNING   = '[ ReplayGain scanning (%d/%d)... Click here to view ]';  // album x of y
  STATUS_CLEANING_CACHE       = 'Cleaning cache...';
  STATUS_PREPARING_TRACK_UPDATES = 'Preparing track updates...';
  FMT_STATUS_SAVING_METADATA  = 'Saving track metadata (%d / %d)...';
  FMT_STATUS_SAVING_METADATA_PCT = 'Saving track metadata (%d / %d), %d %%...';
  STATUS_FINALIZING_UPDATES   = 'Finalizing updates...';
  FMT_STATUS_SCAN_FOUND       = '%s (%d found)';
  FMT_STATUS_SCAN_TRACKS      = '%s (Tracks: %d / %d)';
  FMT_STATUS_SCANNING_TRACK   = 'Scanning track %d of %d...';
  FMT_STATUS_RG_CHECKING      = 'Checking existing tags %d/%d...';
  STATUS_RG_SKIPPING          = '(Skipping — already scanned)';
  FMT_STATUS_RG_FAST_FORWARD  = 'Fast-forwarding Album %d of %d...';
  FMT_STATUS_RG_ANALYZING     = 'Analysing album %d of %d (track %d/%d)';
  FMT_STATUS_RG_PARALLEL      = '%s  (+%d more)';   // the track started last, the others in work
  STATUS_RG_DECODE_ERROR      = 'Decode error / unsupported';
  STATUS_RG_ALBUM_INCOMPLETE  = 'Album incomplete (not saved)';

  // =========================================================================
  // 4. MESSAGES use in MessageBoxes (Prefix: MSG_)
  // =========================================================================
  MSG_BACKGROUND_IO_BUSY      = 'Background file updates are running.' + sLineBreak + sLineBreak +
                                'Please wait a few seconds and try again.';
  MSG_IMPORT_COMPLETE         = 'Import complete!';
  FMT_MSG_IMPORTED_AS         = 'Import complete!' + sLineBreak + sLineBreak +
                                'A playlist with that name already exists, so the playlist was saved as "%s".';
  MSG_EXPORT_COMPLETE         = 'Export complete!';
  MSG_NO_VALID_TRACKS         = 'No valid tracks found in the current selection.';
  MSG_FILE_BUSY               = 'This audio track is currently being updated in the background.' + sLineBreak +
                                'Please try playing it again in a few seconds.';
  MSG_DEVICE_SETTINGS_FAILED  = 'Could not apply settings to the audio device.';
  MSG_SCAN_IN_PROGRESS        = 'A library scan is already running.';
  MSG_BACKGROUND_TASK_RUNNING = 'A background task is currently running.';
  MSG_SCAN_QUEUED             = 'A library scan has been queued and will start automatically once this task is complete.';
  MSG_REPAIR_LIBRARY_CONFIRM  = 'This will completely rebuild your current library and perform a deep scan from scratch.' + sLineBreak +
                                'This may take a while depending on the size of your library.' + sLineBreak + sLineBreak +
                                'Are you sure you want to proceed?';
  MSG_STORAGE_OFFLINE         = 'One or more of the selected tracks are located on a disconnected drive.' + sLineBreak + sLineBreak +
                                'Please reconnect the drive to edit these tags.';
  MSG_MISSING_FILES_RESCAN    = 'One or more of the selected tracks no longer exist on your drive.' + sLineBreak + sLineBreak +
                                'Would you like to rescan your library now to fix these broken links?';

  // =========================================================================
  // 5. PASCAL FORMAT TEMPLATES (Prefix: FMT_ requires SafeFormat %s %d)
  // =========================================================================
  FMT_LOG_SCAN_CHANGES        = '[Library Manager] Scan complete. Found %d tracks (%d added, %d modified, %d deleted). Saving database...';
  FMT_LOG_SCAN_NO_CHANGES     = '[Library Manager] Scan complete. Found %d tracks. No changes detected.';

  FMT_ERR_NAME_DUPLICATE      = 'The name "%s" already exists.' + sLineBreak + 'Please choose a different name.';
  FMT_ERR_PLAYEDIT_RESERVED   = '"%s" is a reserved system playlist name.' + sLineBreak + 'Please choose a different name.';

  // Scan now / Repair in Preferences > Library with a folder taken off the
  // list (TPrefsForm.MayApplyFolders): the folders, one per line
  TITLE_TAKE_OUT_FOLDERS      = 'Remove folders from the library';
  FMT_MSG_TAKE_OUT_FOLDERS    = 'The scan removes these folders and their tracks from the library:' + sLineBreak + sLineBreak +
                                '%s' + sLineBreak + sLineBreak +
                                'This happens at once. Cancel in Preferences does not bring them back.' + sLineBreak + sLineBreak +
                                'Are you sure you want to remove them and scan?';
  BTN_REMOVE_AND_SCAN         = 'Remove and scan';
  BTN_DO_NOT_SCAN             = 'Cancel';

  // A file of the program's own data that another program holds at the start
  // (TMainForm.AskFileInUse): what the file is, then its path
  FMT_MSG_FILE_IN_USE         = 'The %s cannot be opened because another program is using it:' + sLineBreak + sLineBreak +
                                '%s' + sLineBreak + sLineBreak +
                                'Nothing has been changed. Close the other program or wait a moment, then try again.';
  FILE_IN_USE_LIBRARY         = 'library file';
  FILE_IN_USE_STATS           = 'file with the ratings and play counts';
  FILE_IN_USE_PLAYLISTS       = 'playlists file';
  FILE_IN_USE_SETTINGS        = 'settings file';
  FMT_LOG_SETTINGS_IN_USE     = '[Start-up] The settings file is in use by another program: %s';
  LOG_SETTINGS_IN_USE_TOOL    = '[Start-up] The settings file is in use by another program; this test run goes on with the default settings and writes none.';
  BTN_TRY_AGAIN               = 'Try again';
  BTN_QUIT                    = 'Quit';
  // The data folder at the start (uAppLifetime.CheckDataFolderAtStart): it
  // cannot be written; another copy of the program is using it
  TITLE_DATA_NOT_WRITABLE     = 'Data folder not writable';
  FMT_MSG_DATA_NOT_WRITABLE   = 'Aulumic cannot write to its data folder:' + sLineBreak + sLineBreak +
                                '%s' + sLineBreak + sLineBreak +
                                'It can start with what the folder holds, but changes to the settings, the library, the ratings and the playlists will not be saved.';
  BTN_START_ANYWAY            = 'Start anyway';
  TITLE_DATA_IN_USE           = 'Data in use';
  FMT_MSG_DATA_IN_USE         = 'Another copy of Aulumic is using this data folder:' + sLineBreak + sLineBreak +
                                '%s' + sLineBreak + sLineBreak +
                                'It was started by another Windows user or on another PC. Two copies would overwrite each other''s changes, so only one can use the folder at a time. Close the other copy, then try again.';
  FMT_LOG_DATA_FOLDER         = '[Start-up] Data folder: %s (%s).';
  LOG_DATA_FOLDER_PORTABLE    = 'next to the program';
  LOG_DATA_FOLDER_ROAMING     = 'in the roaming folder: the program folder holds no data and cannot be written';
  LOG_DATA_NOT_WRITABLE       = '[Start-up] The data folder cannot be written: nothing will be saved.';
  LOG_DATA_IN_USE             = '[Start-up] The data folder is in use by another copy of the program.';
  LOG_DATA_IN_USE_TOOL        = '[Start-up] The data folder is in use by another copy of the program; this test run goes on without its lock.';
  LOG_DATA_LOCK_FAILED        = '[Start-up] The lock file of the data folder could not be made.';
  // A save that failed: the note in the status line, the message at closing
  // (TMainForm.CheckSaves, AskNotSaved)
  SAVE_WHAT_LIBRARY           = 'The library';
  SAVE_WHAT_STATS             = 'The ratings and play counts';
  SAVE_WHAT_PLAYLISTS         = 'The playlists';
  SAVE_WHAT_SETTINGS          = 'The settings';
  FMT_STATUS_NOT_SAVED        = '%s could not be saved';
  STATUS_BACKUP_NOT_MADE      = 'The daily backup of the data could not be made (see the log)';
  TITLE_NOT_SAVED             = 'Not saved';
  FMT_MSG_NOT_SAVED           = 'These changes could not be saved:' + sLineBreak + sLineBreak +
                                '%s' + sLineBreak +
                                'Check that the disk has free space and that the file is not read-only or in use by another program, then try again. Closing anyway can lose these changes.';
  FMT_MSG_NOT_SAVED_ITEM      = '- %s: %s' + sLineBreak + '  %s' + sLineBreak;
  BTN_CLOSE_ANYWAY            = 'Close anyway';
  // For TMainForm.AppException
  FMT_ERR_UNEXPECTED          = 'An unexpected error occurred:' + sLineBreak + sLineBreak +
                                '%s' + sLineBreak + sLineBreak +
                                'The details have been written to the log.';
  FMT_ERR_SHORTCUT_FILESAVE   = 'Could not save the virtual folder: ' + sLineBreak + 'Error: %s';
  FMT_ERR_PL_EXPORT           = 'Failed to export playlist:' + sLineBreak + 'Error: %s';
  FMT_CONFIRM_DELETE_ONE_PL   = 'Are you sure you want to delete %s?';
  FMT_CONFIRM_DELETE_MULTI_PL = 'Are you sure you want to delete %d selected playlists?';

  FMT_MSG_FILE_NOT_FOUND      = 'The file could not be found or the drive is offline:' + sLineBreak + 'Path: "%s"';
  FMT_MSG_DEVICE_SETTINGS_FAILED = 'Could not apply settings to the audio device:' + sLineBreak + '%s';
  FMT_RES_DSD                 = 'DSD%d';
  FMT_RES_PCM                 = '%d-bit / %.1f kHz';
  FMT_MSG_SAVE_FAILED_HEAD    = '%d of %d files could not be updated:';
  FMT_MSG_SAVE_FAILED_LINE    = '• %s (%s): %s';
  FMT_MSG_SAVE_FAILED_MORE    = '… and %d more files (see the application log).';
  MSG_SAVE_FAILED_RETRY       = 'Retry to save these files again, or Discard the changes.';
  FMT_TOP_META_TRACK_OF       = 'Track %d of %d  •  %s / %s';
  FMT_TOP_META_TRACK          = 'Track %d  •  %s';
  FMT_RATE_KHZ_DEC            = '%.1f kHz';
  FMT_RATE_KHZ_INT            = '%d kHz';
  FMT_DURATION_HM             = '%dh %dm';
  FMT_DURATION_MS             = '%dm %ds';
  FMT_INS_SAMPLE_RATE         = '%d Hz';
  FMT_INS_BIT_DEPTH           = '%d-bit';
  FMT_SIZE_MB                 = '%.2f MB';
  FMT_INS_RATING              = '%d / 5';
  FMT_COVER_PAGE_INFO         = '%s   •   [%d/%d] %s';
  FMT_COVER_INFO_DSD          = 'DSD%d (1-bit / %.1f MHz)  •  %s';
  FMT_COVER_INFO_PCM          = '%d-bit / %.1f kHz  •  %s';
  FMT_CHANNELS_MULTI          = '%d Channels';

  // =========================================================================
  // 6. ENGINE TAG TEMPLATES (Prefix: TAGFMT_ requires custom text replacement)
  // =========================================================================
  LBL_BIT_PERFECT             = 'Bit-Perfect';
  // Top banner while a track is being opened
  LBL_WAITING_FOR_DRIVE       = 'Waiting for drive...';
  FMT_LOG_PLAYBACK_STALLED    = '[Playback] Playback of "%s" waited %d.%d s for the drive (slow or sleeping drive?).';
  FMT_LOG_SLOW_OPEN           = '[Playback] Opening "%s" took %d.%d s (slow or sleeping drive?).';

  // =========================================================================
  // 7. ERROR MESSAGES (Prefix: ERR_)
  // =========================================================================

  // 7A. Startup & File System Errors
  ERR_FILE_NOT_FOUND          = 'File not found:';

  // 7B. Audio Engine & WASAPI Errors
  ERR_AUDIO_UNKNOWN           = 'An unknown system or driver fault occurred during audio playback. Please check the DAC connection or restart the program.';
  ERR_AUDIO_INVALID           = 'Invalid audio format or corrupted file header.';
  ERR_AUDIO_INUSE             = 'The audio device is being used by another application in Exclusive Mode.';
  ERR_AUDIO_EXCLDISABLED      = 'Exclusive Mode is disabled for this device in Windows Sound Settings.';
  ERR_AUDIO_RATE              = 'The selected Sample rate is not supported by this device.';
  ERR_AUDIO_DISABLED          = 'Audio device disconnected or invalid output. Please check the DAC settings.';
  ERR_AUDIO_RESOURCES_INVALID = 'The device reset the audio stream (for example when it was switched on or off).';
  ERR_AUDIO_DEVICE_UNAVAILABLE = 'The audio device is not available. It may be switched off or disconnected. Switch it on, or choose another device in Preferences, and press Play again.';
  ERR_AUDIO_ENDPOINTFAIL      = 'Failed to create audio endpoint.';
  ERR_AUDIO_BUFFUNALIGNED     = 'The buffer duration is not aligned with the period.';
  ERR_AUDIO_ACCESSDENIED      = 'Access Denied. Check device permissions.';
  ERR_AUDIO_FAIL              = 'Unspecified Error (E_FAIL). The device may be unstable.';
  ERR_AUDIO_MULTI_CHANNEL     = 'This file has too many channels to be played. Files with up to 8 channels are mixed to stereo.';

  // 7C. Decoder Specific Errors
  ERR_DECODE_NOTDSD           = 'Not a DSF File.';
  ERR_DECODE_DSDHEADER        = 'Invalid DSF Header: BlockSize or Channels is zero.';
  ERR_DECODE_FLACINIT         = 'FLAC Decoder could not be initialized.';
  ERR_DECODE_FLACFAIL         = 'FLAC Init Failed.';
  ERR_DECODE_NOTWAV           = 'Not a valid WAV file.';
  ERR_DECODE_WAVINVALID       = 'Could not find audio data in WAV file.';
  ERR_DECODE_NOTAIFF          = 'Not a valid AIFF file.';
  ERR_DECODE_AIFFINVALID      = 'Could not find audio data in AIFF file.';
  ERR_DECODE_M4A_INVALID      = 'Could not find audio data in M4A file.';
  ERR_DECODE_M4A_AAC          = 'This M4A file holds AAC audio, not Apple Lossless.';
  LBL_CUE_TRACK_READ_ONLY     = '%s  ·  track %d of its cue file  ·  tags come from the cue file and cannot be edited';
  LBL_CUE_TRACKS_READ_ONLY    = 'Tracks of a cue file are among them: nothing can be edited.';
  LBL_CUE_TRACK_SOURCE        = 'track %d of its cue file';
  ERR_CUE_TRACK_GONE          = 'The cue file of this track is no longer there, or no longer lists it. Rescan the library (Ctrl+F5).';
  ERR_DECODE_M4A_OTHER        = 'This M4A file does not hold Apple Lossless (ALAC) audio.';
  ERR_DECODE_AIFF_COMPRESSED  = 'This AIFF file is compressed. Only uncompressed AIFF files are played.';
  ERR_DECODE_APE_INVALID      = 'Could not find audio data in APE file.';
  ERR_DECODE_APE_OLD          = 'This APE file was made with a Monkey''s Audio before version 3.99. Only files of version 3.99 and later are played.';
  ERR_DECODE_APE_FORMAT       = 'This APE file is of a kind that is not played (32 bit, floating point or more than two channels).';
  ERR_DECODE_MP3_INVALID      = 'Could not find audio data in MP3 file.';
  ERR_DECODE_AAC_INVALID      = 'Could not find audio data in AAC file.';
  ERR_DECODE_AAC_HE           = 'This file holds HE-AAC audio (high efficiency AAC), which is not played. Only plain AAC (AAC-LC) is played.';
  ERR_DECODE_AAC_KIND         = 'This file holds a kind of AAC that is not played (Main, SSR or LTP). Only plain AAC (AAC-LC) is played.';
  ERR_DECODE_AAC_960          = 'This AAC file has frames of 960 samples, which are not played.';
  ERR_DECODE_AAC_CHANNELS     = 'This AAC file has more than two channels, which is not played.';
  ERR_DECODE_MP3_LAYER        = 'This file holds MPEG Layer I or II audio, which is not played. Only Layer III (MP3) is played.';

  // 7D. Editor & Validation Errors
  ERR_EDIT_EMPTYNAME          = 'The name cannot be empty.';
  ERR_EDIT_INVALIDCHARS       = 'The name contains invalid characters: \ / : * ? " < > |';
  ERR_EDIT_RENAMEFAIL         = 'Could not rename the playlist file. It may be locked or open in another program.';
  ERR_EDIT_VALIDNUMBER        = 'Numeric field requires valid numbers (e.g. 1990 OR 1995).';
  ERR_EDIT_VALIDDATE          = 'Date format error. Use: 14d, 2w, 1m, or 1y.';
  ERR_SHORTCUT_DELETE         = 'Could not delete the virtual folder. It may be locked by another program.';
  // 7F. File, Playlist, Decoder & Resampler Errors
  ERR_READING_FILE_PREFIX     = 'Error reading file: ';
  MSG_TAG_EDITOR_READ_FAILED  = 'The tags of this file could not be read. It will not be changed when the tags are saved.';
  FMT_LOG_TAGEDIT_SKIPPED     = 'Tag editor: %d file(s) could not be read and were not changed.';
  FMT_LOG_TAGEDIT_DAMAGED     = 'Tag editor: %d file(s) have a damaged tag and were not changed (Properties offers "Repair tag").';
  // the damaged tag of a file in Properties
  LBL_TAG_DAMAGED_ONE         = 'The tag of this file is damaged and can''t be saved.';
  FMT_TAG_DAMAGED_MANY        = '%d of the selected files have a damaged tag that can''t be saved.';
  LBL_TAG_REPAIR_PENDING      = 'The tag is repaired when Save is clicked.';
  FMT_TAG_REPAIR_PENDING_MANY = '%d tags are repaired when Save is clicked.';
  CAP_REPAIR_TAG              = 'Repair tag';
  HINT_REPAIR_TAG             = 'Show what can be recovered from the damaged tag, then repair it.';
  FMT_REPAIR_ONE              = '"%s" has a damaged tag.';
  FMT_REPAIR_MANY             = '%d files have a damaged tag.';
  FMT_REPAIR_FIELDS           = 'Fields that can be read: %d';
  FMT_REPAIR_RESCUED          = 'Of these, found behind the damage: %d';
  FMT_REPAIR_DISCARDED        = 'Unreadable bytes that are removed: %d';
  MSG_REPAIR_SIZES            = 'The sizes of the fields are written in a form that most programs can''t read. All fields can be read; nothing is lost.';
  FMT_REPAIR_SIZES_MANY       = 'Tags with field sizes in the wrong form (nothing is lost): %d';
  MSG_REPAIR_COPY             = 'The audio is not touched. A copy of each old tag is kept in the folder TagBackups of the data folder. The tags are written when Save is clicked.';
  MSG_REPAIR_QUESTION_ONE     = 'Do you want to repair this tag?';
  MSG_REPAIR_QUESTION_MANY    = 'Do you want to repair these tags?';
  CAP_UNDO_REPAIR             = 'Undo repair';
  HINT_UNDO_REPAIR            = 'Put back the tag as it was before it was repaired.';
  FMT_UNDO_REPAIR_INFO        = 'The tag of "%s" was repaired on %s.';
  MSG_UNDO_REPAIR_TEXT        = 'The old tag is put back exactly as it was, with its damage. Changes made to the tags since the repair are lost. The audio is not touched; the tag is written when Save is clicked.';
  MSG_UNDO_REPAIR_QUESTION    = 'Do you want to put the old tag back?';
  LBL_UNDO_REPAIR_PENDING     = 'The old tag is put back when Save is clicked.';
  ERR_DECODE_DSF_RATE         = 'Invalid or corrupted DSF sample rate.';
  ERR_DECODE_DSF_STEREO       = 'DSD-to-PCM requires a 2-channel stereo DSF file.';
  ERR_RESAMPLER_INIT               = 'Failed to initialize the resampler.';   // the built-in resampler (AuResample)
  ERR_INVALID_FILE_PATH       = 'Invalid file path.';
  FMT_ERR_OS_ERROR            = 'OS Error %d: %s';
  ERR_RENAME_FAILED           = 'RenameFile failed.';
  ERR_ATOMIC_SAVE_PARAMS      = 'Invalid parameters for atomic save.';
  ERR_ATOMIC_SAVE_UNKNOWN     = 'Unknown exception during atomic save.';
  FMT_ERR_ATTEMPTED_FORMAT    = ' (Attempted %d Hz / %d-bit)';
  ERR_LASTFM_NO_RESPONSE      = 'no response from ws.audioscrobbler.com';

  // ===========================================================================
  // 7E. LAST.FM SCRAPER STATUS & ERROR STRINGS (uLastFmScraper)
  // ===========================================================================
  ERR_LASTFM_MISSING_API_KEY = 'Wikipedia has no biography for this artist. Last.fm knows more artists; it needs the API key of a Last.fm Pro account, entered in Preferences > Network.';
  ERR_LASTFM_NETWORK_PREFIX  = 'Last.fm network error: ';
  ERR_LASTFM_API_PREFIX      = 'Last.fm: ';
  ERR_LASTFM_GENERIC         = 'Last.fm returned an error.';
  // Last.fm does not know the artist (or has no text) and Wikipedia has no article
  ERR_BIO_NOT_FOUND          = 'No biography found on Last.fm or Wikipedia.';
  // Last.fm error 10 (invalid key) / 26 (suspended key)
  ERR_LASTFM_KEY_REJECTED    = 'Artist information is not available: Last.fm did not accept the API key. Check it in Preferences > Network. Saved biographies and pictures still work.';
  LOG_LASTFM_KEY_REJECTED    = '[Artist Info] Last.fm did not accept the API key (invalid or blocked). Biographies of new artists cannot be fetched until the key is replaced.';
  // Last.fm error 33: the key's owner has no Pro subscription; Wikipedia had nothing either
  ERR_LASTFM_NEEDS_PRO       = 'No biography found on Wikipedia. Last.fm now needs a key with a Pro subscription.';
  LOG_CUE_CODE_PAGE          = '[Cue] "%s" read as %s.';
  LOG_LASTFM_NEEDS_PRO       = '[Artist Info] Last.fm answers this API key only with a Pro subscription (error 33). Biographies come from Wikipedia; Last.fm is asked again after a restart or with another key.';
  ERR_LASTFM_PARSE_PREFIX    = 'Error parsing biography data: ';
  ERR_LASTFM_RESOLVE_PREFIX  = 'Error resolving biography: ';

  // ===========================================================================
  // General open / save dialog filters
  // ===========================================================================
  DIALOG_FILTER_PLAYLISTS     = 'Playlists (*.m3u;*.m3u8)|*.m3u;*.m3u8';
  DIALOG_FILTER_AUDIO_FILES   = 'Audio Files (*.flac;*.wav;*.aiff;*.aif;*.aifc;*.m4a;*.ape;*.aac;*.mp3;*.ogg;*.oga;*.opus;*.wma;*.dsf;*.dff;*.cue)|*.flac;*.wav;*.aiff;*.aif;*.aifc;*.m4a;*.ape;*.aac;*.mp3;*.ogg;*.oga;*.opus;*.wma;*.dsf;*.dff;*.cue';

  // ===========================================================================
  // ARTIST INFO & COVER ART POPUP HINTS (AuArtistInfo / AuCoverViewer)
  // ===========================================================================

  // Artist Info Popup Hints
  HINT_ARTIST_WEB               = 'Search the web for this artist';
  HINT_ARTIST_IMAGE             = 'Add or replace the artist picture (Ctrl+O, drop a file, or paste with Ctrl+V)';
  HINT_ARTIST_CLEAR_IMAGE       = 'Remove the artist picture (Del)';
  HINT_ARTIST_EDIT_START        = 'Edit the biography (F2)';
  HINT_ARTIST_EDIT_DONE         = 'Finish editing (F2). Changes are saved automatically.';
  HINT_ARTIST_REFRESH           = 'Reload the biography and picture from online sources (F5). A chosen picture and an edited biography are kept.';
  HINT_ARTIST_IMG_EDIT          = 'Click or press Ctrl+O to replace the picture. An image file can also be dropped here or pasted with Ctrl+V.';
  HINT_ARTIST_MEMO_EDIT         = 'Type or paste the biography. Press F2 when done; changes are saved automatically.';

  // Cover Art Popup Hints
  HINT_COVER_PREV               = 'Previous image (Left, right-click or scroll up)';
  HINT_COVER_NEXT               = 'Next image (Right, click or scroll down)';
  // Playlist Manager Hints (AuPlaylistManager)
  HINT_PLM_LIST                 = 'All playlists. Auto-playlists (funnel icon) are listed below the divider; their tracks are chosen by rules.';
  HINT_PLM_NEW                  = 'Create a new standard playlist (Ctrl+N).';
  HINT_PLM_NEW_AUTO             = 'Create a new auto-playlist. Its tracks are chosen automatically by its rules.';
  HINT_PLM_EDIT                 = 'Edit the selected playlist (F2). For an auto-playlist this includes its rules.';
  HINT_PLM_REMOVE               = 'Remove the selected playlist(s) (Del).';
  HINT_PLM_IMPORT               = 'Import an M3U or M3U8 file as a standard playlist. If the name is taken, a number is added, e.g. "Name (2)".';
  HINT_PLM_EXPORT               = 'Export the selected playlist as an M3U8 file. An auto-playlist is exported with its current tracks, without its rules.';

  // ===========================================================================
  // ARTIST INFO POPUP DIALOGS & STATUS (AuArtistInfo)
  // ===========================================================================
  LBL_FETCHING_INFO             = 'Fetching information...';
  LBL_BIO_UNAVAILABLE           = 'Biography not available.';
  LBL_BIO_SOURCE_WIKIPEDIA      = 'Source: Wikipedia (CC BY-SA 4.0)';
  FMT_BIO_SOURCE_WIKIPEDIA_IN   = 'Source: Wikipedia in %s (CC BY-SA 4.0)';
  LBL_BIO_SOURCE_LASTFM         = 'Source: Last.fm';
  LBL_BIO_SOURCE_WIKIDATA       = 'Source: Wikidata (CC0)';
  HINT_BIO_SOURCE               = 'Open the page this text comes from in the browser.';
  FMT_PIC_CREDIT                = 'Picture: %s (%s)';
  FMT_PIC_CREDIT_ONE            = 'Picture: %s';
  LBL_PIC_CREDIT_WIKIMEDIA      = 'Wikimedia Commons';
  HINT_PIC_SOURCE               = 'Open the page of this picture in the browser.';
  FMT_ARTIST_LIB_STATS          = 'Library: %d albums, %d tracks';

  DLG_SELECT_ARTIST_PIC_TITLE   = 'Select artist picture';
  DLG_FILTER_ARTIST_PIC         = 'All Supported Images|*.jpg;*.jpeg;*.png;*.bmp|JPEG Images (*.jpg;*.jpeg)|*.jpg;*.jpeg|PNG Images (*.png)|*.png|Bitmap Images (*.bmp)|*.bmp';

  DLG_REMOVE_ARTIST_PIC_TITLE   = 'Remove artist picture';
  MSG_REMOVE_ARTIST_PIC_CONFIRM = 'Are you sure you want to remove the picture for %s?';

  DLG_REFRESH_ARTIST_TITLE      = 'Refresh Artist Info';
  MSG_REFRESH_ARTIST_CONFIRM    = 'Refreshing from online sources will overwrite the existing biography and picture for %s.' + LineEnding + LineEnding + 'Do you want to continue?';

  // ===========================================================================
  // TAG EDITOR & INSPECTOR STRINGS (AuPropertiesForm)
  // ===========================================================================
  CAP_TAG_EDITOR_PROPERTIES     = 'Properties';
  HINT_BTN_WEB_COVER            = 'Search the web for the album cover. Copy an image and press Ctrl+V here, or drop an image file.';
  DLG_SELECT_COVER_ART_TITLE    = 'Select new cover art';
  DLG_FILTER_COVER_ART          = 'All Supported Images|*.jpg;*.jpeg;*.png;*.bmp|JPEG Images (*.jpg;*.jpeg)|*.jpg;*.jpeg|PNG Images (*.png)|*.png|Bitmap Images (*.bmp)|*.bmp';

  // Cover Art Size Validation Strings
  TITLE_COVER_TOO_LARGE         = 'Cover art too large';
  ERR_COVER_TOO_LARGE           = 'The selected cover image exceeds the 15 MB maximum limit for embedded artwork.';
  FMT_ERR_COVER_FILE_TOO_LARGE  = '"%s" (%.1f MB) exceeds the 15 MB maximum size limit for embedded cover art.';
  FMT_ERR_COVER_TOO_MANY_PIXELS = '"%s" is %d x %d pixels. Pictures of more than 67 megapixels (8192 x 8192) are not opened.';
  FMT_COVER_TOO_MANY_PIXELS     = 'This picture is %d x %d pixels: too large to show (the limit is 67 megapixels, 8192 x 8192).';

  LBL_INSPECTOR_DEFAULT         = '  Inspector';
  LBL_INSPECTOR_FILE_PREFIX     = '  File: ';
  LBL_INSPECTOR_MULTI_SELECTION = 'Multiple selection:';
  LBL_NEVER                     = 'Never';

  INS_HDR_AUDIO_CHAR            = '--- AUDIO CHARACTERISTICS ---';
  INS_HDR_FILE_INFO             = '--- FILE INFORMATION ---';
  INS_HDR_USER_STATS            = '--- USER STATISTICS ---';
  INS_HDR_RAW_META              = '--- RAW METADATA ---';

  INS_LBL_FORMAT                = 'Format: ';
  INS_LBL_SAMPLE_RATE           = 'Sample rate: ';
  INS_LBL_BIT_DEPTH             = 'Bit depth: ';
  INS_LBL_DURATION              = 'Duration: ';
  INS_LBL_FILE_SIZE             = 'File size: ';
  INS_LBL_FOLDER_PATH           = 'Folder path: ';
  INS_LBL_FILE_NAME             = 'File name: ';
  INS_LBL_DATE_ADDED            = 'Date added: ';
  INS_LBL_PLAY_COUNT            = 'Play count: ';
  INS_LBL_LAST_PLAYED           = 'Last played: ';
  INS_LBL_RATING                = 'Rating: ';
  INS_LBL_TRACKS_SELECTED       = 'Tracks selected: ';
  INS_LBL_TOTAL_FILE_SIZE       = 'Total file size: ';
  { the Inspector's summary of several tracks }
  INS_HDR_SELECTION             = '--- SELECTION ---';
  INS_HDR_TAGS                  = '--- TAGS ---';
  INS_LBL_NOT_IN_LIBRARY        = 'Not in the library: ';
  INS_LBL_TOTAL_TIME            = 'Total time: ';
  INS_LBL_FOLDERS               = 'Folders: ';
  INS_LBL_ALBUM_ARTIST          = 'Album artist: ';
  INS_LBL_ALBUM                 = 'Album: ';
  INS_LBL_YEAR                  = 'Year: ';
  INS_LBL_GENRE                 = 'Genre: ';
  INS_LBL_REPLAYGAIN            = 'ReplayGain: ';
  INS_LBL_FAVOURITES            = 'Favourites: ';
  INS_VAL_EMPTY                 = '(empty)';
  INS_VAL_ALL_TRACKS            = 'All tracks';
  INS_VAL_NO_TRACK              = 'No track';
  INS_VAL_NOT_RATED             = 'No track rated';
  FMT_INS_COUNTED               = '%s (%d)';
  FMT_INS_MORE                  = ', and %d more';
  FMT_INS_MORE_LINE             = '  and %d more';
  FMT_INS_OF_TRACKS             = '%d of %d tracks';
  FMT_INS_PLAYS                 = '%d in all';
  FMT_INS_NEVER_PLAYED          = ', %d tracks never played';
  FMT_INS_RATED                 = '%d of %d tracks rated, average %.1f / 5';
  FMT_INS_DATE_RANGE            = '%s to %s';
  FMT_SIZE_GB                   = '%.2f GB';

  // ===========================================================================
  // VIRTUAL FOLDER / ALIAS EDITOR STRINGS (AuVirtualFolderForm)
  // ===========================================================================
  FMT_TITLE_CREATE_VIRTUAL_FOLDER    = 'Create Virtual Folder - %s';
  FMT_TITLE_EDIT_VIRTUAL_FOLDER      = 'Edit Virtual Folder - %s';
  FMT_ALIAS_LOCATION_HEADER          = 'External folders to merge into "%s" (or click Auto-find to scan library):';
  FMT_CONFIRM_DELETE_VIRTUAL_FOLDER  = 'Are you sure you want to remove the Virtual Folder "%s"?' + sLineBreak + sLineBreak +
                                       'Your actual music files will NOT be deleted or modified.';

  LBL_ALIAS_SEARCH_TERM              = 'Auto-find term:';
  LBL_ALIAS_SEARCH_IN                = 'Search in:';
  LBL_ALIAS_TAG_ARTIST               = 'Artist / performer';
  LBL_ALIAS_TAG_COMPOSER             = 'Composer';
  LBL_ALIAS_TAG_ALBUM_TITLE          = 'Album / title';
  LBL_ALIAS_TAG_COMMENT_GENRE        = 'Comment / genre';
  LBL_ALIAS_TAG_FOLDER               = 'Folder name';

  ERR_ALIAS_DB_UNAVAILABLE           = 'Library database reference is not available.';
  MSG_ALIAS_MIN_SEARCH_LEN           = 'Please enter at least 2 characters in the Auto-find Term box to search.';

  FMT_ALIAS_AUTOFIND_ADDED           = 'Auto-find added %d related folder(s) matching "%s" (highlighted above). Press Delete or click Remove to exclude any unwanted folders.';
  FMT_ALIAS_AUTOFIND_EXISTING        = 'All %d external folder(s) matching "%s" are already in the list.';
  FMT_ALIAS_AUTOFIND_NONE            = 'No external folders found matching "%s". Try another search term, or enable more tags above and click Auto-find again.';

  HINT_ALIAS_NAME                    = 'The name of this Virtual Folder in the library tree.';
  HINT_ALIAS_SEARCH_TERM             = 'The name or word Auto-find searches for, e.g. Bach. Leave empty to use the name of the Virtual Folder.';
  HINT_ALIAS_SEARCH_IN               = 'Choose which tags Auto-find searches.';
  HINT_ALIAS_TAG_ARTIST              = 'Search the Artist, Album artist and Performer tags.';
  HINT_ALIAS_TAG_COMPOSER             = 'Search the Composer tag.';
  HINT_ALIAS_TAG_ALBUM_TITLE          = 'Search the Album and Title tags.';
  HINT_ALIAS_TAG_COMMENT_GENRE       = 'Search the Comment and Genre tags.';
  HINT_ALIAS_TAG_FOLDER              = 'Search the folder names on disk.';
  HINT_ALIAS_LIST                    = 'The folders shown inside this Virtual Folder. Folders just found by Auto-find are highlighted, so they are easy to check.';
  HINT_ALIAS_ADD                     = 'Choose one or more folders to add. Folders can also be dragged here from Windows Explorer.';
  HINT_ALIAS_AUTOFIND                = 'Search the library for folders whose tracks match the Auto-find term in the selected tags.';
  HINT_ALIAS_REMOVE                  = 'Remove the selected folder(s) from the list (Del). The folders themselves are not changed.';
  HINT_ALIAS_SAVE                    = 'Save the Virtual Folder and update the library.';

  // ===========================================================================
  // REPLAYGAIN SCANNER STRINGS (AuReplayGainForm)
  // ===========================================================================
  TITLE_RG_SCANNER                   = 'ReplayGain scanner';
  TITLE_RG_SCAN_COMPLETE             = 'Scan complete';
  TITLE_RG_SCANNER_BUSY              = 'Scanner busy';
  TITLE_RG_SCANNER_CRASHED           = 'Scanner crashed';

  LBL_RG_COL_ALBUM_TRACK             = 'Album / track';
  LBL_RG_COL_TRACK_GAIN              = 'Track gain';
  LBL_RG_COL_TRACK_PEAK              = 'Track peak';
  LBL_RG_COL_ALBUM_GAIN              = 'Album gain';
  LBL_RG_COL_ALBUM_PEAK              = 'Album peak';
  LBL_RG_COL_STATUS                  = 'Status';
  LBL_RG_EMPTY_CELL                  = '---';

  STATUS_RG_INITIALIZING             = 'Initializing ...';
  STATUS_RG_ABORTING                 = 'Aborting engine...';
  STATUS_RG_HALTING                  = 'Halting scan after current track completes...';
  STATUS_RG_READY_TO_SAVE            = 'Ready to save';
  STATUS_RG_TRACK_ONLY               = 'Ready to save (track gain only: no album tag)';
  STATUS_RG_DRIVE_OFFLINE            = 'Drive offline';
  STATUS_RG_FILE_MISSING             = 'File missing';

  MSG_RG_INFO_TEXT                   = 'ReplayGain scans the audio files to ensure consistent playback volume ' +
                                       'across the entire library, preserving full dynamic range without clipping.' + sLineBreak + sLineBreak +
                                       'Note: This requires a deep, high-precision analysis of the audio data. ' +
                                       'Scanning large libraries or high-resolution DSD albums may take a long time to finish.';
  MSG_RG_LIBRARY_EMPTY               = 'No scanned audio tracks were found in the database.';
  MSG_RG_SELECTION_EMPTY             = 'No valid audio tracks were highlighted.';
  MSG_RG_SCANNER_BUSY                = 'A ReplayGain calculation is actively running.';
  MSG_RG_ALL_FILES_HAVE_INFO         = 'All audio files already carry ReplayGain info.';
  MSG_RG_SELECTED_HAVE_INFO          = 'All selected audio files already carry ReplayGain info.';

  ERR_RG_UNKNOWN_THREAD_FAULT        = 'An unknown thread fault occurred.';

  FMT_ERR_RG_THREAD_CRASH            = 'The background analysis thread encountered a fatal error:' + sLineBreak + sLineBreak + '%s';
  FMT_RG_ALL_HAVE_INFO               = 'All %d audio tracks (%d albums) already have ReplayGain info.' + sLineBreak + sLineBreak +
                                       'Do you want to re-calculate them anyway?';
  FMT_RG_FOUND_MISSING               = 'Analysed selection. Found %d albums missing ReplayGain info.' + sLineBreak + sLineBreak +
                                       'How would you like to proceed?';
  FMT_RG_BTN_SCAN_MISSING            = 'Scan Missing Only (%d)';
  FMT_RG_BTN_RECALC_ALL              = 'Recalculate All (%d)';
  FMT_RG_GRID_ALBUM_TRACK            = '[%s]  %s';
  FMT_RG_WARN_DRIVE_OFFLINE          = '⚠️ WARNING: %d file(s) are on a disconnected drive. Please reconnect it.';
  FMT_RG_WARN_FILES_MISSING          = '⚠️ WARNING: %d file(s) are missing. A Library Rescan is recommended.';
  FMT_RG_WARN_DECODE_FAILED          = '⚠️ WARNING: %d file(s) failed to decode or are unsupported.';
  FMT_RG_WARN_ALBUM_INCOMPLETE       = '⚠️ WARNING: %d file(s) not saved because their album could not be analysed completely.';
  FMT_RG_WARN_NO_ALBUM_TAG           = '⚠️ NOTE: %d file(s) have no album tag: they get a track gain only, no album gain.';

  // =========================================================================
  // 8. LOG MESSAGES (Prefix: LOG_ plain text, FMT_LOG_ SafeFormat templates)
  //    Severity ([INFO] / [WARNING] / [ERROR]) is added by AddLog / AddWarning,
  //    so a message never contains its own severity tag.
  // =========================================================================
  // For TMainForm.AppException
  FMT_LOG_UNHANDLED_EXCEPTION = '[Unhandled Exception] %s: %s';
  LOG_UNHANDLED_NO_OBJECT     = '[Unhandled Exception] (no exception object)';
  FMT_LOG_EXCEPTION_SENDER    = ' (Sender: %s)';
  FMT_LOG_EXCEPTION_PLACE     = ' at %s';
  FMT_LOG_FILE_BUSY           = '[File busy] Error playing file "%s" because of a background update.';
  FMT_LOG_FILE_NOT_FOUND      = '[Playback error] File "%s" could not be found or the drive is offline.';
  FMT_LOG_PLAY_FAILED         = '[Engine Error] Failed to play file: "%s". Reason: %s';
  LOG_REASON_UNKNOWN          = 'unknown.';
  FMT_LOG_DEVICE_SETTINGS_FAILED = '[Device Error] Could not apply settings. Reason: %s';
  FMT_LOG_OPENING_TRACK       = 'Opening track for playback: "%s"';
  FMT_LOG_PAUSED              = '[Paused] "%s"';
  FMT_LOG_RESUMED             = '[Resumed] "%s"';
  LOG_PREFIX_ENGINE_FATAL     = '[Engine Fatal Error] ';
  // Technical details of an unexpected audio engine exception
  FMT_LOG_ENGINE_ERROR_DETAIL = '[Engine Fatal Error] Details: %s';
  FMT_LOG_DB_LOAD_FAILED      = '[Library Manager] Failed to load library database: %s';
  FMT_LOG_DB_BACKUP           = '[Library Manager] Original database preserved as "%s".';
  FMT_LOG_DB_IN_USE           = '[Library Manager] The library database is in use by another program and was not read: %s';
  FMT_LOG_STATS_IN_USE        = '[UserStats] The user stats database is in use by another program and was not read: %s';
  FMT_LOG_PLAYLISTS_IN_USE    = '[Playlists] The playlists file is in use by another program and was not read: %s';
  LOG_DB_NOT_SAVED            = '[Library Manager] Database not saved: the previous database could not be loaded or backed up.';
  FMT_LOG_DB_SAVE_FAILED      = '[Library Manager] Failed to save database: %s';
  FMT_LOG_DB_JOURNAL_FAILED   = '[Library Manager] A change could not be written to the journal and is in memory only: %s';
  FMT_LOG_STATS_JOURNAL_FAILED = '[UserStats] A change could not be written to the journal and is in memory only: %s';
  FMT_LOG_PLAYLISTS_JOURNAL_FAILED = '[Playlists] A change could not be written to the journal and is in memory only: %s';
  FMT_LOG_SETTINGS_SAVE_FAILED = '[Settings] Failed to save the settings: %s';
  FMT_LOG_NOT_SAVED_AT_CLOSE  = '[Close] Could not be saved: %s';
  LOG_DB_REPAIR_STARTED       = '[Library Manager] Database repair started.';
  LOG_DB_SCAN_STARTED         = '[Library Manager] Database scan started.';
  FMT_LOG_REASON_DRIVE_MISSING = 'drive "%s" not found: disconnected, or its drive letter changed';
  LOG_REASON_FOLDER_MISSING   = 'folder not found on the drive: renamed, moved or deleted';
  FMT_LOG_LIB_ROOT_LOST       = '[Library Manager] Library folder "%s" became unavailable during the scan (%s). ' +
                                'It was skipped and its library entries were kept. Rescan when the folder is available again.';
  FMT_LOG_LIB_ROOT_OFFLINE    = '[Library Manager] Library folder "%s" is not available (%s). ' +
                                'It was skipped and its library entries were kept.';
  FMT_LOG_LIB_THUMBS_REMOVED  = '[Library Manager] Thumbnail cache: %d file(s) removed (thumbnails no album uses any more, leftover temporary files).';
  FMT_LOG_LIB_ASIDE_BACK      ='[Library Manager] A tag save was interrupted before it had ended: the file "%s" has its name again.';
  FMT_LOG_LIB_ASIDE_FAILED    = '[Library Manager] A tag save was interrupted before it had ended, and "%s" could not get its own name back. ' +
                                'The track is missing in the library until the file is renamed.';
  FMT_LOG_LIB_ASIDE_LEFT      = '[Library Manager] A tag save left the file "%s" behind. It is no track of the library and is never deleted by the program.';
  FMT_LOG_LIB_ASIDE_MORE      = '[Library Manager] %d more files left behind by tag saves are not listed.';
  LOG_LIB_SCAN_ABORTED        = '[Library Manager] The scan was aborted by an unexpected error. ' +
                                'The existing library was kept unchanged; please rescan.';
  FMT_LOG_META_COVER_TOO_LARGE = '[Metadata] Cover art for "%s" is larger than %d MB and was not written; the existing cover was kept.';
  FMT_LOG_META_COMMENT_CUT    = '[Metadata] The comment of "%s" was shortened to %d characters: an ID3 tag takes no longer one here.';
  FMT_LOG_META_NOT_UPDATED    = '[Metadata] "%s" was not updated: %s.';
  LOG_SKIP_FILE_MISSING       = 'the file no longer exists or the drive is offline';
  LOG_SKIP_FILE_IN_USE_OTHER  = 'the file is in use by another program';
  LOG_SKIP_FILE_UNREADABLE    = 'the file could not be read';
  LOG_SKIP_NOT_WRITABLE       = 'tags cannot be written to this file';
  FMT_ERR_LINK_UNREADABLE     = 'The virtual folder "%s" cannot be read right now, so it was not opened. Try again in a moment.';
  LOG_SKIP_CHANGED_SINCE_SCAN = 'the file was changed after it was measured';
  FMT_LOG_SKIP_FILE_IN_USE    = 'the file is in use by %s';
  LOG_SKIP_TAGS_NOT_PREPARED  = 'the new tag values could not be prepared';
  LOG_SKIP_FILE_NOT_SAVED     = 'the file could not be saved';
  FMT_LOG_META_LEADING_REMOVED = '[Metadata] "%s": the ID3 tag in front of the FLAC data was removed. It is saved as "%s".';
  SHUTDOWN_REASON_TAGS        = 'Tags are still being written to music files. Files not written yet keep their old tags.';
  LOG_SHUTDOWN_HELD_FOR_TAGS  = '[Metadata] Windows wants to shut down while tags are being written: asked to wait.';
  LOG_SKIP_NO_LEADING_BACKUP  = 'the ID3 tag in front of the FLAC data could not be copied, so the file was not saved';
  FMT_LOG_META_REPAIRED       = '[Metadata] "%s": the damaged tag was repaired (%d fields kept, %d of them found behind the damage, %d unreadable bytes removed). The old tag is saved as "%s".';
  LOG_SKIP_NO_TAG_BACKUP      = 'the copy of the old tag could not be written, so the tag was not repaired';
  FMT_LOG_META_RESTORED       = '[Metadata] "%s": the repair was undone; the old tag from "%s" was put back.';
  LOG_SKIP_NO_TAG_COPY        = 'the copy of the old tag could not be read, so nothing was put back';
  FMT_LOG_META_SAVE_ERROR     = '[Metadata] Error saving tags to "%s": %s';
  FMT_LOG_META_BATCH_STARTED  = '[Metadata] Background batch started. Processing %d files...';
  FMT_LOG_META_WORKER_FAULT   = '[Metadata] Unexpected worker fault: %s';
  FMT_LOG_META_BATCH_PARTIAL  = '[Metadata] Batch finished. %d of %d files updated, %d could not be updated (see the messages above).';
  FMT_LOG_META_BATCH_DONE     = '[Metadata] Batch finished successfully. %d files updated.';

  // Settings log (uSettingsLog). Names as in the Preferences window
  LOG_SET_AUDIO               = 'Audio settings:';
  LOG_SET_RESAMPLER           = 'Resampler settings:';
  LOG_SET_SYSTEM              = 'System settings:';
  FMT_LOG_SET_ITEM            = '%s: %s';
  LOG_PURGED_NOTICE           = '--- [Older log lines removed to save memory] ---';
  // Log window > Save to File...
  DIALOG_TITLE_SAVE_LOG       = 'Save log';
  DIALOG_FILTER_TEXT_FILES    = 'Text Files (*.txt)|*.txt';
  FMT_LOG_SAVE_FILE_NAME      = 'AulumicNSLog_%s.txt';   // %s = the date and time
  FMT_ERR_SAVE_LOG            = 'The log could not be saved to "%s".'#13#10#13#10'%s';
  ERR_LOG_EMPTY               = 'The log is empty.';
  FMT_LOG_PREF_CHANGED        = 'Preferences: %s changed from %s to %s';
  FMT_LOG_PREF_TURNED         = 'Preferences: %s turned %s';
  FMT_LOG_PREF_FOLDER_ADDED   = 'Preferences: Library folder added: "%s"';
  FMT_LOG_PREF_FOLDER_REMOVED = 'Preferences: Library folder removed: "%s"';
  LBL_SET_ON                  = 'ON';
  LBL_SET_OFF                 = 'OFF';
  LBL_SET_DEVICE              = 'Output device';
  // The output interface
  LBL_SET_OUTPUT_API          = 'Output interface';
  LBL_SET_API_WASAPI          = 'WASAPI exclusive';
  LBL_SET_API_ASIO            = 'ASIO';
  LBL_SET_PCM_BUFFER          = 'PCM buffer size';
  LBL_SET_START_SILENCE       = 'Silence at a new sample rate';
  LBL_SET_DSD_BUFFER          = 'DSD buffer size';
  LBL_SET_DOP                 = 'Play DSD natively (DoP)';
  LBL_SET_DSD_GAIN            = 'DSD gain';
  LBL_SET_DSD_LOWPASS         = 'DSD low-pass';
  LBL_SET_RESAMPLE            = 'Enable PCM resampling';
  LBL_SET_LOCK_VOLUME         = 'Lock volume to 100%';
  LBL_SET_REPLAYGAIN          = 'ReplayGain mode';
  LBL_SET_PREAMP              = 'Headroom';
  LBL_SET_SOFTCLIP            = 'Enable soft clipping limiter';
  LBL_SET_RS_QUALITY          = 'Resample quality';
  LBL_SET_RS_TARGET44         = 'Target rate for 44.1 kHz';
  LBL_SET_RS_TARGET48         = 'Target rate for 48 kHz';
  LBL_SET_RS_UPPHASE          = 'Upsampling phase';
  LBL_SET_RS_DOWNPHASE        = 'Downsampling phase';
  LBL_SET_RS_EXCLUDE          = 'Exclude';
  LBL_SET_RS_NO_DSD           = 'Exclude DSD from resampling';
  LBL_SET_RS_BANDWIDTH        = 'Bandwidth';
  LBL_SET_RS_ANTIALIAS        = 'Anti-Aliasing';
  LBL_SET_HIGHRES_TIMER       = 'Enable high-resolution kernel timer';
  LBL_SET_AFFINITY            = 'Optimize CPU core affinity';
  LBL_SET_MMCSS               = 'Enable MMCSS';
  LBL_SET_KEEP_AWAKE          = 'Keep music drives awake during playback';

  // Output format lines of the audio engine (AuLog)
  FMT_LOG_OUT_PCM             = 'Output to DAC: %s, %s (PCM%s)';
  FMT_LOG_OUT_DOP             = 'Output to DAC: native %s (%s MHz) via DoP';
  FMT_LOG_OUT_NATIVE_DSD      = 'Output to DAC: native %s (%s MHz) over ASIO';
  FMT_LOG_OUT_BITS            = '%d-bit';
  FMT_LOG_OUT_BITS_CONTAINER  = '%d-bit in a %d-bit container';
  FMT_LOG_OUT_RESAMPLED       = ', resampled from %s';
  LOG_OUT_FROM_DSD            = ', converted from DSD';

  // Drive keep-alive (logged once per change)
  FMT_LOG_KEEPALIVE_LOST      = '[Keep-Alive] Drive "%s" cannot be reached; Aulumic keeps trying.';
  FMT_LOG_KEEPALIVE_BACK      = '[Keep-Alive] Drive "%s" is reachable again.';
  FMT_LOG_KEEPALIVE_START_FAILED = '[Keep-Alive] Could not start: %s. Playback continues without it.';
  // Sample rate fallback dialog
  FMT_LOG_FALLBACK_REFUSED    = '[Playback] The DAC did not accept %s.';
  FMT_LOG_DEVICE_TAKES        = '[Playback] In exclusive mode the device takes: %s.';
  LOG_DEVICE_TAKES_NOTHING    = '[Playback] In exclusive mode the device takes no sample rate at all.';
  MSG_DEVICE_NO_EXCLUSIVE     = 'This device accepts no exclusive mode output, which Aulumic needs.' + LineEnding + LineEnding +
                                'Bluetooth speakers and some virtual devices do not accept it. ' +
                                'Check "Allow applications to take exclusive control of this device" ' +
                                'in the Windows sound settings, or choose another output device.';
  FMT_MSG_DEVICE_OTHER_RATES  = 'The DAC does not support %s. It only takes %s.' + LineEnding + LineEnding +
                                'Resampling stays within a rate family (44.1 kHz or 48 kHz and their ' +
                                'multiples), so this track cannot be played on this device.';
  FMT_LOG_LOW_RATE_RAISED     = '[Playback] The DAC does not take %s: files at this rate are played resampled to %s.';
  FMT_LOG_FALLBACK_RESAMPLE   = '[Playback] Sample rate fallback: resampling to %s.';
  LOG_FALLBACK_CANCELLED      = '[Playback] Sample rate fallback cancelled; the track was not played.';
  // Why the next track is not gapless
  FMT_LOG_GAPLESS_RATE        = '[Playback] Next track "%s" is %s (current %s): the stream is reopened, so this change is not gapless.';
  FMT_LOG_GAPLESS_DSD_RATE    = '[Playback] Next track "%s" has another DSD rate: the stream is reopened, so this change is not gapless.';
  FMT_LOG_GAPLESS_DSD_PCM     = '[Playback] Next track "%s" switches between DSD and PCM: the stream is reopened, so this change is not gapless.';
  // Phase timing in seconds as whole seconds + milliseconds (dot, like the durations)
  FMT_LOG_DB_LOADED_DETAIL    = 'Library Database Loaded (%d tracks; read %d.%.3ds, parse %d.%.3ds, dictionary %d.%.3ds)';
  // Counterpart of the load line (build = under the library lock,
  // write = temporary file, flush and replace; together the pause in the UI)
  FMT_LOG_DB_SAVED            = '[Library Manager] Library database saved (%d tracks, %d.%d MB)';
  FMT_LOG_DB_SAVED_DETAIL     = '[Library Manager] Library database saved (%d tracks, %d.%d MB; build %d.%.3ds, write %d.%.3ds)';
  FMT_LOG_RG_PARTIAL_DECODE   = '[ReplayGain scanner] "%s" decoded only %d of %d frames; skipped.';
  FMT_LOG_RG_DAMAGED          = '[ReplayGain scanner] "%s" has %d damaged part(s) that would be measured as silence; skipped.';
  FMT_LOG_RG_ALBUM_INCOMPLETE = '[ReplayGain scanner] Album "%s": only %d of %d tracks could be analysed; album not saved.';
  FMT_LOG_RG_FILE_ERROR       = '[ReplayGain scanner] Error on file "%s": %s';
  FMT_LOG_RG_NO_ALBUM_TAG     = '[ReplayGain scanner] %d track(s) without an album tag in "%s": track gain only, no album gain (first: "%s").';
  LOG_RG_ERROR_UNKNOWN        = 'Error unknown';
  FMT_LOG_RG_STARTED          = '[ReplayGain scanner] Scan started: %d album(s) to scan.';
  FMT_LOG_RG_STARTED_AGAIN    = '[ReplayGain scanner] Scan started: %d album(s) to scan; values that exist are measured again.';
  LOG_RG_ABORTED              = '[ReplayGain scanner] Scan aborted by the user.';
  FMT_LOG_RG_FINISHED         = '[ReplayGain scanner] Scan finished: %d track(s) measured, %d file(s) missing or changed.';
  FMT_LOG_STATS_LOAD_FAILED   = '[UserStats] Failed to load user stats database: %s';
  // Automatic headroom (ALHeadroom)
  FMT_LOG_HEADROOM_LOAD_FAILED = '[Headroom] The learned peaks could not be read (%s). They will be learned again.';
  FMT_LOG_HEADROOM_SAVE_FAILED = '[Headroom] The learned peaks could not be saved: %s';
  FMT_LOG_STATS_BACKUP        = '[UserStats] Original stats file preserved as "%s".';
  FMT_LOG_STATS_SAVE_FAILED   = '[UserStats] Failed to save user stats database: %s';
  FMT_LOG_PLAYLISTS_LOAD_FAILED = '[Playlists] Failed to load the playlists: %s';
  FMT_LOG_PLAYLISTS_BACKUP    = '[Playlists] Original playlists file preserved as "%s".';
  FMT_LOG_PLAYLISTS_SAVE_FAILED = '[Playlists] Failed to save the playlists: %s';
  FMT_LOG_FILE_USERS_MANY     = '%d programs';
  LOG_FILE_USER_SELF          = 'Aulumic itself';
  LOG_FILE_USER_UNKNOWN       = 'unknown program';
  FMT_LOG_FILE_USER_PID       = '%s (PID %d)';
  // =========================================================================
  // 11. CONFIGURATION ARRAYS (Dropdowns, Queries, and Engine Mapping)
  // =========================================================================

  // Busy messages per TAppEngineState (the array itself is in uEngineStateManager,
  // so this unit does not need uEngineStateManager: no circular unit reference)
  BUSY_MSG_LIBRARY            = 'The library scanner is currently running.';
  BUSY_MSG_REPLAYGAIN         = 'The ReplayGain scanner is currently running.';
  BUSY_MSG_TAG_EDITOR         = 'The Properties Editor is currently saving metadata to files.';
  BUSY_MSG_BACKGROUND_IO      = 'Metadata is currently being saved to files.';

  { in front of a format's preview while a playlist has no format of its own }
  LBL_FORMAT_AS_PREFS = 'As in Preferences: ';

  PREBAKED_QUERIES: array[0..7] of TFormatDef = (
    (DisplayName: '--- Select a template ---'; DataStr: ''),
    (DisplayName: 'Recently added (14 days)'; DataStr: '%added% IN LAST 14d'),
    (DisplayName: 'Recently added (30 days)'; DataStr: '%added% IN LAST 30d'),
    (DisplayName: 'Top rated (4 & 5 stars)'; DataStr: '%rating% >= 4'),
    (DisplayName: 'Favourites (hearted)'; DataStr: '%favorite% = 1'),
    (DisplayName: 'Last played (30 days)'; DataStr: '%lastplayed% IN LAST 30d'),
    (DisplayName: 'Heavy Rotation (> 20 Plays)'; DataStr: '%playcount% >= 20'),
    (DisplayName: 'High-Res Audiophile'; DataStr: '%bitdepth% >= 24; %samplerate% >= 88200')
  );

  DBLCLICK_OPTIONS: array[0..1] of TFormatDef = (
    (DisplayName: 'Play immediately'; DataStr: '0'),
    (DisplayName: 'Expand / collapse node'; DataStr: '1')
  );

  RESAMPLE_QUAL_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: 'Ultra high (32-bit precision)'; DataStr: '0'),
    (DisplayName: 'Very high (28-bit precision)'; DataStr: '1'),
    (DisplayName: 'High (24-bit precision)'; DataStr: '2'),
    (DisplayName: 'Medium (20-bit precision)'; DataStr: '3'),
    (DisplayName: 'Standard (16-bit precision)'; DataStr: '4')
  );

  BYPASS_THRESH_OPTIONS: array[0..8] of TFormatDef = (
    (DisplayName: 'None (resample all)'; DataStr: '0'),
    (DisplayName: 'Rates >= 88200'; DataStr: '88200'),
    (DisplayName: 'Rates >= 96000'; DataStr: '96000'),
    (DisplayName: 'Rates >= 176400'; DataStr: '176400'),
    (DisplayName: 'Rates >= 192000'; DataStr: '192000'),
    (DisplayName: 'Rates >= 352800'; DataStr: '352800'),
    (DisplayName: 'Rates >= 384000'; DataStr: '384000'),
    (DisplayName: 'Rates >= 705600'; DataStr: '705600'),
    (DisplayName: 'Rates >= 768000'; DataStr: '768000')
  );

  REPLAYGAIN_OPTIONS: array[0..2] of TFormatDef = (
    (DisplayName: 'Disabled'; DataStr: '0'),
    (DisplayName: 'Track level'; DataStr: '1'),
    (DisplayName: 'Album level'; DataStr: '2')
  );

  DSD_GAIN_OPTIONS: array[0..1] of TFormatDef = (
    (DisplayName: '+0.0 dB (purist - preserve headroom)'; DataStr: '0'),
    (DisplayName: '+6.0 dB (standard - match PCM volume)'; DataStr: '6')
  );

  { the sizes of the library's album tiles (TAuTileGrid.TileSize) }
  TILE_SIZE_OPTIONS: array[0..3] of TFormatDef = (
    (DisplayName: 'List'; DataStr: '0'),
    (DisplayName: 'Small'; DataStr: '1'),
    (DisplayName: 'Medium'; DataStr: '2'),
    (DisplayName: 'Large'; DataStr: '3')
  );

  GROUPING_MODE_OPTIONS: array[0..2] of TFormatDef = (
    (DisplayName: 'By album'; DataStr: '0'),
    (DisplayName: 'By folder'; DataStr: '1'),
    (DisplayName: 'Flat list (no grouping)'; DataStr: '2')
  );

  PHASE_OPTIONS: array[0..2] of TFormatDef = (
    (DisplayName: 'Linear phase'; DataStr: '0'),
    (DisplayName: 'Intermediate phase'; DataStr: '1'),
    (DisplayName: 'Minimum phase'; DataStr: '2')
  );

  { the meter of the banner and the full screen view (ShowPeakmeter, MeterSpectrum) }
  { the Spectrum entry while the window is too narrow for it (the peak meter shows) }
  LBL_SPECTRUM_SQUEEZED = 'Spectrum (window too narrow)';
  METER_OPTIONS: array[0..2] of TFormatDef = (
    (DisplayName: 'Off'; DataStr: '0'),
    (DisplayName: 'Peak meter'; DataStr: '1'),
    (DisplayName: 'Spectrum'; DataStr: '2')
  );

  // The language of an artist's text when there is no English article. The
  // values are stored: 'auto' is the language of Windows, 'none' English
  // alone, else the language's code as Wikipedia has it.
  ARTIST_LANG_AUTO = 'auto';
  ARTIST_LANG_NONE = 'none';
  ARTIST_LANG_OPTIONS: array[0..21] of TFormatDef = (
    (DisplayName: 'Automatic (from Windows)'; DataStr: 'auto'),
    (DisplayName: 'None (English only)'; DataStr: 'none'),
    (DisplayName: 'Chinese'; DataStr: 'zh'),
    (DisplayName: 'Czech'; DataStr: 'cs'),
    (DisplayName: 'Danish'; DataStr: 'da'),
    (DisplayName: 'Dutch'; DataStr: 'nl'),
    (DisplayName: 'Finnish'; DataStr: 'fi'),
    (DisplayName: 'French'; DataStr: 'fr'),
    (DisplayName: 'German'; DataStr: 'de'),
    (DisplayName: 'Greek'; DataStr: 'el'),
    (DisplayName: 'Hungarian'; DataStr: 'hu'),
    (DisplayName: 'Italian'; DataStr: 'it'),
    (DisplayName: 'Japanese'; DataStr: 'ja'),
    (DisplayName: 'Korean'; DataStr: 'ko'),
    (DisplayName: 'Norwegian'; DataStr: 'no'),
    (DisplayName: 'Polish'; DataStr: 'pl'),
    (DisplayName: 'Portuguese'; DataStr: 'pt'),
    (DisplayName: 'Russian'; DataStr: 'ru'),
    (DisplayName: 'Spanish'; DataStr: 'es'),
    (DisplayName: 'Swedish'; DataStr: 'sv'),
    (DisplayName: 'Turkish'; DataStr: 'tr'),
    (DisplayName: 'Ukrainian'; DataStr: 'uk')
  );

  BANDWIDTH_OPTIONS: array[0..2] of TFormatDef = (
    (DisplayName: 'Slow roll-off, 91.3% (default)'; DataStr: '0'),
    (DisplayName: 'Medium roll-off, 95%'; DataStr: '1'),
    (DisplayName: 'Fast roll-off, 99%'; DataStr: '2')
  );

  ANTI_ALIAS_OPTIONS: array[0..2] of TFormatDef = (
    (DisplayName: 'Maximum (steep filter / no aliasing)'; DataStr: '0'),
    (DisplayName: 'High (moderate filter / balanced)'; DataStr: '1'),
    (DisplayName: 'Standard (gentle filter / best timing)'; DataStr: '2')
  );

  { a target of 2822400 and its multiples is a DSD rate: the music is
    converted to DSD (uAudioUtils.IsDsdTargetRate), in both families }
  TARGET_RATE_44_OPTIONS: array[0..8] of TFormatDef = (
    (DisplayName: '44100'; DataStr: '44100'),
    (DisplayName: '88200'; DataStr: '88200'),
    (DisplayName: '176400'; DataStr: '176400'),
    (DisplayName: '352800'; DataStr: '352800'),
    (DisplayName: '705600'; DataStr: '705600'),
    (DisplayName: 'DSD64'; DataStr: '2822400'),
    (DisplayName: 'DSD128'; DataStr: '5644800'),
    (DisplayName: 'DSD256'; DataStr: '11289600'),
    (DisplayName: 'DSD512'; DataStr: '22579200')
  );

  TARGET_RATE_48_OPTIONS: array[0..8] of TFormatDef = (
    (DisplayName: '48000'   ; DataStr: '48000'),
    (DisplayName: '96000'   ; DataStr: '96000'),
    (DisplayName: '192000'  ; DataStr: '192000'),
    (DisplayName: '384000'  ; DataStr: '384000'),
    (DisplayName: '768000'  ; DataStr: '768000'),
    (DisplayName: 'DSD64'; DataStr: '2822400'),
    (DisplayName: 'DSD128'; DataStr: '5644800'),
    (DisplayName: 'DSD256'; DataStr: '11289600'),
    (DisplayName: 'DSD512'; DataStr: '22579200')
  );

  { silence before the music when the device is opened at another rate }
  START_SILENCE_OPTIONS: array[0..3] of TFormatDef = (
    (DisplayName: 'Off'     ; DataStr: '0'),
    (DisplayName: '0.25 s'  ; DataStr: '250'),
    (DisplayName: '0.5 s'   ; DataStr: '500'),
    (DisplayName: '1 s'     ; DataStr: '1000')
  );

  BUFFER_SIZE_OPTIONS: array[0..7] of TFormatDef = (
    (DisplayName: '50 ms'   ; DataStr: '50'),
    (DisplayName: '100 ms'  ; DataStr: '100'),
    (DisplayName: '200 ms'  ; DataStr: '200'),
    (DisplayName: '250 ms'  ; DataStr: '250'),
    (DisplayName: '300 ms'  ; DataStr: '300'),
    (DisplayName: '350 ms'  ; DataStr: '350'),
    (DisplayName: '500 ms'  ; DataStr: '500'),
    (DisplayName: '1000 ms' ; DataStr: '1000')
  );

  PREAMP_DB_OPTIONS: array[0..6] of TFormatDef = (
    (DisplayName: '0.0 dB'; DataStr: '0'),
    (DisplayName: '-1.0 dB'; DataStr: '-1'),
    (DisplayName: '-2.0 dB'; DataStr: '-2'),
    (DisplayName: '-3.0 dB'; DataStr: '-3'),
    (DisplayName: '-4.0 dB'; DataStr: '-4'),
    (DisplayName: '-5.0 dB'; DataStr: '-5'),
    (DisplayName: '-6.0 dB'; DataStr: '-6')
  );

  // The one Headroom setting of Preferences >
  // Volume: Automatic (TManagerConfig.AutoHeadroom, PreampDB 0) or a fixed
  // preamp (AutoHeadroom off). The fixed values are PREAMP_DB_OPTIONS'.
  HEADROOM_AUTO = 'auto';
  HEADROOM_OPTIONS: array[0..7] of TFormatDef = (
    (DisplayName: 'Automatic'; DataStr: HEADROOM_AUTO),
    (DisplayName: '0.0 dB'; DataStr: '0'),
    (DisplayName: '-1.0 dB'; DataStr: '-1'),
    (DisplayName: '-2.0 dB'; DataStr: '-2'),
    (DisplayName: '-3.0 dB'; DataStr: '-3'),
    (DisplayName: '-4.0 dB'; DataStr: '-4'),
    (DisplayName: '-5.0 dB'; DataStr: '-5'),
    (DisplayName: '-6.0 dB'; DataStr: '-6')
  );

  // ReplayGain scan, tracks of an album measured at the same time
  // the code page of cue files that are not Unicode (0 = found out per file)
  CUE_CODE_PAGE_OPTIONS: array[0..7] of TFormatDef = (
    (DisplayName: 'Automatic'; DataStr: '0'),
    (DisplayName: 'Western (Windows-1252)'; DataStr: '1252'),
    (DisplayName: 'Central European (Windows-1250)'; DataStr: '1250'),
    (DisplayName: 'Cyrillic (Windows-1251)'; DataStr: '1251'),
    (DisplayName: 'Japanese (Shift-JIS)'; DataStr: '932'),
    (DisplayName: 'Chinese, simplified (GBK)'; DataStr: '936'),
    (DisplayName: 'Chinese, traditional (Big5)'; DataStr: '950'),
    (DisplayName: 'Korean'; DataStr: '949')
  );

  RG_THREADS_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: '1 track (coolest)'; DataStr: '1'),
    (DisplayName: '2 tracks'; DataStr: '2'),
    (DisplayName: '3 tracks'; DataStr: '3'),
    (DisplayName: '4 tracks'; DataStr: '4'),
    (DisplayName: '8 tracks (fastest)'; DataStr: '8')
  );

  TONE_BASS_HZ_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: '80 Hz'; DataStr: '80'),
    (DisplayName: '120 Hz'; DataStr: '120'),
    (DisplayName: '150 Hz'; DataStr: '150'),
    (DisplayName: '200 Hz'; DataStr: '200'),
    (DisplayName: '250 Hz'; DataStr: '250')
  );

  // Five bands. The three middle bands share out
  // the range 220 Hz .. 3 kHz, so they never cross.
  TONE_LOWMID_HZ_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: '220 Hz'; DataStr: '220'),
    (DisplayName: '300 Hz'; DataStr: '300'),
    (DisplayName: '400 Hz'; DataStr: '400'),
    (DisplayName: '500 Hz'; DataStr: '500'),
    (DisplayName: '700 Hz'; DataStr: '700')
  );

  TONE_MID_HZ_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: '800 Hz'; DataStr: '800'),
    (DisplayName: '1000 Hz'; DataStr: '1000'),
    (DisplayName: '1500 Hz'; DataStr: '1500'),
    (DisplayName: '2000 Hz'; DataStr: '2000'),
    (DisplayName: '2500 Hz'; DataStr: '2500')
  );

  TONE_HIGHMID_HZ_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: '3000 Hz'; DataStr: '3000'),
    (DisplayName: '4000 Hz'; DataStr: '4000'),
    (DisplayName: '5000 Hz'; DataStr: '5000'),
    (DisplayName: '6000 Hz'; DataStr: '6000'),
    (DisplayName: '8000 Hz'; DataStr: '8000')
  );

  TONE_TREBLE_HZ_OPTIONS: array[0..4] of TFormatDef = (
    (DisplayName: '4000 Hz'; DataStr: '4000'),
    (DisplayName: '6000 Hz'; DataStr: '6000'),
    (DisplayName: '8000 Hz'; DataStr: '8000'),
    (DisplayName: '10000 Hz'; DataStr: '10000'),
    (DisplayName: '12000 Hz'; DataStr: '12000')
  );

implementation

function OptionOfComboRow(const AArray: array of TFormatDef; ARow: Integer): Integer;
var
  I, Row: Integer;
begin
  Result := -1;
  if ARow < 0 then
    Exit;
  Row := 0;
  for I := Low(AArray) to High(AArray) do
    if AArray[I].DataStr <> '' then
    begin
      if Row = ARow then
        Exit(I);
      Inc(Row);
    end;
end;

function ComboRowOfOption(const AArray: array of TFormatDef; AOptionIndex: Integer): Integer;
var
  I: Integer;
begin
  Result := -1;
  if (AOptionIndex < Low(AArray)) or (AOptionIndex > High(AArray)) or
     (AArray[AOptionIndex].DataStr = '') then
    Exit;
  Result := 0;
  for I := Low(AArray) to AOptionIndex - 1 do
    if AArray[I].DataStr <> '' then
      Inc(Result);
end;

function FormatOptionByData(const AArray: array of TFormatDef; const AValue: string): Integer;
var
  I: Integer;
begin
  Result := -1;
  if AValue = '' then
    Exit;
  for I := Low(AArray) to High(AArray) do
    if (AArray[I].DataStr <> '') and SameText(AArray[I].DataStr, AValue) then
      Exit(I);
end;

function GetWasapiErrorString(hr: HRESULT): string;
begin
  case DWORD(hr) of
    $8889000A,
    $80040000: Result := ERR_AUDIO_INUSE;
    $8889000E: Result := ERR_AUDIO_EXCLDISABLED;
    $88890008,
    $80070057: Result := ERR_AUDIO_RATE;
    $88890004: Result := ERR_AUDIO_DISABLED;
    $88890026: Result := ERR_AUDIO_RESOURCES_INVALID;
    $8889000F: Result := ERR_AUDIO_ENDPOINTFAIL;
    $88890001: Result := ERR_AUDIO_BUFFUNALIGNED;
    $80070005: Result := ERR_AUDIO_ACCESSDENIED;
    $80004005: Result := ERR_AUDIO_FAIL;
    else
      Result := Format('WASAPI Initialization Failed. Unknown Error Code: 0x%x', [DWORD(hr)]);
  end;
end;

end.
