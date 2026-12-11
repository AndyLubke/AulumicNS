unit TestHandOver;

{ ==============================================================================
  Aulumic Converter tests - TestHandOver
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  A list for a converter window that is open: the window that is idle takes
  it, one that is busy does not, and without a window nobody does. The
  receivers of the tests have a class of their own, so a converter that is
  open on this PC hears nothing of them.
  =============================================================================}

{$mode objfpc}{$H+}

interface

uses
  Classes, SysUtils, fpcunit, testregistry, ACHandOver;

type
  TTestHandOver = class(TTestCase)
  private
    FWasClass: UnicodeString;
    FGot: TStringList;
    function Takes(const AListFile: string): Boolean;
    function IsBusy(const AListFile: string): Boolean;
    function Fails(const AListFile: string): Boolean;
  protected
    procedure SetUp; override;
    procedure TearDown; override;
  published
    procedure WithoutAWindowNobodyTakesTheList;
    procedure AnIdleWindowTakesTheList;
    procedure ABusyWindowDoesNot;
    procedure TheIdleOneOfTwoTakesIt;
    procedure AWindowThatIsGoneIsNotAsked;
    procedure AFaultInTheWindowIsNoYes;
    procedure OnlyAListOfAulumicIsDeleted;
    procedure AListNobodyTookBecomesTheStartsOwn;
  end;

implementation

procedure TTestHandOver.SetUp;
begin
  FWasClass := ReceiverClass;
  ReceiverClass := UnicodeString('AulumicConverterTestReceiver' + IntToStr(GetProcessID));
  FGot := TStringList.Create;
end;

procedure TTestHandOver.TearDown;
begin
  FGot.Free;
  ReceiverClass := FWasClass;
end;

function TTestHandOver.Takes(const AListFile: string): Boolean;
begin
  FGot.Add('idle:' + AListFile);
  Result := True;
end;

function TTestHandOver.IsBusy(const AListFile: string): Boolean;
begin
  FGot.Add('busy:' + AListFile);
  Result := False;
end;

function TTestHandOver.Fails(const AListFile: string): Boolean;
begin
  Result := False;
  raise Exception.Create('a fault while taking ' + AListFile);
end;

procedure TTestHandOver.WithoutAWindowNobodyTakesTheList;
begin
  AssertFalse(HandOverList('C:\Temp\AulumicConvert_1.txt'));
  AssertFalse('no name', HandOverList(''));
end;

procedure TTestHandOver.AnIdleWindowTakesTheList;
var
  R: TListReceiver;
begin
  R := TListReceiver.Create(@Takes);
  try
    AssertTrue('a window', R.Wnd <> 0);
    AssertTrue(HandOverList('C:\Tëmp\Музыка\AulumicConvert_1.txt'));
    AssertEquals(1, FGot.Count);
    AssertEquals('the name as it was sent', 'idle:C:\Tëmp\Музыка\AulumicConvert_1.txt', FGot[0]);
  finally
    R.Free;
  end;
end;

procedure TTestHandOver.ABusyWindowDoesNot;
var
  R: TListReceiver;
begin
  R := TListReceiver.Create(@IsBusy);
  try
    AssertFalse(HandOverList('C:\Temp\AulumicConvert_1.txt'));
    AssertEquals('it was asked', 1, FGot.Count);
  finally
    R.Free;
  end;
end;

procedure TTestHandOver.TheIdleOneOfTwoTakesIt;
var
  A, B, C: TListReceiver;
  I, Idle: Integer;
begin
  A := TListReceiver.Create(@IsBusy);
  B := TListReceiver.Create(@Takes);
  C := TListReceiver.Create(@IsBusy);
  try
    AssertTrue(HandOverList('C:\Temp\AulumicConvert_1.txt'));
    Idle := 0;
    for I := 0 to FGot.Count - 1 do
      if Pos('idle:', FGot[I]) = 1 then Inc(Idle);
    AssertEquals('taken once', 1, Idle);
    AssertEquals('nobody is asked after the one that took it', 'idle:C:\Temp\AulumicConvert_1.txt',
      FGot[FGot.Count - 1]);
  finally
    C.Free;
    B.Free;
    A.Free;
  end;
end;

procedure TTestHandOver.AWindowThatIsGoneIsNotAsked;
var
  R: TListReceiver;
begin
  R := TListReceiver.Create(@Takes);
  R.Free;
  AssertFalse(HandOverList('C:\Temp\AulumicConvert_1.txt'));
  AssertEquals(0, FGot.Count);
end;

procedure TTestHandOver.AFaultInTheWindowIsNoYes;
var
  R: TListReceiver;
begin
  R := TListReceiver.Create(@Fails);
  try
    AssertFalse(HandOverList('C:\Temp\AulumicConvert_1.txt'));
  finally
    R.Free;
  end;
end;

procedure TTestHandOver.OnlyAListOfAulumicIsDeleted;
var
  Temp: string;
begin
  Temp := IncludeTrailingPathDelimiter(GetTempDir(False));
  AssertTrue(IsHandedOverList(Temp + 'AulumicConvert_12_345_1.txt'));
  AssertTrue('whatever the case', IsHandedOverList(UpperCase(Temp) + 'aulumicconvert_1.TXT'));
  AssertFalse('another name', IsHandedOverList(Temp + 'My list.txt'));
  AssertFalse('another ending', IsHandedOverList(Temp + 'AulumicConvert_1.m3u'));
  AssertFalse('not in the temporary folder', IsHandedOverList('C:\Music\AulumicConvert_1.txt'));
  AssertFalse('a folder below it', IsHandedOverList(Temp + 'sub\AulumicConvert_1.txt'));
  AssertFalse('the name only in the folder', IsHandedOverList('C:\AulumicConvert_x\list.txt'));
  AssertFalse(IsHandedOverList(''));
end;

procedure TTestHandOver.AListNobodyTookBecomesTheStartsOwn;
var
  Temp, Name, Own: string;
  F: TFileStream;
  R: TListReceiver;
begin
  Temp := IncludeTrailingPathDelimiter(GetTempDir(False));
  Name := Temp + Format('AulumicConvert_test_%d.txt', [GetProcessID]);
  F := TFileStream.Create(Name, fmCreate);
  F.Free;
  try
    AssertTrue('claimed', ClaimList(Name, Own));
    AssertTrue('under another name', Own <> Name);
    AssertFalse('a window that answers late finds no file', FileExists(Name));
    AssertTrue('the start''s own file is there', FileExists(Own));
    AssertTrue('and is one it may delete after reading', IsHandedOverList(Own));
    { the same list again: gone }
    AssertFalse('gone', ClaimList(Name, Own));
  finally
    DeleteFile(Name);
    DeleteFile(Temp + Format('AulumicConvert_test_%d_own.txt', [GetProcessID]));
  end;
  AssertFalse('no window of this class', ReceiverOpen);
  R := TListReceiver.Create(@Takes);
  try
    AssertTrue('a window', ReceiverOpen);
  finally
    R.Free;
  end;
end;

initialization
  RegisterTest(TTestHandOver);

end.