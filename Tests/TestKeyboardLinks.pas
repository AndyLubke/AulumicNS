{ =============================================================================
  AulumicNS tests - TestKeyboardLinks
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  What is clicked can also be reached with the keyboard: a label that is a
  link takes the Tab key and is clicked by Enter and Space; the path bar
  takes the Tab key while it has a part to go to, Left and Right move from
  part to part and Enter goes there.
  =============================================================================}
unit TestKeyboardLinks;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, LCLType, fpcunit, testregistry,
  AuControls, AuCrumbBar, AuLists, AuForms, uPlaylistFile, uPlaylistStore, AuPlaylistManager, AuPrefs, TestHelpers;

type
  TTestKeyboardLinks = class(TTestCase)
  private
    FForm: TForm;
    FClicks: Integer;
    FPart: Integer;
    FBarSwitches: Integer;
    procedure BarSwitched(Sender: TObject);
    procedure LabelClick(Sender: TObject);
    procedure PartClick(Sender: TObject; Index: Integer);
    procedure RowText(Sender: TObject; Row, Col: Integer; var AText: string);
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure ALinkLabelTakesTabEnterAndSpace;
    procedure ThePathBarIsWalkedWithTheArrowKeys;
    procedure ALetterGoesToTheNextEntryThatBeginsWithIt;
    procedure TypingInAListGoesToTheRow;
    procedure TypingWorksInAListThatDrawsItsOwnRows;
    procedure EnterInThePageListOfPreferencesKeepsItOpen;
    procedure ADraggedColumnEdgeFollowsThePointer;
    procedure TheScrollBarsOfAListComeToRest;
  end;

implementation

type
  TLabelKeys = class(TAuLabel);
  TCrumbKeys = class(TCrumbBar);
  TComboKeys = class(TAuCombo);
  TListKeys = class(TAuListView);

const
  ROWS: array[0..5] of string = ('Alpha', 'Beta', 'Bravo', 'Charlie', 'beta max', 'Delta');

procedure TTestKeyboardLinks.SetUp;
begin
  FForm := TForm.CreateNew(nil);
  FForm.SetBounds(0, 0, 600, 200);
  FClicks := 0;
  FPart := -1;
end;

procedure TTestKeyboardLinks.TearDown;
begin
  FreeAndNil(FForm);
end;

procedure TTestKeyboardLinks.BarSwitched(Sender: TObject);
begin
  Inc(FBarSwitches);
end;

{ A list whose rows fit only while the bar along the bottom is not shown,
  and whose columns need that bar: both bars are decided first and a bar is
  switched or moved only when that changes something. Switching one off and
  on again at every look makes the layout start over each time. A list of a
  few pixels gives its bars no place left of or above itself. }
procedure TTestKeyboardLinks.TheScrollBarsOfAListComeToRest;
var
  L: TAuListView;
  I, Bars: Integer;
  B: TControl;
begin
  L := TAuListView.Create(FForm);
  L.Parent := FForm;
  L.ShowHeader := False;
  L.RowHeight := 20;
  L.AddColumn('Line', 600);
  L.FitPending := False;
  L.SetBounds(0, 0, 300, 105);        // five rows are 100: they fit, but not above a bar
  L.RowCount := 5;
  Bars := 0;
  for I := 0 to L.ControlCount - 1 do
    if L.Controls[I] is TAuScrollBar then
    begin
      Inc(Bars);
      AssertTrue('Both bars are shown', L.Controls[I].Visible);
      L.Controls[I].AddHandlerOnVisibleChanged(@BarSwitched);
    end;
  AssertEquals(2, Bars);
  FBarSwitches := 0;
  L.RowCount := 5;                    // the same list looked at again
  L.SetBounds(0, 0, 300, 105);
  AssertEquals('No bar is switched when nothing changed', 0, FBarSwitches);

  L.SetBounds(0, 0, 5, 5);
  for I := 0 to L.ControlCount - 1 do
    if L.Controls[I] is TAuScrollBar then
    begin
      B := L.Controls[I];
      AssertTrue('A bar starts inside the list', (B.Left >= 0) and (B.Top >= 0));
      L.Controls[I].RemoveHandlerOnVisibleChanged(@BarSwitched);
    end;
end;

procedure TTestKeyboardLinks.LabelClick(Sender: TObject);
begin
  Inc(FClicks);
end;

procedure TTestKeyboardLinks.PartClick(Sender: TObject; Index: Integer);
begin
  FPart := Index;
end;

procedure TTestKeyboardLinks.ALinkLabelTakesTabEnterAndSpace;
var
  L: TAuLabel;
  Key: Word;
begin
  L := TAuLabel.Create(FForm);
  L.Parent := FForm;
  L.Caption := 'https://example.org';
  L.OnClick := @LabelClick;
  AssertFalse('a plain label is no tab stop', L.TabStop);
  Key := VK_RETURN;
  TLabelKeys(L).KeyDown(Key, []);
  AssertEquals('and Enter does nothing on it', 0, FClicks);

  L.Link := True;
  AssertTrue('a link is a tab stop', L.TabStop);
  Key := VK_RETURN;
  TLabelKeys(L).KeyDown(Key, []);
  AssertEquals('Enter clicks it', 1, FClicks);
  AssertEquals('and the key is used up', 0, Key);
  Key := VK_SPACE;
  TLabelKeys(L).KeyDown(Key, []);
  AssertEquals('Space too', 2, FClicks);
  Key := VK_RETURN;
  TLabelKeys(L).KeyDown(Key, [ssCtrl]);
  AssertEquals('not with Ctrl', 2, FClicks);
  Key := Ord('A');
  TLabelKeys(L).KeyDown(Key, []);
  AssertEquals('no other key', 2, FClicks);

  L.Link := False;
  AssertFalse('no link any more: no tab stop', L.TabStop);
end;

procedure TTestKeyboardLinks.ThePathBarIsWalkedWithTheArrowKeys;
var
  B: TCrumbBar;
  Key: Word;

  procedure Press(AKey: Word);
  begin
    Key := AKey;
    TCrumbKeys(B).KeyDown(Key, []);
  end;

begin
  B := TCrumbBar.Create(FForm);
  B.Parent := FForm;
  B.SetBounds(0, 0, 600, 30);
  B.OnPartClick := @PartClick;

  B.SetPath('All albums');
  AssertFalse('one part: nothing to go to, no tab stop', B.TabStop);
  Press(VK_RETURN);
  AssertEquals(-1, FPart);

  B.SetPath('Folders'#1'Jazz'#1'Miles'#1'Kind of Blue');
  AssertTrue('a path: a tab stop', B.TabStop);
  AssertEquals('it starts on the part above the last', 2, B.KeyPart);
  Press(VK_RETURN);
  AssertEquals('Enter: one level up', 2, FPart);

  Press(VK_LEFT);
  AssertEquals(1, B.KeyPart);
  Press(VK_LEFT);
  Press(VK_LEFT);
  AssertEquals('no further left than the first part', 0, B.KeyPart);
  Press(VK_SPACE);
  AssertEquals('Space goes there', 0, FPart);
  Press(VK_RIGHT);
  Press(VK_RIGHT);
  Press(VK_RIGHT);
  AssertEquals('the last part is where the path is: not a place to go to', 2, B.KeyPart);
  Press(VK_HOME);
  AssertEquals(0, B.KeyPart);
  Press(VK_END);
  AssertEquals(2, B.KeyPart);

  { another path: the keyboard is on its part above the last again }
  B.SetPath('Folders'#1'Jazz');
  AssertEquals(0, B.KeyPart);
  FPart := -1;
  Press(VK_RETURN);
  AssertEquals(0, FPart);
end;

procedure TTestKeyboardLinks.RowText(Sender: TObject; Row, Col: Integer; var AText: string);
begin
  if (Col = 0) and (Row >= 0) and (Row <= High(ROWS)) then AText := ROWS[Row];
end;

procedure TTestKeyboardLinks.ALetterGoesToTheNextEntryThatBeginsWithIt;
var
  C: TAuCombo;
  Key: Word;
  I: Integer;
begin
  AssertEquals('a letter', 'B', LetterOfKey(Ord('B'), []));
  AssertEquals('with Shift too', 'B', LetterOfKey(Ord('B'), [ssShift]));
  AssertEquals('a digit', '4', LetterOfKey(Ord('4'), []));
  AssertEquals('not with Ctrl', #0, LetterOfKey(Ord('B'), [ssCtrl]));
  AssertEquals('not another key', #0, LetterOfKey(VK_DOWN, []));

  C := TAuCombo.Create(FForm);
  C.Parent := FForm;
  for I := 0 to High(ROWS) do C.Items.Add(ROWS[I]);
  C.ItemIndex := 0;
  AssertEquals('the first after the entry shown', 1, IndexStartingWith(C.Items, 0, 'B'));
  AssertEquals('then the next', 2, IndexStartingWith(C.Items, 1, 'B'));
  AssertEquals('small and capital letters alike', 4, IndexStartingWith(C.Items, 2, 'B'));
  AssertEquals('and round to the first again', 1, IndexStartingWith(C.Items, 4, 'B'));
  AssertEquals('none begins with it', -1, IndexStartingWith(C.Items, 0, 'X'));
  AssertEquals('nothing chosen yet', 0, IndexStartingWith(C.Items, -1, 'A'));

  { the closed box: the letter chooses }
  Key := Ord('C');
  TComboKeys(C).KeyDown(Key, []);
  AssertEquals('Charlie', 3, C.ItemIndex);
  AssertEquals('the key is used up', 0, Key);
  Key := Ord('B');
  TComboKeys(C).KeyDown(Key, []);
  AssertEquals('the next B after Charlie', 4, C.ItemIndex);
  Key := Ord('X');
  TComboKeys(C).KeyDown(Key, []);
  AssertEquals('no such entry: it stays', 4, C.ItemIndex);
  AssertEquals('and the key goes on', Ord('X'), Key);
end;

{ a list that always fills its width, its elastic column first: the edge
  that is dragged moves with the pointer - the column left of it grows, the
  one right of it shrinks, the elastic column and the other edges stay }
procedure TTestKeyboardLinks.ADraggedColumnEdgeFollowsThePointer;
var
  L: TAuListView;
  Edge, W0, W1, W2, Left1: Integer;
begin
  L := TAuListView.Create(FForm);
  L.Parent := FForm;
  L.TabStop := False;
  L.AddColumn('Album', 300, 0, True);
  L.AddColumn('Gain', 100, 2);
  L.AddColumn('Peak', 100, 2);
  L.AddColumn('Status', 150);
  L.AutoFit := True;
  L.SetBounds(0, 0, 800, 300);
  L.FitColumns;
  W0 := L.Column(0).Width;
  W1 := L.Column(1).Width;
  W2 := L.Column(2).Width;
  Left1 := L.ColumnLeft(1);
  Edge := L.ColumnLeft(2);            // between Gain and Peak
  TListKeys(L).MouseDown(mbLeft, [ssLeft], Edge, 5);
  TListKeys(L).MouseMove([ssLeft], Edge + 30, 5);
  TListKeys(L).MouseUp(mbLeft, [], Edge + 30, 5);
  AssertEquals('the column left of the edge grows', W1 + 30, L.Column(1).Width);
  AssertEquals('the one right of it shrinks', W2 - 30, L.Column(2).Width);
  AssertEquals('the elastic column is left alone', W0, L.Column(0).Width);
  AssertEquals('its left edge has not moved', Left1, L.ColumnLeft(1));
  AssertEquals('the edge is where the pointer is', Edge + 30, L.ColumnLeft(2));
  { the edge of the elastic column itself: its neighbour gives the room }
  Edge := L.ColumnLeft(1);
  W0 := L.Column(0).Width;
  W1 := L.Column(1).Width;
  TListKeys(L).MouseDown(mbLeft, [ssLeft], Edge, 5);
  TListKeys(L).MouseMove([ssLeft], Edge + 20, 5);
  TListKeys(L).MouseUp(mbLeft, [], Edge + 20, 5);
  AssertEquals('the neighbour is narrower', W1 - 20, L.Column(1).Width);
  AssertEquals('the elastic column took it', W0 + 20, L.Column(0).Width);
  AssertEquals('the edge followed', Edge + 20, L.ColumnLeft(1));
end;

procedure TTestKeyboardLinks.TypingInAListGoesToTheRow;
var
  L: TAuListView;

  procedure Typed(const S1: string);
  var
    I: Integer;
    Ch: TUTF8Char;
  begin
    for I := 1 to Length(S1) do
    begin
      Ch := S1[I];
      TListKeys(L).UTF8KeyPress(Ch);
    end;
  end;

begin
  L := TAuListView.Create(FForm);
  L.Parent := FForm;
  L.SetBounds(0, 0, 300, 180);
  L.AddColumn('Name', 200);
  L.OnGetCell := @RowText;
  L.RowCount := Length(ROWS);
  L.SelectOnly(0);

  Typed('c');
  AssertEquals('one letter: the next row that begins with it', 3, L.FocusedRow);
  AssertTrue('and it is selected', L.Selected[3]);
  { letters typed one after the other belong together }
  L.SelectOnly(0);
  Typed('br');
  AssertEquals('Bravo, not Beta', 2, L.FocusedRow);
  L.SelectOnly(0);
  Typed('beta m');
  AssertEquals('a space inside the text, capitals or not', 4, L.FocusedRow);
end;

{ the Playlist Manager draws its rows itself (an icon, the name, a note): the
  list still knows what a row is called }
procedure TTestKeyboardLinks.TypingWorksInAListThatDrawsItsOwnRows;
var
  Dir: string;
  Store: TPlaylistStore;
  F: TAuForm;
  L: TAuListView;
  Names: TStringList;
  I: Integer;

  procedure Typed(const S1: string);
  var
    K: Integer;
    Ch: TUTF8Char;
  begin
    for K := 1 to Length(S1) do
    begin
      Ch := S1[K];
      TListKeys(L).UTF8KeyPress(Ch);
    end;
  end;

  function FocusedName: string;
  begin
    if (L.FocusedRow >= 0) and (L.FocusedRow < Names.Count) then Result := Names[L.FocusedRow] else Result := '';
  end;

begin
  Dir := CreateTestDir;
  Store := TPlaylistStore.Create(Dir + 'playlists.adb', 'Default playlist');
  Names := TStringList.Create;
  try
    Store.Load;
    Store.Add('Jazz evenings', pkNormal);
    Store.Add('Morning', pkNormal);
    Store.Add('Mozart only', pkNormal);
    Store.Add('Zebra', pkAuto);
    Store.GetNames(Names);
    F := CreatePlaylistManagerForm(nil, Store, '');
    try
      L := nil;
      for I := 0 to F.ComponentCount - 1 do
        if F.Components[I] is TAuListView then L := TAuListView(F.Components[I]);
      AssertNotNull('the list of the Playlist Manager', L);
      AssertEquals('all playlists are listed', Names.Count, L.RowCount);
      L.SelectOnly(0);
      Typed('z');
      AssertEquals('Zebra', FocusedName);
      L.SelectOnly(0);
      Typed('mo');
      AssertEquals('the first that begins with mo', 'Morning', FocusedName);
      L.SelectOnly(0);
      Typed('moz');
      AssertEquals('Mozart only', FocusedName);
    finally
      F.Free;
    end;
  finally
    Names.Free;
    Store.Free;
    RemoveTestDir(Dir);
  end;
end;

{ Enter on a page's name in Preferences goes into the page; it does not run
  the default button OK }
procedure TTestKeyboardLinks.EnterInThePageListOfPreferencesKeepsItOpen;
var
  Folders: TStringList;
  F: TAuForm;
  L: TAuListView;
  I: Integer;
  Key: Word;
begin
  Folders := TStringList.Create;
  try
    F := CreatePrefsForm(nil, Folders, 0);
    try
      L := nil;
      for I := 0 to F.ComponentCount - 1 do
        if (L = nil) and (F.Components[I] is TAuListView) then L := TAuListView(F.Components[I]);
      AssertNotNull('the list of pages', L);
      AssertTrue('it lists the pages', L.RowCount >= 9);
      F.Show;
      try
        L.SetFocus;
        L.SelectOnly(3);
        Key := VK_RETURN;
        TListKeys(L).KeyDown(Key, []);
        AssertEquals('the window stays open', Integer(mrNone), Integer(F.ModalResult));
        AssertEquals('the page stays the chosen one', 3, L.FocusedRow);
        AssertTrue('the focus went into the page', (F.ActiveControl <> nil) and (F.ActiveControl <> L));
      finally
        F.Hide;
      end;
    finally
      F.Free;
    end;
  finally
    Folders.Free;
  end;
end;

initialization
  RegisterTest(TTestKeyboardLinks);

end.
