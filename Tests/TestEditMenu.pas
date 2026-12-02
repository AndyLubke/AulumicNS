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
  end;

implementation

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

initialization
  RegisterTest(TTestEditMenu);

end.
