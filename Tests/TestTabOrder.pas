{ =============================================================================
  AulumicNS tests - TestTabOrder
  Copyright (C) 2026 Andy
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The Tab key goes through a window as the window reads. A message box builds
  its buttons from the right edge, the help window builds its bottom line
  first: both set the order themselves. A window with a help topic has the
  "?" button in its title bar.
  =============================================================================}
unit TestTabOrder;

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, fpcunit, testregistry,
  AuControls, AuLists, AuForms, AuHelp, AuFolderPicker, AuIcons, AuReplayGainForm,
  AuArtistInfo, AuFormatBoxes;

type
  TTestTabOrder = class(TTestCase)
  private
    function ButtonsInTabOrder(AParent: TWinControl): string;
  published
    procedure AMessageBoxGoesFromLeftToRight;
    procedure TheHelpEndsAtItsBottomLine;
    procedure TheFolderDialogGoesFromTheTopLeft;
  end;

  TTestHelpButton = class(TTestCase)
  published
    procedure AWindowWithATopicGetsTheButtonOnce;
    procedure AWindowWithoutATopicGetsNone;
    procedure TheDialogsWithATopicHaveIt;
  end;

implementation

{ the captions of the buttons on AParent in the order of the Tab key, joined
  by ' > ' }
function TTestTabOrder.ButtonsInTabOrder(AParent: TWinControl): string;
var
  L: TFPList;
  I: Integer;
begin
  Result := '';
  L := TFPList.Create;
  try
    AParent.GetTabOrderList(L);
    for I := 0 to L.Count - 1 do
      if TObject(L[I]) is TAuButton then
      begin
        if Result <> '' then Result := Result + ' > ';
        Result := Result + TAuButton(L[I]).Caption;
      end;
  finally
    L.Free;
  end;
end;

procedure TTestTabOrder.AMessageBoxGoesFromLeftToRight;
var
  F: TAuForm;
begin
  F := CreateMessageForm('Save the changes?', amInfo, abYesNoCancel, 'Test');
  try
    AssertEquals('Yes > No > Cancel', ButtonsInTabOrder(F.Body));
    AssertTrue('the default button has the focus', F.ActiveControl = F.DefaultButton);
    AssertEquals('Yes', F.DefaultButton.Caption);
  finally
    F.Free;
  end;
  F := CreateMessageForm('Go on?', amInfo, abOKCancel, 'Test');
  try
    AssertEquals('OK > Cancel', ButtonsInTabOrder(F.Body));
  finally
    F.Free;
  end;
end;

procedure TTestTabOrder.TheHelpEndsAtItsBottomLine;
var
  F: TAuForm;
  L: TFPList;
  I, FirstButton, LastOther: Integer;
begin
  F := CreateHelpForm(nil, '');
  try
    AssertEquals('the bottom line from left to right', 'A+ > A- > Close', ButtonsInTabOrder(F.Body));
    { every other control comes before the first of these buttons }
    L := TFPList.Create;
    try
      F.Body.GetTabOrderList(L);
      FirstButton := -1;
      LastOther := -1;
      for I := 0 to L.Count - 1 do
        if TObject(L[I]) is TAuButton then
        begin
          if FirstButton < 0 then FirstButton := I;
        end
        else if TWinControl(L[I]).TabStop then LastOther := I;
      AssertTrue('search box, topics and text exist', LastOther >= 2);
      AssertTrue('and come before the bottom line', LastOther < FirstButton);
    finally
      L.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestTabOrder.TheFolderDialogGoesFromTheTopLeft;
var
  F: TAuForm;
  L: TFPList;
  I: Integer;
  S: string;
begin
  F := CreateFolderPickerDemo('Test');
  try
    L := TFPList.Create;
    try
      F.Body.GetTabOrderList(L);
      S := '';
      for I := 0 to L.Count - 1 do
        if TWinControl(L[I]).TabStop then
        begin
          if S <> '' then S := S + ' > ';
          if TObject(L[I]) is TAuButton then S := S + TAuButton(L[I]).Caption
          else S := S + TObject(L[I]).ClassName;
        end;
      AssertEquals('up, This PC, path, list, path field, buttons',
        'TAuIconButton > TAuIconButton > TCrumbBar > TAuListView > TAuEdit > Cancel > Select folder', S);
      AssertTrue('the list has the focus', F.ActiveControl is TAuListView);
    finally
      L.Free;
    end;
  finally
    F.Free;
  end;
end;

procedure TTestHelpButton.AWindowWithATopicGetsTheButtonOnce;
var
  F: TAuForm;
begin
  F := TAuForm.CreateAu(nil, 'Test', 400, 300);
  try
    { the keyword is set after the window was made, as the dialogs do }
    F.HelpKeyword := 'Properties';
    AssertFalse('not before it is shown', F.HasHelpButton);
    F.AddHelpButton;
    F.AddHelpButton;
    AssertTrue(F.HasHelpButton);
    { one button only: the next one added is the second }
    AssertEquals('one own button', 1, F.TitleBar.AddButton(icInfo, 'x', nil));
  finally
    F.Free;
  end;
end;

procedure TTestHelpButton.AWindowWithoutATopicGetsNone;
var
  F: TAuForm;
begin
  F := TAuForm.CreateAu(nil, 'Test', 400, 300);
  try
    F.AddHelpButton;
    AssertFalse(F.HasHelpButton);
    AssertEquals('no own button', 0, F.TitleBar.AddButton(icInfo, 'x', nil));
  finally
    F.Free;
  end;
  { the help window has no topic of its own }
  F := CreateHelpForm(nil, '');
  try
    F.AddHelpButton;
    AssertFalse('the help window', F.HasHelpButton);
  finally
    F.Free;
  end;
end;

procedure TTestHelpButton.TheDialogsWithATopicHaveIt;
var
  F: TAuForm;
  H, T: TFormatBoxes;
  Png: string;
begin
  Png := IncludeTrailingPathDelimiter(GetTempDir) + 'AulumicNS_helpbutton.png';
  F := CreateReplayGainDemo(nil, False);
  try
    { a picture of the window shows it, as a shown window does }
    F.SaveImage(Png);
    AssertTrue('ReplayGain scanner', F.HasHelpButton);
  finally
    F.Free;
    DeleteFile(Png);
  end;
  F := CreateArtistInfoDemo(nil, 'Artist', 'Text', '', False);
  try
    F.AddHelpButton;
    AssertTrue('Artist Info', F.HasHelpButton);
  finally
    F.Free;
  end;
  F := CreateFormatsForm(nil, 'List', '', '', '', '', True, True, H, T);
  try
    F.AddHelpButton;
    AssertTrue('Formats', F.HasHelpButton);
  finally
    F.Free;
  end;
end;

initialization
  RegisterTest(TTestTabOrder);
  RegisterTest(TTestHelpButton);

end.
