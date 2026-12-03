unit TestShutdownBlock;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS tests - TestShutdownBlock
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  uShutdownBlock: the reason given to Windows for a window is the one Windows
  holds for it, a new reason replaces the one before, and a cleared reason is
  gone. No shutdown is started: the reason is only set and asked for.
  =============================================================================}

interface

uses
  Classes, SysUtils, Forms, fpcunit, testregistry;

type
  TTestShutdownBlock = class(TTestCase)
  private
    FForm: TForm;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure TheReasonIsWhatWindowsHolds;
    procedure AClearedReasonIsGone;
    procedure NoWindowNoReason;
  end;

implementation

uses
  uShutdownBlock;

procedure TTestShutdownBlock.SetUp;
begin
  FForm := TForm.CreateNew(nil);
  FForm.HandleNeeded;
end;

procedure TTestShutdownBlock.TearDown;
begin
  ClearShutdownBlock;
  FreeAndNil(FForm);
end;

procedure TTestShutdownBlock.TheReasonIsWhatWindowsHolds;
begin
  AssertFalse('Nothing set at first', ShutdownBlockActive);
  AssertEquals('', ShutdownBlockText(FForm.Handle));
  AssertTrue('Set', SetShutdownBlock(FForm.Handle, 'Tags are still being written.'));
  AssertTrue('Known as set', ShutdownBlockActive);
  AssertEquals('Tags are still being written.', ShutdownBlockText(FForm.Handle));

  // a second reason takes the place of the first
  AssertTrue('Set again', SetShutdownBlock(FForm.Handle, 'Another reason'));
  AssertEquals('Another reason', ShutdownBlockText(FForm.Handle));
end;

procedure TTestShutdownBlock.AClearedReasonIsGone;
begin
  AssertTrue('Set', SetShutdownBlock(FForm.Handle, 'A reason'));
  ClearShutdownBlock;
  AssertFalse('No longer set', ShutdownBlockActive);
  AssertEquals('', ShutdownBlockText(FForm.Handle));
  // clearing twice does nothing
  ClearShutdownBlock;
  AssertFalse(ShutdownBlockActive);
end;

procedure TTestShutdownBlock.NoWindowNoReason;
begin
  AssertFalse('No window', SetShutdownBlock(0, 'A reason'));
  AssertFalse('No text', SetShutdownBlock(FForm.Handle, ''));
  AssertFalse(ShutdownBlockActive);
end;

initialization
  RegisterTest(TTestShutdownBlock);

end.
