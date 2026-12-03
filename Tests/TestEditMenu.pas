unit TestEditMenu;

{ ==============================================================================
  AulumicNS tests - TestEditMenu
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The right-click menu of the text fields (TAuEdit, TAuMemo): which commands
  it offers in which state, and that Delete and Select all do what their keys
  do. Cut, Copy and Paste go through the clipboard of Windows and are left
  out, so that a test run never changes what the clipboard holds.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, Forms, Controls, fpcunit, testregistry, AuControls;

type
  TTestEditMenu = class(TTestCase)
  private
    FForm: TForm;
    FEdit: TAuEdit;
    FMemo: TAuMemo;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure WithoutASelectionOnlySelectAllAndPasteCanAct;
    procedure WithASelectionCutCopyAndDeleteCanAct;
    procedure AReadOnlyFieldOffersCopyAndSelectAllOnly;
    procedure AnEmptyFieldHasNothingToSelect;
    procedure DeleteRemovesTheSelection;
    procedure DeleteInAMemoRemovesALineBreakToo;
    procedure SelectAllSelectsTheWholeText;
    procedure AReadOnlyFieldKeepsItsTextOnDelete;
    procedure AKeyThatDeletesNothingReportsNoChange;
    procedure AKeyThatDeletesReportsAChange;
    procedure PastingNothingKeepsTheSelection;
    procedure PastingTextReplacesTheSelection;
    procedure AFieldTakesOnlyItsAllowedCharacters;
  private
    FChanges: Integer;
    procedure Changed(Sender: TObject);
    procedure Press(AField: TAuEdit; AKey: Word);
  end;

implementation

uses
  LCLType;

type
  { reaches the key handling of a text field }
  TEditKeys = class(TAuEdit);

procedure TTestEditMenu.Changed(Sender: TObject);
begin
  Inc(FChanges);
end;

procedure TTestEditMenu.Press(AField: TAuEdit; AKey: Word);
begin
  TEditKeys(AField).KeyDown(AKey, []);
end;

procedure TTestEditMenu.SetUp;
begin
  FForm := TForm.CreateNew(nil);
  FForm.SetBounds(0, 0, 600, 500);
  FEdit := TAuEdit.Create(FForm);
  FEdit.Parent := FForm;
  FEdit.SetBounds(10, 10, 300, 32);
  FMemo := TAuMemo.Create(FForm);
  FMemo.Parent := FForm;
  FMemo.SetBounds(10, 60, 400, 200);
end;

procedure TTestEditMenu.TearDown;
begin
  FreeAndNil(FForm);
end;

procedure TTestEditMenu.WithoutASelectionOnlySelectAllAndPasteCanAct;
begin
  FEdit.Text := 'Hello world';
  FEdit.SetSelection(3, 3);
  AssertFalse('Cut', FEdit.CanEditCommand(ecCut));
  AssertFalse('Copy', FEdit.CanEditCommand(ecCopy));
  AssertFalse('Delete', FEdit.CanEditCommand(ecDelete));
  AssertTrue('Select all', FEdit.CanEditCommand(ecSelectAll));
end;

procedure TTestEditMenu.WithASelectionCutCopyAndDeleteCanAct;
begin
  FEdit.Text := 'Hello world';
  FEdit.SetSelection(11, 6);
  AssertEquals('world', FEdit.SelectedText);
  AssertTrue('Cut', FEdit.CanEditCommand(ecCut));
  AssertTrue('Copy', FEdit.CanEditCommand(ecCopy));
  AssertTrue('Delete', FEdit.CanEditCommand(ecDelete));
end;

procedure TTestEditMenu.AReadOnlyFieldOffersCopyAndSelectAllOnly;
begin
  FMemo.Text := 'A biography to read.';
  FMemo.ReadOnly := True;
  FMemo.SetSelection(11, 2);
  AssertTrue('Copy', FMemo.CanEditCommand(ecCopy));
  AssertTrue('Select all', FMemo.CanEditCommand(ecSelectAll));
  AssertFalse('Cut', FMemo.CanEditCommand(ecCut));
  AssertFalse('Delete', FMemo.CanEditCommand(ecDelete));
  AssertFalse('Paste', FMemo.CanEditCommand(ecPaste));
end;

procedure TTestEditMenu.AnEmptyFieldHasNothingToSelect;
begin
  FEdit.Text := '';
  AssertFalse('Select all', FEdit.CanEditCommand(ecSelectAll));
  AssertFalse('Copy', FEdit.CanEditCommand(ecCopy));
end;

procedure TTestEditMenu.DeleteRemovesTheSelection;
begin
  FEdit.Text := 'Hello world';
  FEdit.SetSelection(5, 11);
  FEdit.EditCommand(ecDelete);
  AssertEquals('Hello', FEdit.Text);
end;

procedure TTestEditMenu.DeleteInAMemoRemovesALineBreakToo;
begin
  FMemo.Text := 'First' + #13#10 + 'Second';
  FMemo.SetSelection(3, 8);   // 'st', the line break, 'Se'
  FMemo.EditCommand(ecDelete);
  AssertEquals('Fircond', FMemo.Text);
end;

procedure TTestEditMenu.SelectAllSelectsTheWholeText;
begin
  FMemo.Text := 'One' + #13#10 + 'Two';
  FMemo.SetSelection(0, 0);
  FMemo.EditCommand(ecSelectAll);
  AssertEquals('One' + #10 + 'Two', FMemo.SelectedText);
end;

procedure TTestEditMenu.AReadOnlyFieldKeepsItsTextOnDelete;
begin
  FEdit.Text := 'Fixed';
  FEdit.ReadOnly := True;
  FEdit.SetSelection(0, 5);
  FEdit.EditCommand(ecDelete);
  AssertEquals('Fixed', FEdit.Text);
end;

{ Backspace and Delete with nothing to delete: an empty field, the caret at
  the start or at the end }
procedure TTestEditMenu.AKeyThatDeletesNothingReportsNoChange;
begin
  FChanges := 0;
  FEdit.Text := '';
  FEdit.OnChange := @Changed;
  Press(FEdit, VK_BACK);
  Press(FEdit, VK_DELETE);
  FEdit.Text := 'Hello';
  FEdit.SetSelection(0, 0);
  Press(FEdit, VK_BACK);
  FEdit.SetSelection(5, 5);
  Press(FEdit, VK_DELETE);
  AssertEquals('The text', 'Hello', FEdit.Text);
  AssertEquals('Changes of the edit', 0, FChanges);

  FMemo.Text := '';
  FMemo.OnChange := @Changed;
  Press(FMemo, VK_BACK);
  Press(FMemo, VK_DELETE);
  AssertEquals('Changes of the memo', 0, FChanges);
end;

procedure TTestEditMenu.AKeyThatDeletesReportsAChange;
begin
  FChanges := 0;
  FEdit.Text := 'Hello';
  FEdit.OnChange := @Changed;
  FEdit.SetSelection(5, 5);
  Press(FEdit, VK_BACK);
  AssertEquals('Hell', FEdit.Text);
  FEdit.SetSelection(0, 0);
  Press(FEdit, VK_DELETE);
  AssertEquals('ell', FEdit.Text);
  AssertEquals(2, FChanges);
end;

{ what Ctrl+V does while the clipboard holds no text }
procedure TTestEditMenu.PastingNothingKeepsTheSelection;
begin
  FChanges := 0;
  FEdit.Text := 'Hello world';
  FEdit.OnChange := @Changed;
  FEdit.SetSelection(0, 11);
  FEdit.PasteText('');
  AssertEquals('Hello world', FEdit.Text);
  AssertEquals('Still selected', 'Hello world', FEdit.SelectedText);

  FMemo.Text := 'One' + #13#10 + 'Two';
  FMemo.OnChange := @Changed;
  FMemo.SetSelection(0, 7);
  FMemo.PasteText('');
  AssertEquals('One' + #10 + 'Two', FMemo.SelectedText);
  AssertEquals('No change reported', 0, FChanges);
end;

procedure TTestEditMenu.PastingTextReplacesTheSelection;
begin
  FChanges := 0;
  FEdit.Text := 'Hello world';
  FEdit.OnChange := @Changed;
  FEdit.SetSelection(11, 6);
  FEdit.PasteText('there');
  AssertEquals('Hello there', FEdit.Text);
  AssertEquals(1, FChanges);

  FMemo.Text := 'One';
  FMemo.SetSelection(3, 3);
  FMemo.PasteText(#13#10 + 'Two');
  FMemo.SetSelection(0, 7);
  AssertEquals('One' + #10 + 'Two', FMemo.SelectedText);
end;

{ a field for a number and a total: other characters do not arrive, typed
  or pasted }
procedure TTestEditMenu.AFieldTakesOnlyItsAllowedCharacters;
var
  K: TUTF8Char;
begin
  FChanges := 0;
  FEdit.Text := '';
  FEdit.AllowedChars := '0123456789/';
  FEdit.OnChange := @Changed;
  FEdit.PasteText('CD 1 / 2.');
  AssertEquals('1/2', FEdit.Text);
  K := 'x';
  TEditKeys(FEdit).UTF8KeyPress(K);
  AssertEquals('A letter typed', '1/2', FEdit.Text);
  AssertEquals('One change, for the paste', 1, FChanges);
  K := '3';
  TEditKeys(FEdit).UTF8KeyPress(K);
  AssertEquals('A digit typed', '1/23', FEdit.Text);
end;

initialization
  RegisterTest(TTestEditMenu);

end.
