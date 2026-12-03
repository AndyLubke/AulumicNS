unit uShutdownBlock;

{$mode objfpc}{$H+}

{ ==============================================================================
  AulumicNS - uShutdownBlock
  Copyright (C) 2026 André Lubke
  Licensed under the GNU General Public License, version 3 (see LICENSE).

  The reason Windows shows on its "this app is preventing shutdown" screen.
  While work is under way that a shutdown would cut off (tags being written
  to music files), the program answers the question "may the session end?"
  with no and gives Windows a line that says why. The person at the PC then
  decides: wait, or shut down anyway.

  - SetShutdownBlock: the reason for a top-level window of the calling
    thread (at most 256 characters are shown).
  - ClearShutdownBlock: takes it away again.
  - ShutdownBlockActive: a reason is set.
  - ShutdownBlockText: the reason Windows holds for a window ('' = none).
  Tests: Tests\TestShutdownBlock.pas.
  =============================================================================}

interface

uses
  Windows;

function SetShutdownBlock(AWindow: HWND; const AReason: string): Boolean;
procedure ClearShutdownBlock;
function ShutdownBlockActive: Boolean;
function ShutdownBlockText(AWindow: HWND): string;

implementation

function ShutdownBlockReasonCreate(hWnd: HWND; pwszReason: PWideChar): BOOL; stdcall;
  external 'user32.dll' name 'ShutdownBlockReasonCreate';
function ShutdownBlockReasonDestroy(hWnd: HWND): BOOL; stdcall;
  external 'user32.dll' name 'ShutdownBlockReasonDestroy';
function ShutdownBlockReasonQuery(hWnd: HWND; pwszBuff: PWideChar; var pcchBuff: DWORD): BOOL; stdcall;
  external 'user32.dll' name 'ShutdownBlockReasonQuery';

var
  BlockWindow: HWND = 0;

function SetShutdownBlock(AWindow: HWND; const AReason: string): Boolean;
var
  W: UnicodeString;
begin
  ClearShutdownBlock;
  Result := False;
  if (AWindow = 0) or (AReason = '') then Exit;
  W := UTF8Decode(AReason);
  Result := ShutdownBlockReasonCreate(AWindow, PWideChar(W));
  if Result then BlockWindow := AWindow;
end;

procedure ClearShutdownBlock;
begin
  if BlockWindow = 0 then Exit;
  ShutdownBlockReasonDestroy(BlockWindow);
  BlockWindow := 0;
end;

function ShutdownBlockActive: Boolean;
begin
  Result := BlockWindow <> 0;
end;

function ShutdownBlockText(AWindow: HWND): string;
var
  Buf: array[0..511] of WideChar;
  N: DWORD;
begin
  Result := '';
  if AWindow = 0 then Exit;
  N := Length(Buf);
  Buf[0] := #0;
  if ShutdownBlockReasonQuery(AWindow, @Buf[0], N) then
    Result := UTF8Encode(UnicodeString(PWideChar(@Buf[0])));
end;

end.
