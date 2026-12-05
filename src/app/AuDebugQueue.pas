unit AuDebugQueue;

{ ==============================================================================
  AulumicNS - AuDebugQueue
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Debug Play Queue window (Main menu > Tools > Show Debug Play Queue,
  Ctrl+D): the play queue of the playback manager in play order (shuffled
  when shuffle is on). A row shows its place, the track as the library knows
  it and the playlist it came from; a triangle marks the playing track, the
  "next" sign the track that follows by itself. The line above the list says
  what the player does. Stays on top, not modal; Esc or Ctrl+D closes it.
  Refreshes every 500 ms, the list only when something changed. A row's
  texts are made when it is drawn, so a long queue costs nothing.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Math, Controls, Forms, ExtCtrls, LCLType,
  AuGfx, AuTheme, AuIcons, AuControls, AuLists, AuForms, AuAudioTypes,
  uLibraryTypes, uPlaybackManager;

type
  { what the library knows about a file (False: nothing) }
  TQueueLookup = function(const APath: string; out ATrack: TTrackInfo): Boolean of object;

function ShowDebugQueue(AOwner: TComponent; AManager: TPlaybackManager; ALookup: TQueueLookup): TAuForm;
{ closes the window (before the playback manager is freed) }
procedure CloseDebugQueue;
function DebugQueueVisible: Boolean;
{ the window, not shown, over a queue of its own made from APaths with the
  third track playing (for pictures of it) }
function CreateDebugQueueDemo(AOwner: TComponent; APaths: TStrings; const ASource: string;
  ALookup: TQueueLookup): TAuForm;

{ the track of a queue entry as a row shows it: "Artist - Title" from the
  library, else the file's name (a track of a cue sheet: with its number) }
function QueueTrackText(const AFilePath: string; ALookup: TQueueLookup): string;
{ the line above the list }
function QueueStateText(AManager: TPlaybackManager): string;

implementation

uses
  uAppConsts;

const
  COL_MARK = 0;
  COL_PLACE = 1;
  COL_TRACK = 2;
  COL_FROM = 3;
  STATE_SEP = '  ·  ';

function QueueTrackText(const AFilePath: string; ALookup: TQueueLookup): string;
var
  T: TTrackInfo;
begin
  T := Default(TTrackInfo);
  if Assigned(ALookup) and ALookup(AFilePath, T) and (T.Title <> '') then
  begin
    if T.Artist <> '' then Result := T.Artist + ' - ' + T.Title
    else Result := T.Title;
    Exit;
  end;
  if IsCuePath(AFilePath) then
    Result := Format('%s (track %d)', [ExtractFileName(CueRealFile(AFilePath)), CueTrackNumber(AFilePath)])
  else
    Result := ExtractFileName(AFilePath);
end;

function QueueStateText(AManager: TPlaybackManager): string;
const
  SHUFFLE_NAMES: array[TShuffleMode] of string = ('off', 'tracks', 'albums');
  REPEAT_NAMES: array[TRepeatMode] of string = ('off', 'all', 'one track');
var
  N: Integer;
begin
  N := AManager.QueueCount;
  case AManager.State of
    psPlaying: Result := 'Playing';
    psPaused: Result := 'Paused';
    psMaintenance: Result := 'Saving tags';
  else
    Result := 'Stopped';
  end;
  if (AManager.State <> psStopped) and (AManager.CurrentIndex >= 0) then
    Result := Result + STATE_SEP + Format('%d of %d', [AManager.CurrentIndex + 1, N])
  else if N = 1 then
    Result := Result + STATE_SEP + '1 track'
  else
    Result := Result + STATE_SEP + Format('%d tracks', [N]);
  Result := Result + STATE_SEP + 'Shuffle: ' + SHUFFLE_NAMES[AManager.ShuffleMode] +
    STATE_SEP + 'Repeat: ' + REPEAT_NAMES[AManager.RepeatMode];
  if AManager.StopAfterCurrent then
    Result := Result + STATE_SEP + 'Stops after this track';
end;

type
  { TDebugQueueForm }

  TDebugQueueForm = class(TAuForm)
  private
    FState: TAuLabel;
    FList: TAuListView;
    FTimer: TTimer;
    FManager: TPlaybackManager;
    FOwnManager: TPlaybackManager;     // the queue of CreateDebugQueueDemo
    FLookup: TQueueLookup;
    FLastRevision, FLastIndex, FLastNext: Integer;
    procedure TimerTick(Sender: TObject);
    procedure GetCell(Sender: TObject; Row, Col: Integer; var AText: string);
    procedure DrawCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single;
      var Handled: Boolean);
    procedure RowStyle(Sender: TObject; Row: Integer; var ABold: Boolean; var AColor: TARGB);
    procedure ScrollToCurrent;
  protected
    procedure Resize; override;
    procedure KeyDown(var Key: Word; Shift: TShiftState); override;
    procedure DoClose(var CloseAction: TCloseAction); override;
  public
    constructor CreateQueue(AOwner: TComponent; AManager: TPlaybackManager; ALookup: TQueueLookup);
    destructor Destroy; override;
  end;

var
  GQueueForm: TDebugQueueForm = nil;

function ShowDebugQueue(AOwner: TComponent; AManager: TPlaybackManager; ALookup: TQueueLookup): TAuForm;
begin
  Result := nil;
  if AManager = nil then Exit;
  if GQueueForm = nil then GQueueForm := TDebugQueueForm.CreateQueue(AOwner, AManager, ALookup);
  GQueueForm.Show;
  GQueueForm.BringToFront;
  Result := GQueueForm;
end;

procedure CloseDebugQueue;
begin
  FreeAndNil(GQueueForm);
end;

function DebugQueueVisible: Boolean;
begin
  Result := (GQueueForm <> nil) and GQueueForm.Visible;
end;

function CreateDebugQueueDemo(AOwner: TComponent; APaths: TStrings; const ASource: string;
  ALookup: TQueueLookup): TAuForm;
var
  M: TPlaybackManager;
  F: TDebugQueueForm;
  I: Integer;
begin
  M := TPlaybackManager.Create;
  for I := 0 to APaths.Count - 1 do
    M.AddToQueue(APaths[I], '', I + 1, ASource);
  M.AssumePaused(2);
  F := TDebugQueueForm.CreateQueue(AOwner, M, ALookup);
  F.FOwnManager := M;
  Result := F;
end;

{ ---- TDebugQueueForm ---- }

constructor TDebugQueueForm.CreateQueue(AOwner: TComponent; AManager: TPlaybackManager; ALookup: TQueueLookup);
begin
  CreateAu(AOwner, 'Debug Play Queue', FORM_DEBUG_WIDTH, FORM_DEBUG_HEIGHT);
  HelpKeyword := 'Log files & troubleshooting';
  BorderStyle := bsSizeable;
  BorderIcons := [biSystemMenu];      // the LCL gives a sizeable window all buttons
  FormStyle := fsStayOnTop;
  Constraints.MinWidth := S(320);
  Constraints.MinHeight := S(200);
  FitToWorkArea;          // a small screen at a large scaling
  FManager := AManager;
  FLookup := ALookup;
  FLastRevision := -1;
  FLastIndex := -2;
  FLastNext := -2;
  FState := AddLabel(Body, '', 0, 0, 100);
  FState.Align := alTop;
  FState.Height := S(22);
  FState.BorderSpacing.Left := S(14);
  FState.BorderSpacing.Right := S(14);
  FState.BorderSpacing.Top := S(8);
  FList := TAuListView.Create(Self);
  FList.Parent := Body;
  FList.Align := alClient;
  FList.BorderSpacing.Around := S(10);
  FList.BorderSpacing.Top := S(4);
  FList.MultiSelect := False;
  FList.RowMenu := False;
  FList.AutoFit := True;
  FList.RowHeight := S(26);
  FList.AddColumn('', 26);
  FList.AddColumn('#', 52, 2);
  FList.AddColumn('Track', 200, 0, True);
  FList.AddColumn('From', 130);
  FList.TypeColumn := COL_TRACK;
  FList.EmptyText := 'The play queue is empty.';
  FList.OnGetCell := @GetCell;
  FList.OnDrawCell := @DrawCell;
  FList.OnRowStyle := @RowStyle;
  ActiveControl := FList;
  FTimer := TAuTimer.Create(Self);
  FTimer.Interval := DEBUG_QUEUE_INTERVAL_MS;
  FTimer.OnTimer := @TimerTick;
  TimerTick(nil);
  FTimer.Enabled := True;
end;

destructor TDebugQueueForm.Destroy;
begin
  if FTimer <> nil then
  begin
    FTimer.Enabled := False;
    FTimer.OnTimer := nil;
  end;
  if GQueueForm = Self then GQueueForm := nil;
  FManager := nil;
  FreeAndNil(FOwnManager);
  inherited Destroy;
end;

procedure TDebugQueueForm.DoClose(var CloseAction: TCloseAction);
begin
  inherited DoClose(CloseAction);
  FTimer.Enabled := False;
  CloseAction := caFree;
end;

procedure TDebugQueueForm.KeyDown(var Key: Word; Shift: TShiftState);
begin
  if (Key = Ord('D')) and (Shift = [ssCtrl]) then
  begin
    Key := 0;
    Close;
    Exit;
  end;
  inherited KeyDown(Key, Shift);
end;

procedure TDebugQueueForm.Resize;
begin
  inherited Resize;
  if FList <> nil then ScrollToCurrent;
end;

procedure TDebugQueueForm.GetCell(Sender: TObject; Row, Col: Integer; var AText: string);
var
  It: PQueueItem;
begin
  It := FManager.QueueItemAt(Row);
  if It = nil then Exit;
  case Col of
    COL_PLACE: AText := IntToStr(Row + 1);
    COL_TRACK: AText := QueueTrackText(It^.FilePath, FLookup);
    COL_FROM: AText := It^.SourceID;
  end;
end;

{ the mark column: a triangle for the playing track, the "next" sign for the
  one that follows by itself }
procedure TDebugQueueForm.DrawCell(Sender: TObject; G: TGfx; Row, Col: Integer; X, Y, W, H: Single;
  var Handled: Boolean);
begin
  if Col <> COL_MARK then Exit;
  Handled := True;
  if Row = FLastIndex then
    DrawIcon(G, icPlay, X + W / 2, Y + H / 2, S(14), clAccentText)
  else if Row = FLastNext then
    DrawIcon(G, icNext, X + W / 2, Y + H / 2, S(14), clTextDim);
end;

procedure TDebugQueueForm.RowStyle(Sender: TObject; Row: Integer; var ABold: Boolean; var AColor: TARGB);
begin
  if Row = FLastIndex then
  begin
    ABold := True;
    AColor := clAccentText;
  end;
end;

{ the playing track in the middle of the list }
procedure TDebugQueueForm.ScrollToCurrent;
var
  T: Integer;
begin
  if (FLastIndex < 0) or (FLastIndex >= FList.RowCount) then Exit;
  T := Math.Max(0, FLastIndex - FList.PageRows div 2);
  FList.EnsureVisible(Math.Min(FList.RowCount - 1, T + FList.PageRows - 1));
  FList.EnsureVisible(T);
end;

procedure TDebugQueueForm.TimerTick(Sender: TObject);
var
  Idx, Rev, Nxt: Integer;
  Cap: string;
begin
  if FManager = nil then Exit;
  if FManager.State = psStopped then Idx := -1
  else Idx := FManager.CurrentIndex;
  Rev := FManager.QueueRevision;
  Nxt := FManager.NextIndex;
  Cap := QueueStateText(FManager);
  if FState.Caption <> Cap then FState.Caption := Cap;
  { the revision changes when the queue is rebuilt (shuffle switched, the
    playlist changed) }
  if Rev <> FLastRevision then
  begin
    FLastRevision := Rev;
    FLastIndex := Idx;
    FLastNext := Nxt;
    FList.RowCount := FManager.QueueCount;
    ScrollToCurrent;
    FList.Invalidate;
  end
  else if (Idx <> FLastIndex) or (Nxt <> FLastNext) then
  begin
    if Idx <> FLastIndex then
    begin
      FLastIndex := Idx;
      ScrollToCurrent;
    end;
    FLastNext := Nxt;
    FList.Invalidate;
  end;
end;

end.
