unit TestPlaybackQueue;

{$mode ObjFPC}{$H+}

{ ==============================================================================
  AulumicNS tests - TestPlaybackQueue
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  Tests for the play queue of TPlaybackManager (shuffle modes). Nothing is
  played: the queue is only filled and reordered while the manager is
  stopped, and read back with GetQueueSnapshot.
  Each queue item's file name is 'A<album>T<track>.flac', so the order can be
  checked from the snapshot.
  TTestSampleRateFamily: the rate family rule (uAudioUtils.SampleRateFamily)
  that decides which target rate setting the sample rate dialog changes.
  =============================================================================}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, uPlaybackManager,
  uAppConsts, uAppStrings, uAudioUtils, AuAudioTypes, uLibraryTypes, AuDebugQueue,
  uFileLockRegistry, uPlaybackIOWorker, ALSourceFactory, TestHelpers, TestMemoryOutput, AuParamEq, ALAudioTypes;

type
  TTestPlaybackQueue = class(TTestCase)
  private
    FManager: TPlaybackManager;
    procedure FillQueue(AAlbums, ATracksPerAlbum: Integer);
    // File names in play order (from GetQueueSnapshot)
    function  PlayOrder: TStringList;
    procedure SetShuffle(AMode: TShuffleMode);
    procedure CheckEveryTrackOnce(AOrder: TStringList; AAlbums, ATracksPerAlbum: Integer);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ShuffleOffKeepsOriginalOrder;
    procedure TrackShuffleKeepsEveryTrackOnce;
    procedure TrackShuffleChangesTheOrder;
    procedure AlbumShuffleKeepsAlbumsTogether;
    procedure AlbumShuffleKeepsEveryTrackOnce;
    procedure ShuffleOffRestoresOriginalOrder;
    procedure ShuffleModeCycles;
    procedure ClearQueueEmptiesTheQueue;
    // The list was built again (SyncQueue): the playing track ...
    procedure APlayingTrackThatIsStillInTheListPlaysOn;
    procedure APlayingTrackTheUserRemovedStops;
    procedure AShuffledOrderSurvivesTheListBuiltAgain;
    procedure AnItemTwiceInTheNewListIsKeptOnce;
    procedure AnItemHandedOverAgainStays;
    procedure APlayingTrackThatLeftAnAutoPlaylistPlaysOn;
    // "Stop after current track"
    procedure NothingFollowsWhileStopAfterIsOn;
    procedure StopAfterStopsAtTheEndOfTheTrackOnce;
    procedure StopAfterOnTheLastTrackNamesNoNext;
    procedure StopAfterWithRepeatOneNamesTheSameTrack;
    // The Debug Play Queue window
    procedure TheNextIndexIsTheTrackThatFollows;
    procedure AQueueRowNamesTheTrackAsTheLibraryKnowsIt;
    procedure TheStateLineSaysWhatThePlayerDoes;
  private
    FStopAfterChanges: Integer;       // how often OnStopAfterChange came
    FStoppedAfterCalls: Integer;
    FStoppedAfterNext: Integer;       // the track id OnStoppedAfter named
    procedure StopAfterChanged(Sender: TObject);
    procedure StoppedAfter(ANextTrackId: Integer);
    function NewList(ASkipId: Integer): TList;
    // the library of AQueueRowNamesTheTrackAsTheLibraryKnowsIt
    function OneTrackLibrary(const APath: string; out ATrack: TTrackInfo): Boolean;
  end;

  { TTestGaplessBusyFile: two tracks played through the manager into the
    memory output, while the tag writer's file registry holds the second }
  TTestGaplessBusyFile = class(TTestCase)
  private
    FManager: TPlaybackManager;
    FRecorder: TMemoryOutputRecorder;
    FDir: string;
    procedure StartTwoTracks(out AFirst, ASecond: string);
    function  PumpUntilNextIs(const APath: string; AMs: Cardinal): Boolean;
    procedure Pump(AMs: Cardinal);
    function  WriterPauseStep(const AFile: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheNextTrackIsPreparedAgainWhenItsFileIsLetGo;
    procedure TheIOWorkerLeavesABusyFileAlone;
  end;

  { TTestLeadSilenceAcrossStreams: tracks started one by one through the
    manager (each a stream of its own): the silence at a new sample rate
    knows what the device played in the stream before }
  TTestLeadSilenceAcrossStreams = class(TTestCase)
  private
    FManager: TPlaybackManager;
    FRecorder: TMemoryOutputRecorder;
    FDir: string;
    procedure PlayToTheEnd(AIndex: Integer);
    function ZeroBytes(const AData: TBytes; AFrom, ATo: Int64): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ATrackStartedByHandHasSilenceOnlyAtANewRate;
  end;

  { The parametric equalizer through the playback manager: it takes the
    tone control's place while it is on, and the Signal Path hears what was
    asked for }
  TTestEqualizerInManager = class(TTestCase)
  private
    FManager: TPlaybackManager;
    FRecorder: TMemoryOutputRecorder;
    FDir: string;
    function PumpUntilHeld: Boolean;
    function PumpUntil(AEqActive, AToneActive: Boolean; AMs: Cardinal): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheEqualizerTakesTheToneControlsPlace;
  end;

  { TTestSampleRateFamily }
  TTestSampleRateFamily = class(TTestCase)
  published
    // The track rates of the resampler's rate map, by family
    procedure RateMapRatesHaveTheirFamily;
    // The refused rate of a resampled track is a target option: every option
    // of a family must be in that family (the dialog relies on it)
    procedure TargetOptionsHaveTheirFamily;
    // 0 (unknown) and rates of neither family count as 44.1 kHz
    procedure OtherRatesAre44Family;
    // A rate below 44.1 kHz that a device refuses is raised to 48 or 44.1 kHz
    procedure LowRatesAreRaisedToAWholeMultiple;
    // ... once, for PCM, and not when it is refused again
    procedure ARefusedLowRateIsRaisedOnce;
    // TargetRateChoices (the main window's rate menu, the "choose another
    // rate" dialog) = the preferences' list of the family, ascending
    procedure ChoicesAreThePreferencesList;
    procedure ChoicesStayInTheirFamily;
  end;

implementation

const
  BUSY_TEST_FRAMES = 4096 * 6;   // the length of each track of TTestGaplessBusyFile

function TrackFileName(AAlbum, ATrack: Integer): string;
begin
  Result := Format('A%.2dT%.2d.flac', [AAlbum, ATrack]);
end;

{ TTestPlaybackQueue }

procedure TTestPlaybackQueue.SetUp;
begin
  FManager := TPlaybackManager.Create;
  FStopAfterChanges := 0;
  FStoppedAfterCalls := 0;
  FStoppedAfterNext := -1;
  FManager.OnStopAfterChange := @StopAfterChanged;
  FManager.OnStoppedAfter := @StoppedAfter;
end;

procedure TTestPlaybackQueue.StopAfterChanged(Sender: TObject);
begin
  Inc(FStopAfterChanges);
end;

procedure TTestPlaybackQueue.StoppedAfter(ANextTrackId: Integer);
begin
  Inc(FStoppedAfterCalls);
  FStoppedAfterNext := ANextTrackId;
end;

procedure TTestPlaybackQueue.NothingFollowsWhileStopAfterIsOn;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(1);
  AssertEquals('The next track follows without a gap', TrackFileName(1, 3),
    ExtractFileName(FManager.GaplessNextPath));
  FManager.StopAfterCurrent := True;
  AssertEquals('Nothing follows', '', FManager.GaplessNextPath);
  AssertEquals('The owner is told', 1, FStopAfterChanges);
  FManager.StopAfterCurrent := True;
  AssertEquals('Set again: no second message', 1, FStopAfterChanges);
  FManager.StopAfterCurrent := False;
  AssertEquals('Switched off: the next track follows again', TrackFileName(1, 3),
    ExtractFileName(FManager.GaplessNextPath));
  AssertEquals(2, FStopAfterChanges);
  AssertEquals('Nothing stopped', 0, FStoppedAfterCalls);
end;

procedure TTestPlaybackQueue.StopAfterStopsAtTheEndOfTheTrackOnce;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(1);
  FManager.StopAfterCurrent := True;
  FManager.TrackEnded;
  AssertTrue('Playback has stopped', FManager.State = psStopped);
  AssertFalse('The wish is used up', FManager.StopAfterCurrent);
  AssertEquals('Told once that it stopped', 1, FStoppedAfterCalls);
  AssertEquals('The track that would have followed (the third)', 3, FStoppedAfterNext);
  AssertEquals('On, and off again', 2, FStopAfterChanges);
end;

procedure TTestPlaybackQueue.StopAfterOnTheLastTrackNamesNoNext;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(5);
  FManager.StopAfterCurrent := True;
  FManager.TrackEnded;
  AssertTrue(FManager.State = psStopped);
  AssertEquals(1, FStoppedAfterCalls);
  AssertEquals('Nothing would have followed', 0, FStoppedAfterNext);
end;

procedure TTestPlaybackQueue.StopAfterWithRepeatOneNamesTheSameTrack;
var
  I: Integer;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(1);
  for I := 1 to 3 do
    if FManager.RepeatMode <> rmOne then FManager.ToggleRepeat;
  AssertTrue('Repeat one track', FManager.RepeatMode = rmOne);
  FManager.StopAfterCurrent := True;
  AssertEquals('Not even the same track again', '', FManager.GaplessNextPath);
  FManager.TrackEnded;
  AssertTrue('It stops although the track repeats', FManager.State = psStopped);
  AssertEquals('Play would start the same track (the second)', 2, FStoppedAfterNext);
end;

procedure TTestPlaybackQueue.TheNextIndexIsTheTrackThatFollows;
var
  I: Integer;
begin
  FillQueue(2, 3);
  AssertEquals('stopped: nothing follows', -1, FManager.NextIndex);
  FManager.AssumePaused(1);
  AssertEquals('the third track follows the second', 2, FManager.NextIndex);
  AssertEquals('the entry at that place', TrackFileName(1, 3),
    ExtractFileName(FManager.QueueItemAt(2)^.FilePath));
  AssertTrue('no entry outside the queue', (FManager.QueueItemAt(-1) = nil) and (FManager.QueueItemAt(6) = nil));
  FManager.StopAfterCurrent := True;
  AssertEquals('stop after this track: nothing follows', -1, FManager.NextIndex);
  FManager.StopAfterCurrent := False;
  for I := 1 to 3 do
    if FManager.RepeatMode <> rmOne then FManager.ToggleRepeat;
  AssertEquals('repeat one track: the same again', 1, FManager.NextIndex);
  for I := 1 to 3 do
    if FManager.RepeatMode <> rmOff then FManager.ToggleRepeat;
  FManager.AssumePaused(5);
  AssertEquals('the last track: nothing follows', -1, FManager.NextIndex);
end;

function TTestPlaybackQueue.OneTrackLibrary(const APath: string; out ATrack: TTrackInfo): Boolean;
begin
  ATrack := Default(TTrackInfo);
  Result := True;
  if APath = 'D:\Music\known.flac' then
  begin
    ATrack.Artist := 'Some Artist';
    ATrack.Title := 'Some Title';
  end
  else if APath = 'D:\Music\no artist.flac' then
    ATrack.Title := 'Only a Title'
  else if APath = CueTrackPath('D:\Music\Album.flac', 3) then
  begin
    ATrack.Artist := 'Cue Artist';
    ATrack.Title := 'Third';
  end
  else
    Result := False;
end;

procedure TTestPlaybackQueue.AQueueRowNamesTheTrackAsTheLibraryKnowsIt;
begin
  AssertEquals('Some Artist - Some Title', QueueTrackText('D:\Music\known.flac', @OneTrackLibrary));
  AssertEquals('Only a Title', QueueTrackText('D:\Music\no artist.flac', @OneTrackLibrary));
  AssertEquals('Cue Artist - Third', QueueTrackText(CueTrackPath('D:\Music\Album.flac', 3), @OneTrackLibrary));
  AssertEquals('a file the library does not know: its name', 'other.flac',
    QueueTrackText('D:\Music\other.flac', @OneTrackLibrary));
  AssertEquals('a cue track the library does not know: the file and the number', 'Image.flac (track 7)',
    QueueTrackText(CueTrackPath('D:\Music\Image.flac', 7), @OneTrackLibrary));
  AssertEquals('no library', 'known.flac', QueueTrackText('D:\Music\known.flac', nil));
end;

procedure TTestPlaybackQueue.TheStateLineSaysWhatThePlayerDoes;
var
  S: string;
begin
  FillQueue(2, 3);
  S := QueueStateText(FManager);
  AssertEquals('stopped', 1, Pos('Stopped', S));
  AssertTrue('the number of tracks: ' + S, Pos('6 tracks', S) > 0);
  AssertTrue('shuffle: ' + S, Pos('Shuffle: off', S) > 0);
  AssertTrue('repeat: ' + S, Pos('Repeat: off', S) > 0);
  AssertEquals('no stop wish: ' + S, 0, Pos('Stops after', S));
  FManager.AssumePaused(1);
  SetShuffle(smAlbum);
  FManager.StopAfterCurrent := True;
  S := QueueStateText(FManager);
  AssertEquals('paused', 1, Pos('Paused', S));
  AssertTrue('the place counted from 1: ' + S, Pos(Format('%d of 6', [FManager.CurrentIndex + 1]), S) > 0);
  AssertTrue('shuffle: ' + S, Pos('Shuffle: albums', S) > 0);
  AssertTrue('the stop wish: ' + S, Pos('Stops after this track', S) > 0);
end;

procedure TTestPlaybackQueue.TearDown;
begin
  FreeAndNil(FManager);
end;

procedure TTestPlaybackQueue.FillQueue(AAlbums, ATracksPerAlbum: Integer);
var
  A, T, Id: Integer;
begin
  Id := 0;
  for A := 1 to AAlbums do
    for T := 1 to ATracksPerAlbum do
    begin
      Inc(Id);
      FManager.AddToQueue('D:\Music\Album ' + IntToStr(A) + '\' + TrackFileName(A, T),
        'Album ' + IntToStr(A), Id, 'Test Playlist');
    end;
end;

function TTestPlaybackQueue.PlayOrder: TStringList;
var
  Snapshot : TStringList;
  CurIdx   : Integer;
  I, P     : Integer;
begin
  Result   := TStringList.Create;
  Snapshot := TStringList.Create;
  try
    FManager.GetQueueSnapshot(Snapshot, CurIdx);
    // Lines look like '[3] A01T04.flac'
    for I := 0 to Snapshot.Count - 1 do
    begin
      P := Pos('] ', Snapshot[I]);
      Result.Add(Copy(Snapshot[I], P + 2, MaxInt));
    end;
  finally
    Snapshot.Free;
  end;
end;

// ToggleShuffle cycles Off -> Track -> Album -> Off and rebuilds the queue
procedure TTestPlaybackQueue.SetShuffle(AMode: TShuffleMode);
var
  Guard: Integer;
begin
  for Guard := 1 to 3 do
  begin
    FManager.ToggleShuffle;
    if FManager.ShuffleMode = AMode then
      Exit;
  end;
  Fail('Shuffle mode not reached: ' + IntToStr(Ord(AMode)));
end;

procedure TTestPlaybackQueue.CheckEveryTrackOnce(AOrder: TStringList;
  AAlbums, ATracksPerAlbum: Integer);
var
  A, T: Integer;
  Sorted: TStringList;
begin
  AssertEquals('Track count', AAlbums * ATracksPerAlbum, AOrder.Count);
  Sorted := TStringList.Create;
  try
    Sorted.Sorted     := True;
    Sorted.Duplicates := dupError;
    try
      Sorted.AddStrings(AOrder);
    except
      on E: EStringListError do
        Fail('A track appears twice in the queue');
    end;
    for A := 1 to AAlbums do
      for T := 1 to ATracksPerAlbum do
        AssertTrue('Missing ' + TrackFileName(A, T),
          Sorted.IndexOf(TrackFileName(A, T)) >= 0);
  finally
    Sorted.Free;
  end;
end;

procedure TTestPlaybackQueue.ShuffleOffKeepsOriginalOrder;
var
  Order: TStringList;
  A, T, I: Integer;
begin
  FillQueue(3, 4);
  SetShuffle(smTrack);
  SetShuffle(smOff);
  Order := PlayOrder;
  try
    I := 0;
    for A := 1 to 3 do
      for T := 1 to 4 do
      begin
        AssertEquals(Format('Position %d', [I]), TrackFileName(A, T), Order[I]);
        Inc(I);
      end;
  finally
    Order.Free;
  end;
end;

procedure TTestPlaybackQueue.TrackShuffleKeepsEveryTrackOnce;
var
  Order: TStringList;
begin
  FillQueue(5, 8);
  SetShuffle(smTrack);
  Order := PlayOrder;
  try
    CheckEveryTrackOnce(Order, 5, 8);
  finally
    Order.Free;
  end;
end;

procedure TTestPlaybackQueue.TrackShuffleChangesTheOrder;
var
  Order: TStringList;
  A, T, I, SamePlace: Integer;
begin
  // 40 tracks: the chance that a shuffle leaves more than half of them in
  // place is negligible
  FillQueue(5, 8);
  SetShuffle(smTrack);
  Order := PlayOrder;
  try
    SamePlace := 0;
    I := 0;
    for A := 1 to 5 do
      for T := 1 to 8 do
      begin
        if Order[I] = TrackFileName(A, T) then
          Inc(SamePlace);
        Inc(I);
      end;
    AssertTrue(Format('Shuffle left %d of 40 tracks in place', [SamePlace]), SamePlace < 20);
  finally
    Order.Free;
  end;
end;

procedure TTestPlaybackQueue.AlbumShuffleKeepsAlbumsTogether;
var
  Order: TStringList;
  I, T, BlockStart: Integer;
  Album: string;
begin
  FillQueue(6, 5);
  SetShuffle(smAlbum);
  Order := PlayOrder;
  try
    AssertEquals('Track count', 30, Order.Count);
    // Every block of 5 is one album, its tracks in their original order
    BlockStart := 0;
    while BlockStart < Order.Count do
    begin
      Album := Copy(Order[BlockStart], 1, 3);  // 'A03'
      for T := 1 to 5 do
      begin
        I := BlockStart + T - 1;
        AssertEquals(Format('Position %d', [I]), Album + Format('T%.2d.flac', [T]), Order[I]);
      end;
      Inc(BlockStart, 5);
    end;
  finally
    Order.Free;
  end;
end;

procedure TTestPlaybackQueue.AlbumShuffleKeepsEveryTrackOnce;
var
  Order: TStringList;
begin
  FillQueue(6, 5);
  SetShuffle(smAlbum);
  Order := PlayOrder;
  try
    CheckEveryTrackOnce(Order, 6, 5);
  finally
    Order.Free;
  end;
end;

procedure TTestPlaybackQueue.ShuffleOffRestoresOriginalOrder;
var
  Order: TStringList;
begin
  FillQueue(4, 4);
  SetShuffle(smTrack);
  SetShuffle(smAlbum);
  SetShuffle(smOff);
  Order := PlayOrder;
  try
    AssertEquals('First', TrackFileName(1, 1), Order[0]);
    AssertEquals('Fifth', TrackFileName(2, 1), Order[4]);
    AssertEquals('Last',  TrackFileName(4, 4), Order[Order.Count - 1]);
  finally
    Order.Free;
  end;
end;

procedure TTestPlaybackQueue.ShuffleModeCycles;
begin
  AssertEquals('Starts off', Ord(smOff), Ord(FManager.ShuffleMode));
  FManager.ToggleShuffle;
  AssertEquals('Then track', Ord(smTrack), Ord(FManager.ShuffleMode));
  FManager.ToggleShuffle;
  AssertEquals('Then album', Ord(smAlbum), Ord(FManager.ShuffleMode));
  FManager.ToggleShuffle;
  AssertEquals('Then off again', Ord(smOff), Ord(FManager.ShuffleMode));
end;

procedure TTestPlaybackQueue.ClearQueueEmptiesTheQueue;
var
  Order: TStringList;
begin
  FillQueue(2, 3);
  SetShuffle(smTrack);
  AssertEquals('Filled', 6, FManager.QueueCount);
  FManager.ClearQueue;
  AssertEquals('QueueCount', 0, FManager.QueueCount);
  AssertEquals('CurrentIndex', -1, FManager.CurrentIndex);
  Order := PlayOrder;
  try
    AssertEquals('Play order', 0, Order.Count);
  finally
    Order.Free;
  end;
end;

// The 6 tracks of FillQueue(2, 3) again as new queue items, without ASkipId
function TTestPlaybackQueue.NewList(ASkipId: Integer): TList;
var
  A, T, Id: Integer;
  Q: PQueueItem;
begin
  Result := TList.Create;
  Id := 0;
  for A := 1 to 2 do
    for T := 1 to 3 do
    begin
      Inc(Id);
      if Id = ASkipId then
        Continue;
      New(Q);
      Q^ := Default(TQueueItem);
      Q^.FilePath := 'D:\Music\Album ' + IntToStr(A) + '\' + TrackFileName(A, T);
      Q^.Album    := 'Album ' + IntToStr(A);
      Q^.TrackId  := 100 + Id;          // a list built again has new ids
      Q^.SourceID := 'Test Playlist';
      Result.Add(Q);
    end;
end;

procedure TTestPlaybackQueue.APlayingTrackThatIsStillInTheListPlaysOn;
var
  L: TList;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(3);
  L := NewList(0);
  try
    FManager.SyncQueue(L);
  finally
    L.Free;
  end;
  AssertTrue('still playing', FManager.State <> psStopped);
  AssertEquals('the same track', TrackFileName(2, 1), ExtractFileName(FManager.GetCurrentItem^.FilePath));
  AssertEquals('6 tracks', 6, FManager.QueueCount);
end;

{ The playing playlist shown again, or its tags read again: the same tracks
  as new queue items. A shuffled order goes on as it was - the tracks already
  played do not come back, and the playing track keeps its place }
procedure TTestPlaybackQueue.AShuffledOrderSurvivesTheListBuiltAgain;
var
  L: TList;
  Before, After: TStringList;
  Cur: string;
begin
  FillQueue(2, 3);
  SetShuffle(smTrack);
  FManager.AssumePaused(3);
  Before := PlayOrder;
  try
    Cur := ExtractFileName(FManager.GetCurrentItem^.FilePath);
    AssertEquals('the fourth of the shuffled order plays', Before[3], Cur);
    L := NewList(0);
    try
      FManager.SyncQueue(L);
    finally
      L.Free;
    end;
    After := PlayOrder;
    try
      AssertEquals('the same order', Before.Text, After.Text);
    finally
      After.Free;
    end;
    AssertEquals('the same track plays', Cur, ExtractFileName(FManager.GetCurrentItem^.FilePath));
    AssertTrue('still playing', FManager.State <> psStopped);
  finally
    Before.Free;
  end;
end;

procedure TTestPlaybackQueue.AnItemTwiceInTheNewListIsKeptOnce;
var
  L: TList;
begin
  FillQueue(2, 3);
  L := NewList(0);
  try
    L.Add(L[2]);
    L.Insert(0, L[4]);
    FManager.SyncQueue(L);
  finally
    L.Free;
  end;
  AssertEquals('6 tracks', 6, FManager.QueueCount);
end;

{ An item of the queue that comes back in the new list is the same item
  afterwards; the ones that did not come back are gone (the heap check at
  the end of the run counts them) }
procedure TTestPlaybackQueue.AnItemHandedOverAgainStays;
var
  L, L2: TList;
  I: Integer;
  Q: PQueueItem;
begin
  FillQueue(2, 3);
  L := NewList(0);
  L2 := NewList(0);
  try
    FManager.SyncQueue(L);
    { the second list: the first three items of the queue as they are, then
      three new ones }
    for I := 0 to 2 do
    begin
      Q := PQueueItem(L2[I]);
      Dispose(Q);
      L2[I] := L[I];
    end;
    FManager.SyncQueue(L2);
    AssertEquals('6 tracks', 6, FManager.QueueCount);
    for I := 0 to 5 do
      AssertEquals('track ' + IntToStr(I), PQueueItem(L2[I])^.FilePath,
        FManager.QueueItemAt(I)^.FilePath);
  finally
    L.Free;
    L2.Free;
  end;
end;

procedure TTestPlaybackQueue.APlayingTrackTheUserRemovedStops;
var
  L: TList;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(3);
  L := NewList(4);
  try
    FManager.SyncQueue(L);
  finally
    L.Free;
  end;
  AssertTrue('stopped', FManager.State = psStopped);
  AssertEquals('5 tracks', 5, FManager.QueueCount);
end;

procedure TTestPlaybackQueue.APlayingTrackThatLeftAnAutoPlaylistPlaysOn;
var
  L: TList;
  Order: TStringList;
begin
  FillQueue(2, 3);
  FManager.AssumePaused(3);
  L := NewList(4);
  try
    FManager.SyncQueue(L, True);
  finally
    L.Free;
  end;
  AssertTrue('still playing', FManager.State <> psStopped);
  AssertEquals('the same track', TrackFileName(2, 1), ExtractFileName(FManager.GetCurrentItem^.FilePath));
  Order := PlayOrder;
  try
    AssertEquals('it stays in the queue', 6, Order.Count);
    AssertEquals('at its old place', TrackFileName(2, 1), Order[3]);
    AssertEquals('the list goes on after it', TrackFileName(2, 2), Order[4]);
  finally
    Order.Free;
  end;
end;

{ TTestSampleRateFamily }

procedure TTestSampleRateFamily.RateMapRatesHaveTheirFamily;
const
  Rates44: array[0..6] of Integer = (44100, 88200, 176400, 352800, 705600, 1411200, 2822400);
  Rates48: array[0..6] of Integer = (48000, 96000, 192000, 384000, 768000, 1536000, 3072000);
var
  I: Integer;
begin
  for I := Low(Rates44) to High(Rates44) do
    AssertEquals(IntToStr(Rates44[I]), RATE_FAMILY_44K, SampleRateFamily(Rates44[I]));
  for I := Low(Rates48) to High(Rates48) do
    AssertEquals(IntToStr(Rates48[I]), RATE_FAMILY_48K, SampleRateFamily(Rates48[I]));
end;

procedure TTestSampleRateFamily.TargetOptionsHaveTheirFamily;
var
  I, Rate: Integer;
begin
  for I := Low(TARGET_RATE_44_OPTIONS) to High(TARGET_RATE_44_OPTIONS) do
  begin
    Rate := StrToInt(TARGET_RATE_44_OPTIONS[I].DataStr);
    { (a DSD rate is a target of both families and says nothing of one) }
    if IsDsdTargetRate(Rate) then Continue;
    AssertEquals('44.1 kHz option ' + IntToStr(Rate), RATE_FAMILY_44K, SampleRateFamily(Rate));
  end;
  for I := Low(TARGET_RATE_48_OPTIONS) to High(TARGET_RATE_48_OPTIONS) do
  begin
    Rate := StrToInt(TARGET_RATE_48_OPTIONS[I].DataStr);
    if IsDsdTargetRate(Rate) then Continue;
    AssertEquals('48 kHz option ' + IntToStr(Rate), RATE_FAMILY_48K, SampleRateFamily(Rate));
  end;
end;

procedure TTestSampleRateFamily.OtherRatesAre44Family;
begin
  AssertEquals('0', RATE_FAMILY_44K, SampleRateFamily(0));
  AssertEquals('Negative', RATE_FAMILY_44K, SampleRateFamily(-48000));
  AssertEquals('22050', RATE_FAMILY_44K, SampleRateFamily(22050));
  AssertEquals('32000', RATE_FAMILY_44K, SampleRateFamily(32000));
end;

procedure TTestSampleRateFamily.LowRatesAreRaisedToAWholeMultiple;
var
  I, T: Integer;
begin
  AssertEquals(48000, LowRateTarget(8000));
  AssertEquals(44100, LowRateTarget(11025));
  AssertEquals(48000, LowRateTarget(12000));
  AssertEquals(48000, LowRateTarget(16000));
  AssertEquals(44100, LowRateTarget(22050));
  AssertEquals(48000, LowRateTarget(24000));
  AssertEquals('Two thirds of 48 kHz', 48000, LowRateTarget(32000));
  AssertEquals('Nothing to go by', 44100, LowRateTarget(0));
  for I := 0 to High(LOW_SOURCE_RATES) do
  begin
    T := LowRateTarget(LOW_SOURCE_RATES[I]);
    AssertTrue(IntToStr(LOW_SOURCE_RATES[I]) + ' goes up', T > LOW_SOURCE_RATES[I]);
  end;
end;

procedure TTestSampleRateFamily.ARefusedLowRateIsRaisedOnce;
var
  M: TPlaybackManager;
begin
  M := TPlaybackManager.Create;
  try
    AssertFalse(M.IsLowRateRaised(16000));
    AssertTrue('A low rate is raised', M.RaiseRefusedLowRate(16000, False));
    AssertTrue(M.IsLowRateRaised(16000));
    AssertFalse('The others stay as they are', M.IsLowRateRaised(22050));
    AssertFalse('Refused again: the user is asked', M.RaiseRefusedLowRate(16000, False));
    AssertFalse('A rate every device should take is not raised', M.RaiseRefusedLowRate(44100, False));
    AssertFalse('Nor a high one', M.RaiseRefusedLowRate(705600, False));
    AssertFalse('Nor a DSD stream', M.RaiseRefusedLowRate(22050, True));
    AssertTrue('A second low rate', M.RaiseRefusedLowRate(22050, False));
  finally
    M.Free;
  end;
end;

procedure TTestSampleRateFamily.ChoicesAreThePreferencesList;
var
  Rates: TRateArray;
  I: Integer;
begin
  Rates := TargetRateChoices(RATE_FAMILY_44K);
  AssertEquals('44.1 kHz count', Length(TARGET_RATE_44_OPTIONS), Length(Rates));
  for I := 0 to High(Rates) do
    AssertEquals('44.1 kHz choice ' + IntToStr(I),
      StrToInt(TARGET_RATE_44_OPTIONS[Low(TARGET_RATE_44_OPTIONS) + I].DataStr), Rates[I]);

  Rates := TargetRateChoices(RATE_FAMILY_48K);
  AssertEquals('48 kHz count', Length(TARGET_RATE_48_OPTIONS), Length(Rates));
  for I := 0 to High(Rates) do
    AssertEquals('48 kHz choice ' + IntToStr(I),
      StrToInt(TARGET_RATE_48_OPTIONS[Low(TARGET_RATE_48_OPTIONS) + I].DataStr), Rates[I]);

  // Any rate of the family gives its list; the highest PCM rate is the
  // preferences' highest, and the DSD rates follow it in both lists
  Rates := TargetRateChoices(192000);
  AssertEquals('From 192 kHz: first', 48000, Rates[0]);
  AssertEquals('From 192 kHz: last', 22579200, Rates[High(Rates)]);
  Rates := PcmTargetChoices(192000);
  AssertEquals('From 192 kHz: the last PCM rate', 768000, Rates[High(Rates)]);
  Rates := TargetRateChoices(88200);
  AssertEquals('From 88.2 kHz: first', 44100, Rates[0]);
  AssertEquals('From 88.2 kHz: last', 22579200, Rates[High(Rates)]);
  Rates := PcmTargetChoices(88200);
  AssertEquals('From 88.2 kHz: the last PCM rate', 705600, Rates[High(Rates)]);
end;

procedure TTestSampleRateFamily.ChoicesStayInTheirFamily;
var
  Rates: TRateArray;
  I: Integer;
begin
  Rates := PcmTargetChoices(RATE_FAMILY_44K);
  for I := 0 to High(Rates) do
  begin
    AssertEquals('44.1 kHz family ' + IntToStr(Rates[I]), RATE_FAMILY_44K, SampleRateFamily(Rates[I]));
    if I > 0 then
      AssertTrue('44.1 kHz ascending at ' + IntToStr(I), Rates[I] > Rates[I - 1]);
  end;

  Rates := PcmTargetChoices(RATE_FAMILY_48K);
  for I := 0 to High(Rates) do
  begin
    AssertEquals('48 kHz family ' + IntToStr(Rates[I]), RATE_FAMILY_48K, SampleRateFamily(Rates[I]));
    if I > 0 then
      AssertTrue('48 kHz ascending at ' + IntToStr(I), Rates[I] > Rates[I - 1]);
  end;
end;

{ TTestLeadSilenceAcrossStreams }

procedure TTestLeadSilenceAcrossStreams.SetUp;
begin
  FDir      := CreateTestDir;
  FRecorder := TMemoryOutputRecorder.Create;
  FManager  := TPlaybackManager.Create;
  FManager.Engine.OutputFactory := @FRecorder.CreateOutput;
end;

procedure TTestLeadSilenceAcrossStreams.TearDown;
begin
  FreeAndNil(FManager);
  FreeAndNil(FRecorder);
  RemoveTestTree(FDir);
end;

{ the track of the queue at AIndex, as a click starts it, to its end and no further }
procedure TTestLeadSilenceAcrossStreams.PlayToTheEnd(AIndex: Integer);
var
  T: QWord;
begin
  FManager.StopAfterCurrent := True;
  FManager.StartQueue(AIndex);
  { the manager opens the file on a worker first }
  T := GetTickCount64;
  repeat
    FManager.Update;
    Sleep(2);
  until (FManager.State <> psStopped) or (GetTickCount64 - T > 5000);
  AssertTrue(Format('Track %d began', [AIndex + 1]), FManager.State <> psStopped);
  T := GetTickCount64;
  repeat
    FManager.Update;
    Sleep(2);
  until (FManager.State = psStopped) or (GetTickCount64 - T > 10000);
  AssertTrue(Format('Track %d played to its end', [AIndex + 1]), FManager.State = psStopped);
end;

function TTestLeadSilenceAcrossStreams.ZeroBytes(const AData: TBytes; AFrom, ATo: Int64): Boolean;
var
  I: Int64;
begin
  Result := ATo <= Length(AData);
  if Result then
    for I := AFrom to ATo - 1 do
      if AData[I] <> 0 then Exit(False);
end;

procedure TTestLeadSilenceAcrossStreams.ATrackStartedByHandHasSilenceOnlyAtANewRate;
const
  FRAMES = 4096 * 6;
  LEAD_MS = 250;
var
  C: TManagerConfig;
  D: TBytes;
  A, B, CC: Int64;
  Lead44, Lead48: Int64;
begin
  WritePatternFlac(FDir + 'one.flac', FRAMES, 44100, 1000);
  WritePatternFlac(FDir + 'two.flac', FRAMES, 44100, 100000);
  WritePatternFlac(FDir + 'three.flac', FRAMES, 48000, 200000);
  C := FManager.Config;
  C.PCMBufferMs    := 20;
  C.ToneBassHz     := 100;
  C.ToneMidHz      := 1000;
  C.ToneTrebleHz   := 10000;
  C.StartSilenceMs := LEAD_MS;
  FManager.Config := C;
  FManager.AddToQueue(FDir + 'one.flac', 'Album', 1, 'Test Playlist');
  FManager.AddToQueue(FDir + 'two.flac', 'Album', 2, 'Test Playlist');
  FManager.AddToQueue(FDir + 'three.flac', 'Album', 3, 'Test Playlist');

  PlayToTheEnd(0);
  PlayToTheEnd(1);
  PlayToTheEnd(2);
  AssertEquals('Three streams', 3, FRecorder.OpenCount);
  D := FRecorder.Data;
  A := FRecorder.Opens(0).DataStart;
  B := FRecorder.Opens(1).DataStart;
  CC := FRecorder.Opens(2).DataStart;
  { 32-bit stereo in the memory output: 8 bytes a frame }
  Lead44 := Int64(44100) * LEAD_MS div 1000 * 8;
  Lead48 := Int64(48000) * LEAD_MS div 1000 * 8;
  AssertTrue('The first stream begins with the silence', ZeroBytes(D, A, A + Lead44));
  AssertFalse('and its music follows it', ZeroBytes(D, A + Lead44, B));
  { started by hand at the rate the device played last: the music at once }
  AssertFalse('A track at the same rate begins with its music', ZeroBytes(D, B, B + 882 * 8));
  { started by hand at another rate: silence again }
  AssertTrue('A track at another rate begins with the silence', ZeroBytes(D, CC, CC + Lead48));
  AssertFalse('and its music follows it', ZeroBytes(D, CC + Lead48, Length(D)));
end;

{ TTestEqualizerInManager }
procedure TTestEqualizerInManager.SetUp;
begin
  FDir      := CreateTestDir;
  FRecorder := TMemoryOutputRecorder.Create;
  FManager  := TPlaybackManager.Create;
  FManager.Engine.OutputFactory := @FRecorder.CreateOutput;
end;

procedure TTestEqualizerInManager.TearDown;
begin
  FreeAndNil(FManager);
  FreeAndNil(FRecorder);
  RemoveTestTree(FDir);
end;

function TTestEqualizerInManager.PumpUntilHeld: Boolean;
var
  T: QWord;
begin
  T := GetTickCount64;
  repeat
    FManager.Update;
    Result := FRecorder.WaitUntilHeld(5);
  until Result or (GetTickCount64 - T > 8000);
end;

function TTestEqualizerInManager.PumpUntil(AEqActive, AToneActive: Boolean; AMs: Cardinal): Boolean;
var
  T: QWord;
  Si: TSignalInfo;
begin
  T := GetTickCount64;
  repeat
    FManager.Update;
    Si := FManager.GetSignalInfo;
    Result := (Si.EqActive = AEqActive) and (Si.ToneActive = AToneActive);
    if not Result then Sleep(2);
  until Result or (GetTickCount64 - T > AMs);
end;

procedure TTestEqualizerInManager.TheEqualizerTakesTheToneControlsPlace;
var
  C: TManagerConfig;
  P: TEqProfile;
  Si: TSignalInfo;
begin
  WritePatternFlac(FDir + 'long.flac', 44100 * 20);
  C := FManager.Config;
  C.PCMBufferMs  := 20;
  C.ToneDirect   := False;
  C.ToneBassHz   := 100;
  C.ToneMidHz    := 1000;
  C.ToneTrebleHz := 10000;
  C.ToneTrebleDB := 60;
  FManager.Config := C;
  FManager.AddToQueue(FDir + 'long.flac', 'Album', 1, 'Test Playlist');

  { the tone control alone }
  FRecorder.HoldAfterBuffers(3);
  FManager.StartQueue(0);
  AssertTrue('Plays', PumpUntilHeld);
  Si := FManager.GetSignalInfo;
  AssertTrue('The tone control works', Si.ToneActive);
  AssertFalse('The equalizer does not', Si.EqActive);
  AssertFalse('And was not asked for', Si.EqWanted);

  { the equalizer switched on while the track plays: it moves in, the tone
    control glides out }
  P := EqFlatProfile;
  P.PreampDB := -6.2;
  EqAdd(P.Left, EqFilter(ekLowShelf, 105, 6.5, 0.7));
  EqAdd(P.Left, EqFilter(ekPeak, 3200, -3.4, 2.5));
  P.Left.Filters[1].Enabled := False;
  FManager.SetEqualizer(P, True, 'HD 650');
  FRecorder.GoOn;
  AssertTrue('The equalizer works, the tone control is out', PumpUntil(True, False, 5000));
  Si := FManager.GetSignalInfo;
  AssertTrue(Si.EqWanted);
  AssertEquals('HD 650', Si.EqName);
  AssertEquals('The filters switched on', 1, Si.EqFilters);
  { a filter beyond the stream's reach is not counted (44.1 kHz) }
  EqAdd(P.Left, EqFilter(ekPeak, 25000, 3, 1));
  FManager.SetEqualizer(P, True, 'HD 650');
  AssertEquals('Only those that work at the rate', 1, FManager.GetSignalInfo.EqFilters);
  AssertEquals(-6.2, Si.EqPreampDB, 1e-9);
  AssertTrue(FManager.EqualizerOn);
  AssertFalse('The tone control''s own switch is kept', FManager.Config.ToneDirect);
  AssertEquals(60, FManager.Config.ToneTrebleDB);

  { a tone setting changed meanwhile does not bring the tone control back }
  FManager.SetToneControl(Default(TToneState));
  C := FManager.Config;
  AssertTrue('(that state was: off)', C.ToneDirect or (C.ToneTrebleDB = 0));

  { a new start of the track: the equalizer is there from the first block }
  FManager.Stop;
  C := FManager.Config;
  C.ToneDirect   := False;
  C.ToneTrebleDB := 60;
  FManager.Config := C;
  FRecorder.HoldAfterBuffers(3);
  FManager.StartQueue(0);
  AssertTrue('Plays again', PumpUntilHeld);
  Si := FManager.GetSignalInfo;
  AssertTrue('The equalizer from the start', Si.EqActive);
  AssertFalse('No tone control beside it', Si.ToneActive);

  { switched off: the tone control comes back with its settings }
  FManager.SetEqualizer(P, False, 'HD 650');
  FRecorder.GoOn;
  AssertTrue('The tone control is back, the equalizer out', PumpUntil(False, True, 5000));
  AssertFalse(FManager.GetSignalInfo.EqWanted);
  FManager.Stop;
end;

{ TTestGaplessBusyFile }
procedure TTestGaplessBusyFile.SetUp;
begin
  FDir      := CreateTestDir;
  FRecorder := TMemoryOutputRecorder.Create;
  FManager  := TPlaybackManager.Create;
  FManager.Engine.OutputFactory := @FRecorder.CreateOutput;
end;

procedure TTestGaplessBusyFile.TearDown;
begin
  FreeAndNil(FManager);
  FreeAndNil(FRecorder);
  RemoveTestTree(FDir);
end;

procedure TTestGaplessBusyFile.StartTwoTracks(out AFirst, ASecond: string);
var
  C: TManagerConfig;
begin
  AFirst  := FDir + 'one.flac';
  ASecond := FDir + 'two.flac';
  WritePatternFlac(AFirst, BUSY_TEST_FRAMES);
  WritePatternFlac(ASecond, BUSY_TEST_FRAMES, 44100, BUSY_TEST_FRAMES);

  C := FManager.Config;
  C.PCMBufferMs  := 20;
  C.ToneBassHz   := 100;
  C.ToneMidHz    := 1000;
  C.ToneTrebleHz := 10000;
  FManager.Config := C;

  // the "device" stops asking after the first buffer, so the first track
  // stays the playing one until GoOn
  FRecorder.HoldAfterBuffers(1);
  FManager.AddToQueue(AFirst, 'Album', 1, 'Test Playlist');
  FManager.AddToQueue(ASecond, 'Album', 2, 'Test Playlist');
  FManager.StartQueue(0);
end;

function TTestGaplessBusyFile.PumpUntilNextIs(const APath: string; AMs: Cardinal): Boolean;
var
  T: QWord;
begin
  T := GetTickCount64;
  repeat
    FManager.Update;
    Result := SameText(FManager.QueuedNextFilePath, APath);
    if not Result then
      Sleep(5);
  until Result or (GetTickCount64 - T > AMs);
end;

procedure TTestGaplessBusyFile.Pump(AMs: Cardinal);
var
  T: QWord;
begin
  T := GetTickCount64;
  repeat
    FManager.Update;
    Sleep(5);
  until GetTickCount64 - T > AMs;
end;

{ What the tag writer does on the UI thread before it changes AFile
  (TMetadataCustodian.SyncPauseAudioForFile); True when it noted something
  that makes its resume step prepare the next track again }
function TTestGaplessBusyFile.WriterPauseStep(const AFile: string): Boolean;
var
  Cur: PQueueItem;
begin
  Result := FManager.ConsumePendingTrackSwap;
  if (FManager.QueuedNextFilePath <> '') and SameFileName(FManager.QueuedNextFilePath, AFile) then
  begin
    FManager.ClearGaplessPreload;
    Result := True;
  end;
  Cur := FManager.GetCurrentItem;
  if Assigned(Cur) and SameFileName(Cur^.FilePath, AFile) then
    Result := True;
end;

{ The tag writer takes the file of the next track while that track is being
  looked at for the change without a gap: the writer's own steps note nothing
  then (the manager names no next track yet), so the manager itself has to
  prepare the track once the file is let go }
procedure TTestGaplessBusyFile.TheNextTrackIsPreparedAgainWhenItsFileIsLetGo;
var
  First, Second: string;
  T: QWord;
  Held: Boolean;
begin
  StartTwoTracks(First, Second);
  Held := False;
  T := GetTickCount64;
  while (not Held) and (GetTickCount64 - T < 5000) do
  begin
    FManager.Update;
    Held := FRecorder.WaitUntilHeld(5);
  end;
  AssertTrue('The first track plays and the device holds', Held);
  AssertTrue('The second track is prepared to follow', PumpUntilNextIs(Second, 5000));

  // the next track is asked for anew, as after a tag save of the playing file
  FManager.StopAfterCurrent := True;
  FManager.StopAfterCurrent := False;
  AssertEquals('The look at the next track is under way', '', FManager.QueuedNextFilePath);

  FileLockRegistry.AcquireLock(Second);
  try
    AssertFalse('The writer notes nothing: no next track is named yet', WriterPauseStep(Second));
    Pump(300);
    AssertEquals('Nothing is prepared while the writer has the file', '', FManager.QueuedNextFilePath);
  finally
    FileLockRegistry.ReleaseLock(Second);
  end;

  AssertTrue('The next track is prepared again once its file is let go', PumpUntilNextIs(Second, 3000));

  FRecorder.GoOn;
  T := GetTickCount64;
  while (FManager.State <> psStopped) and (GetTickCount64 - T < 10000) do
  begin
    FManager.Update;
    Sleep(2);
  end;
  AssertTrue('Both tracks were played to the end', FManager.State = psStopped);
  AssertEquals('One stream: the second track followed without a gap', 1, FRecorder.OpenCount);
  AssertTrue('The samples of both tracks came out',
    Length(FRecorder.Data) >= 2 * BUSY_TEST_FRAMES * 8);
end;

{ The worker that looks at the next track reads neither the tags nor the
  sound of a file the tag writer has }
procedure TTestGaplessBusyFile.TheIOWorkerLeavesABusyFileAlone;
var
  Worker: TPlaybackIOWorker;
  Params: TNextPrepareParams;
  Results: TPlaybackIOResults;
  FileName: string;
  T: QWord;
  I: Integer;
begin
  FileName := FDir + 'busy.flac';
  WritePatternFlac(FileName, 4096);
  Params := Default(TNextPrepareParams);
  Results := nil;
  Worker := TPlaybackIOWorker.Create;
  try
    FileLockRegistry.AcquireLock(FileName);
    try
      Worker.RequestProbe(1, FileName, False, Params, 0, False);
      T := GetTickCount64;
      while (not Worker.FetchResults(Results)) and (GetTickCount64 - T < 5000) do
        Sleep(5);
    finally
      FileLockRegistry.ReleaseLock(FileName);
    end;
    AssertEquals('One answer', 1, Length(Results));
    AssertEquals('The file was not read', 0, Results[0].SampleRate);
    AssertTrue('The answer says why', Results[0].Busy);

    // the same file, let go: read as ever
    Worker.RequestProbe(2, FileName, False, Params, 0, False);
    T := GetTickCount64;
    while (not Worker.FetchResults(Results)) and (GetTickCount64 - T < 5000) do
      Sleep(5);
    AssertEquals('One answer', 1, Length(Results));
    AssertTrue('Found', Results[0].Found);
    AssertFalse('Not busy', Results[0].Busy);
    AssertEquals('Read', 44100, Results[0].SampleRate);
  finally
    for I := 0 to High(Results) do
      FreePreparedNext(Results[I].Prepared);
    Worker.Shutdown(3000);
    Worker.Free;
  end;
end;

initialization
  RegisterTest(TTestPlaybackQueue);
  RegisterTest(TTestGaplessBusyFile);
  RegisterTest(TTestLeadSilenceAcrossStreams);
  RegisterTest(TTestEqualizerInManager);
  RegisterTest(TTestSampleRateFamily);

end.
